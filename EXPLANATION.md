# Zero-Downtime GitOps Deployment Pipeline -- Detailed Explanation

> This document is a comprehensive walkthrough of every component in the project. It is written to help you understand not just what each file does, but why it exists, how it connects to the rest of the system, and what concepts you need to know for DevOps/SRE interviews.

**Author:** Maharshi Pathak | [LinkedIn](https://www.linkedin.com/in/mpathak7/) | [GitHub](https://github.com/maharshi97)

---

## 1. Project Overview (Plain English)

Imagine you run an online store that processes 10,000 orders per day. Your development team ships new features and bug fixes several times a week. Every time you deploy a new version of the application, there is a risk: if something goes wrong, customers see errors, shopping carts are lost, and revenue drops.

**This project builds an automated deployment pipeline that eliminates that risk.**

Here is what happens when a developer merges a code change:

1. **Automated checks run.** The code is linted for style errors, unit tests verify correctness, and a security scanner checks the Docker image for known vulnerabilities. If any check fails, the deployment stops.

2. **A container image is built.** The application is packaged into a Docker image using a multi-stage build that produces a minimal, secure production artifact. This image is pushed to Amazon ECR (Elastic Container Registry), a private image registry.

3. **Kubernetes manifests are updated.** The CI pipeline commits the new image tag to the Git repository. This is the "GitOps" part: Git is the source of truth for what version should be running in each environment.

4. **ArgoCD detects the change.** ArgoCD continuously watches the Git repository. When it sees the manifest change, it begins synchronizing the Kubernetes cluster to match the desired state.

5. **A canary deployment begins.** Instead of replacing all running pods at once, the system creates one new pod running the new version and routes 5% of traffic to it. Prometheus monitors the error rate and latency of this canary pod for 5 minutes.

6. **Traffic gradually shifts.** If the canary is healthy, traffic shifts to 25%, then 50%, then 100%. If at any point the canary shows elevated errors, the rollout is automatically aborted and all traffic returns to the previous stable version.

7. **Zero downtime achieved.** Throughout this entire process, the old version continues serving the majority of traffic. Users never see a "maintenance page" or experience dropped connections.

**Why does zero-downtime matter?**

- A 2023 study by Amazon found that every 100ms of added latency costs 1% in sales.
- Downtime during a flash sale can cost hundreds of thousands of dollars in minutes.
- Frequent, painful deployments cause teams to deploy less often, which leads to larger, riskier releases -- a vicious cycle.
- Modern customers expect 24/7 availability. A "scheduled maintenance window" is a competitive disadvantage.

---

## 2. Architecture Deep-Dive

### 2.1 Overview

The architecture follows a clear separation of concerns:

```
[Developer] --> [GitHub] --> [GitHub Actions CI] --> [Amazon ECR]
                                                        |
                                [ArgoCD] <-- [Git manifests updated]
                                    |
                            [Amazon EKS Cluster]
                            /        |         \
                    [Canary Pod] [Stable Pods] [Redis]
                            \        |         /
                         [Kubernetes Service]
                                |
                        [AWS ALB Ingress]
                                |
                          [End Users]

                    [Prometheus] --> [Grafana]
                        ^
                    [Scrape /metrics from all pods]
```

### 2.2 Application Tier

The Node.js Express server is the workload that gets deployed. It is stateless by design: all shared state lives in Redis, so any pod can handle any request. This is a prerequisite for horizontal scaling.

**Key architectural properties:**

- **Stateless** -- No in-memory sessions. All session data in Redis. A pod can be killed and replaced without losing user state.
- **Observable** -- Every request is measured. Prometheus metrics expose request count, latency histograms, error rates, and cache performance.
- **Resilient** -- Redis connection failures are handled gracefully. The health probe reports "not ready" so Kubernetes stops routing traffic to the affected pod.
- **Graceful** -- On SIGTERM, the server stops accepting new connections, waits for in-flight requests to complete (up to 30 seconds), closes the Redis connection, and exits with code 0.

### 2.3 Infrastructure Tier

Terraform provisions the AWS infrastructure:

- **VPC** -- A Virtual Private Cloud with public and private subnets across 3 availability zones. Application pods run in private subnets (no direct internet access). The NAT Gateway provides outbound internet access for pulling container images and reaching external APIs.
- **EKS** -- Managed Kubernetes. AWS handles the control plane (API server, etcd, scheduler, controller manager). We manage the worker nodes through managed node groups.
- **ECR** -- Private Docker registry. Images are scanned on push. A lifecycle policy prevents unbounded storage growth.
- **ArgoCD** -- Installed into the EKS cluster via Helm. It runs as a set of pods that watch the Git repository and reconcile cluster state.

### 2.4 Deployment Tier

The deployment uses three layers of abstraction:

1. **Kustomize** -- Generates environment-specific Kubernetes manifests from a shared base.
2. **ArgoCD** -- Synchronizes the Git-declared manifests to the live cluster.
3. **Argo Rollouts** -- Replaces the standard Kubernetes Deployment with a Rollout resource that supports canary and blue-green strategies.

### 2.5 Observability Tier

- **Prometheus** collects metrics from application pods, Kubernetes components, and node-level exporters.
- **Grafana** visualizes these metrics through pre-built dashboards.
- **Alert rules** in Prometheus trigger notifications when thresholds are breached (high error rate, high latency, pod crash loops).

---

## 3. Technology Choices

### 3.1 Why Express.js?

| Option | Pros | Cons | Verdict |
|---|---|---|---|
| **Express** | Massive ecosystem, minimal boilerplate, easy middleware composition | Single-threaded, callback-based (mitigated by async/await) | Chosen -- best balance of simplicity, ecosystem, and community support |
| Fastify | Higher throughput, built-in schema validation | Smaller ecosystem, less hiring familiarity | Strong alternative for performance-critical APIs |
| NestJS | TypeScript-first, opinionated structure | Heavy, steep learning curve for a portfolio project | Better for large teams, overkill for this scope |
| Go (net/http) | Excellent performance, static binary | Different language, less relevant for Node.js-centric roles | Great choice, but this project targets Node.js familiarity |

Express was chosen because it is the most widely recognized Node.js framework. Hiring managers and interviewers will immediately understand the code without framework-specific context.

### 3.2 Why Redis?

| Option | Pros | Cons | Verdict |
|---|---|---|---|
| **Redis** | Sub-millisecond latency, rich data structures, built-in TTL | Single-threaded writes, data loss risk without persistence | Chosen -- ideal for caching and session management |
| Memcached | Simple, multi-threaded | No data structures beyond key-value, no persistence | Simpler but less capable |
| DynamoDB DAX | Managed, scalable | AWS lock-in, higher cost, more latency than Redis | Better for DynamoDB-native workloads |

Redis is the industry standard for application caching and session management. AWS ElastiCache for Redis provides a managed, highly available deployment for production use.

### 3.3 Why ArgoCD?

| Option | Pros | Cons | Verdict |
|---|---|---|---|
| **ArgoCD** | Web UI, Application CRD, Argo Rollouts integration, RBAC | Resource-heavy, complex RBAC setup | Chosen -- best developer experience for GitOps |
| FluxCD | Lightweight, Git-native, CNCF graduated | No built-in UI, steeper initial learning curve | Excellent alternative, better for resource-constrained clusters |
| Jenkins X | Full CI/CD, familiar Jenkins heritage | Complex, heavy, declining community momentum | Not recommended for new projects |
| Spinnaker | Multi-cloud, battle-tested at Netflix | Very complex to operate, heavy resource requirements | Overkill for most teams |

ArgoCD's visual dashboard is a significant advantage for demonstrating GitOps concepts in a portfolio project and in team settings where not everyone is comfortable with CLI-only tools.

### 3.4 Why Kustomize over Helm for Application Manifests?

Helm is a package manager. It excels at distributing reusable charts (like installing Prometheus or Nginx Ingress). For application-specific manifests that are not shared across organizations, Kustomize provides a simpler mental model.

**Kustomize approach:**
```yaml
# base/deployment.yaml -- plain Kubernetes YAML
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ecommerce-api
spec:
  replicas: 2

# overlays/prod/patch-resources.yaml -- just the differences
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ecommerce-api
spec:
  replicas: 5
```

**Equivalent Helm approach:**
```yaml
# templates/deployment.yaml -- templated YAML
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ .Release.Name }}-api
spec:
  replicas: {{ .Values.replicaCount }}

# values-prod.yaml
replicaCount: 5
```

The Kustomize version is plain Kubernetes YAML. You can `kubectl apply` the base directly without any tooling. The Helm version requires understanding Go templates, the `values.yaml` hierarchy, and Helm-specific debugging (`helm template`, `helm diff`).

For this project, Kustomize was chosen for simplicity and readability. Helm is used only for third-party chart installations (ArgoCD, Prometheus stack).

### 3.5 Why Argo Rollouts for Canary?

Kubernetes native Deployments support RollingUpdate, but this is not a true canary. A RollingUpdate replaces pods one at a time and has no concept of traffic weighting or automated analysis.

Argo Rollouts adds:
- **Traffic weighting** -- Route exactly 5% of traffic to the canary, not "1 out of N pods."
- **Analysis runs** -- Query Prometheus during the rollout. If the canary's error rate exceeds the baseline, abort automatically.
- **Pause steps** -- Hold at 5% for 5 minutes, then promote to 25%, etc.
- **Rollback** -- If analysis fails, the canary pods are terminated and the stable version continues serving 100% of traffic without manual intervention.

### 3.6 Why Prometheus + Grafana?

| Option | Pros | Cons | Verdict |
|---|---|---|---|
| **Prometheus + Grafana** | Industry standard, open source, Kubernetes-native, PromQL | Requires management, no long-term storage by default | Chosen -- best ecosystem for Kubernetes observability |
| Datadog | Managed, excellent UX, built-in APM | Expensive at scale ($15-23/host/month) | Great for funded teams, cost-prohibitive for learning |
| CloudWatch | AWS-native, no infrastructure to manage | Limited querying, no custom dashboards comparable to Grafana | Useful for AWS-specific metrics, not application metrics |
| New Relic | Full observability platform | Pricing complexity, vendor lock-in | Similar trade-offs as Datadog |

Prometheus is the CNCF-graduated standard for Kubernetes monitoring. Hiring managers expect DevOps engineers to be proficient with Prometheus and Grafana.

---

## 4. Code Walkthrough

### 4.1 server.js -- The Application Entry Point

The server file is the core of the application. Here is what each section does:

**Middleware Stack (executed in order for every request):**
1. `express.json()` -- Parses JSON request bodies.
2. `metricsMiddleware` -- Records request start time. On response finish, calculates duration and increments Prometheus counters with labels for method, route, and status code.
3. Route handlers -- `/api/products`, `/api/orders`, `/healthz`, `/readyz`, `/metrics`.
4. `errorHandler` -- Catches unhandled errors, logs them, and returns a structured JSON error response.

**Graceful Shutdown:**
```javascript
process.on('SIGTERM', async () => {
  console.log('SIGTERM received. Starting graceful shutdown...');

  // Stop accepting new connections
  server.close(async () => {
    // Close Redis connection
    await redisClient.quit();
    console.log('Graceful shutdown complete.');
    process.exit(0);
  });

  // Force exit after 30 seconds if connections don't drain
  setTimeout(() => {
    console.error('Forced shutdown after timeout.');
    process.exit(1);
  }, 30000);
});
```

This is critical for zero-downtime deployments. When Kubernetes decides to terminate a pod (during a rolling update, scale-down, or node drain), it sends SIGTERM. The pod has `terminationGracePeriodSeconds` (default 30s) to shut down cleanly. If the process is still running after the grace period, Kubernetes sends SIGKILL.

Without graceful shutdown, in-flight requests would be abruptly terminated, causing HTTP 502 errors for users.

**Health Probes:**
```javascript
// Liveness -- Is the process alive and not deadlocked?
app.get('/healthz', (req, res) => {
  res.status(200).json({ status: 'alive' });
});

// Readiness -- Can this pod serve traffic?
app.get('/readyz', async (req, res) => {
  try {
    await redisClient.ping();
    res.status(200).json({ status: 'ready', redis: 'connected' });
  } catch (err) {
    res.status(503).json({ status: 'not ready', redis: 'disconnected' });
  }
});
```

The liveness probe answers "should Kubernetes restart this pod?" A 200 response means "no, I am fine." A non-200 or timeout means "yes, restart me."

The readiness probe answers "should Kubernetes send traffic to this pod?" If Redis is down, the pod cannot serve requests properly, so it reports "not ready" and Kubernetes removes it from the service endpoints. No traffic is routed to it until Redis reconnects and the probe passes again.

### 4.2 Dockerfile -- Multi-Stage Production Build

```dockerfile
# Stage 1: Install dependencies
FROM node:20-alpine AS deps
WORKDIR /app
COPY package*.json ./
RUN npm ci --only=production

# Stage 2: Production image
FROM node:20-alpine
RUN addgroup -g 1001 appgroup && adduser -u 1001 -G appgroup -s /bin/sh -D appuser
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY src/ ./src/
COPY package.json ./
USER appuser
EXPOSE 3000
CMD ["node", "src/server.js"]
```

**Why multi-stage?**
- Stage 1 installs dependencies including any native compilation (node-gyp). This layer is cached by Docker, so subsequent builds are fast if `package.json` has not changed.
- Stage 2 copies only the production node_modules (no devDependencies), the source code, and nothing else. No build tools, no npm cache, no git history.
- Result: a production image under 150MB, compared to 900MB+ for a naive `FROM node:20` single-stage build.

**Security measures:**
- `node:20-alpine` -- Alpine Linux has a minimal attack surface (5MB base).
- `adduser/addgroup` -- The application runs as a non-root user. If an attacker exploits a vulnerability in the application, they land in a restricted user context, not root.
- `npm ci --only=production` -- No devDependencies (test frameworks, linters) in the production image.

### 4.3 Terraform Configuration

**vpc.tf -- Network Foundation**

The VPC is the network boundary for all AWS resources. It contains:

- **Public subnets (3)** -- One per availability zone. These host the NAT Gateway and the ALB (Application Load Balancer). Resources here have public IP addresses.
- **Private subnets (3)** -- One per availability zone. EKS worker nodes and pods run here. No public IP addresses. Outbound internet access goes through the NAT Gateway.
- **NAT Gateway** -- Allows pods in private subnets to reach the internet (e.g., to pull Docker images from ECR or call external APIs) without being directly reachable from the internet.

**eks.tf -- Kubernetes Cluster**

```hcl
module "eks" {
  source          = "terraform-aws-modules/eks/aws"
  cluster_name    = "ecommerce-eks"
  cluster_version = "1.29"

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  eks_managed_node_groups = {
    general = {
      instance_types = ["t3.medium"]
      min_size       = 2
      max_size       = 5
      desired_size   = 3
    }
  }

  enable_irsa = true  # IAM Roles for Service Accounts
}
```

**IRSA (IAM Roles for Service Accounts)** is a mechanism that lets Kubernetes pods assume AWS IAM roles without using node-level instance profiles. Instead of giving every pod on a node the same IAM permissions (overly broad), IRSA lets each pod have its own fine-grained IAM role. For example, the application pods can pull images from ECR but cannot access S3, while a logging pod can write to S3 but cannot access ECR.

**ecr.tf -- Container Registry**

The ECR repository stores Docker images with:
- **Image scanning on push** -- Every image is scanned for vulnerabilities when pushed.
- **Lifecycle policy** -- Retains the last 30 tagged images and deletes untagged images after 7 days. This prevents storage costs from growing unboundedly.

**argocd.tf -- GitOps Controller**

ArgoCD is installed via the official Helm chart into a dedicated `argocd` namespace. The Terraform configuration:
- Creates the namespace
- Installs the Helm release with production-grade values (HA mode, resource limits)
- Configures the ArgoCD Application resource to watch the Git repository

### 4.4 Kubernetes Manifests

**base/deployment.yaml -- Argo Rollout**

Instead of a standard `kind: Deployment`, this project uses `kind: Rollout` from Argo Rollouts:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata:
  name: ecommerce-api
spec:
  replicas: 3
  strategy:
    canary:
      steps:
        - setWeight: 5
        - pause: { duration: 5m }
        - setWeight: 25
        - pause: { duration: 5m }
        - setWeight: 50
        - pause: { duration: 5m }
        - setWeight: 100
      canaryService: ecommerce-api-canary
      stableService: ecommerce-api-stable
      analysis:
        templates:
          - templateName: success-rate
        startingStep: 1
        args:
          - name: service-name
            value: ecommerce-api-canary
```

The canary strategy defines four traffic weight steps: 5%, 25%, 50%, and 100%. At each step, the rollout pauses for 5 minutes while the analysis template queries Prometheus. If the canary's success rate drops below the threshold, the rollout is aborted automatically.

**base/hpa.yaml -- Horizontal Pod Autoscaler**

```yaml
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: ecommerce-api
spec:
  scaleTargetRef:
    apiVersion: argoproj.io/v1alpha1
    kind: Rollout
    name: ecommerce-api
  minReplicas: 3
  maxReplicas: 10
  metrics:
    - type: Resource
      resource:
        name: cpu
        target:
          type: Utilization
          averageUtilization: 70
    - type: Resource
      resource:
        name: memory
        target:
          type: Utilization
          averageUtilization: 80
```

The HPA watches CPU and memory utilization across all pods. When average CPU exceeds 70% or memory exceeds 80%, it adds pods (up to 10). When utilization drops, it removes pods (down to 3). This ensures the application handles traffic spikes without manual intervention and saves cost during low-traffic periods.

**base/pdb.yaml -- Pod Disruption Budget**

```yaml
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: ecommerce-api
spec:
  minAvailable: "50%"
  selector:
    matchLabels:
      app: ecommerce-api
```

The PDB tells Kubernetes: "During voluntary disruptions (node drains, cluster upgrades, rollouts), ensure at least 50% of ecommerce-api pods are available at all times." This prevents a node drain from terminating all pods simultaneously, which would cause downtime.

**base/networkpolicy.yaml -- Network Segmentation**

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: ecommerce-api
spec:
  podSelector:
    matchLabels:
      app: ecommerce-api
  policyTypes:
    - Ingress
    - Egress
  ingress:
    - from:
        - podSelector:
            matchLabels:
              app: ingress-nginx
      ports:
        - port: 3000
  egress:
    - to:
        - podSelector:
            matchLabels:
              app: redis
      ports:
        - port: 6379
    - to:
        - namespaceSelector: {}
          podSelector:
            matchLabels:
              k8s-app: kube-dns
      ports:
        - port: 53
          protocol: UDP
```

This NetworkPolicy implements the principle of least privilege at the network level:
- **Ingress**: Only the ingress controller can reach the API pods on port 3000. No other pod in the cluster can access them.
- **Egress**: The API pods can only reach Redis on port 6379 and the cluster DNS (kube-dns) on port 53. They cannot reach any other service, which limits the blast radius of a compromised pod.

### 4.5 CI/CD Pipeline -- GitHub Actions

**.github/workflows/ci-cd.yaml**

The pipeline has five jobs:

**Job 1: Lint**
```yaml
- uses: actions/setup-node@v4
  with:
    node-version: '20'
- run: npm ci
- run: npm run lint
```
Runs ESLint to catch code style violations and common errors (unused variables, missing error handling, etc.). This catches issues before they reach testing.

**Job 2: Test**
```yaml
- run: npm ci
- run: npm test -- --coverage --coverageThreshold='{"global":{"branches":80,"functions":80,"lines":80}}'
```
Runs Jest unit tests with an 80% coverage threshold. If coverage drops below 80%, the pipeline fails. This ensures new code is adequately tested.

**Job 3: Security Scan**
```yaml
- uses: aquasecurity/trivy-action@master
  with:
    image-ref: ${{ env.IMAGE }}
    severity: 'CRITICAL,HIGH'
    exit-code: '1'
```
Trivy scans the Docker image for known CVEs (Common Vulnerabilities and Exposures). The pipeline fails if any CRITICAL or HIGH severity vulnerabilities are found. This prevents deploying images with known security flaws.

**Job 4: Build and Push**
```yaml
- uses: aws-actions/configure-aws-credentials@v4
- uses: aws-actions/amazon-ecr-login@v2
- run: |
    docker build -t $ECR_REGISTRY/$ECR_REPO:$GITHUB_SHA .
    docker push $ECR_REGISTRY/$ECR_REPO:$GITHUB_SHA
```
Builds the multi-stage Docker image and pushes it to ECR, tagged with the Git SHA. Using the Git SHA as the tag creates a 1:1 mapping between the code commit and the deployed image.

**Job 5: Update Manifests**
```yaml
- run: |
    cd kubernetes/overlays/prod
    kustomize edit set image ecommerce-api=$ECR_REGISTRY/$ECR_REPO:$GITHUB_SHA
    git add .
    git commit -m "deploy: update image to $GITHUB_SHA"
    git push
```
This is the GitOps trigger. The pipeline updates the Kustomize overlay to reference the new image tag and commits the change to the repository. ArgoCD detects this commit and initiates a sync.

### 4.6 Monitoring Configuration

**prometheus/alert-rules.yml**

```yaml
groups:
  - name: ecommerce-api
    rules:
      - alert: HighErrorRate
        expr: |
          sum(rate(http_requests_total{status=~"5.."}[5m])) /
          sum(rate(http_requests_total[5m])) > 0.01
        for: 5m
        labels:
          severity: critical
        annotations:
          summary: "High error rate detected (> 1%)"
          description: "The 5xx error rate is {{ $value | humanizePercentage }} over the last 5 minutes."
```

This alert fires when more than 1% of HTTP responses are 5xx errors over a rolling 5-minute window. The `for: 5m` clause means the condition must be true for 5 continuous minutes before alerting, which prevents flapping on transient spikes.

---

## 5. Key Concepts Explained

### 5.1 GitOps

GitOps is an operational framework that uses Git as the single source of truth for declarative infrastructure and application configuration.

**Traditional CI/CD:** The CI pipeline builds an artifact and pushes it to the cluster. The pipeline has cluster credentials. Deployment is a "push" operation.

**GitOps:** The CI pipeline builds an artifact and updates a Git repository. A controller inside the cluster (ArgoCD) pulls the desired state from Git and reconciles the cluster. The pipeline never touches the cluster directly.

**Benefits:**
- The CI pipeline does not need cluster credentials, reducing the attack surface.
- Every deployment is a Git commit, providing a complete audit trail.
- Rollback is `git revert`, not a manual `kubectl rollout undo`.
- Drift detection: if someone manually changes a resource, the controller reverts it.

### 5.2 Canary Deployments

A canary deployment releases a new version to a small subset of users before rolling it out to the entire fleet.

The term comes from coal mining, where canaries were used to detect toxic gases. If the canary (new version) dies (shows errors), you stop the rollout before miners (all users) are affected.

**Steps:**
1. Deploy 1-2 pods with the new version alongside the existing stable pods.
2. Route a small percentage (5%) of live traffic to the canary pods.
3. Monitor error rate, latency, and business metrics for a defined period.
4. If metrics are healthy, increase the traffic percentage (25%, 50%, 100%).
5. If metrics are unhealthy at any step, abort the rollout and route 100% back to the stable version.

### 5.3 Kustomize Overlays

Kustomize uses a base + overlay model to customize Kubernetes manifests per environment without duplicating YAML.

**Base** -- Contains the full resource definitions with reasonable defaults.
**Overlay** -- Contains patches that modify the base. An overlay can change replica count, resource limits, environment variables, labels, and any other field.

This project uses three overlays:
- **dev:** 1 replica, 64Mi-128Mi memory, DEBUG logging
- **staging:** 2 replicas, 128Mi-256Mi memory, INFO logging
- **prod:** 3+ replicas (HPA scales to 10), 256Mi-512Mi memory, WARN logging

### 5.4 IRSA (IAM Roles for Service Accounts)

IRSA (IAM Roles for Service Accounts) is an AWS EKS feature that lets Kubernetes pods assume IAM roles.

**Without IRSA:** Every pod on a node uses the node's IAM instance profile. If one pod needs S3 access, every pod on the same node gets S3 access. This violates the principle of least privilege.

**With IRSA:** Each Kubernetes ServiceAccount is annotated with a specific IAM role ARN. When a pod uses that ServiceAccount, the AWS SDK automatically assumes the associated IAM role. Pod A can access ECR, Pod B can access S3, and Pod C has no AWS access -- all running on the same node.

**How it works:**
1. EKS creates an OIDC (OpenID Connect) identity provider.
2. An IAM role is created with a trust policy that allows the OIDC provider.
3. The Kubernetes ServiceAccount is annotated with the IAM role ARN.
4. The EKS pod identity webhook injects AWS credentials environment variables into the pod.
5. The AWS SDK detects these variables and assumes the role via STS AssumeRoleWithWebIdentity.

### 5.5 Horizontal Pod Autoscaler (HPA)

The HPA automatically adjusts the number of pod replicas based on observed metrics.

**Scaling algorithm:**
```
desiredReplicas = ceil(currentReplicas * (currentMetricValue / desiredMetricValue))
```

Example: If you have 3 replicas with 90% average CPU utilization and the target is 70%:
```
desiredReplicas = ceil(3 * (90 / 70)) = ceil(3.86) = 4
```

The HPA adds one replica. On the next evaluation (default 15 seconds), it recalculates. Once utilization drops below 70%, it stops scaling up. When utilization drops significantly, it scales down (with a 5-minute cooldown to prevent flapping).

### 5.6 Pod Disruption Budget (PDB)

A PDB limits the number of pods that can be simultaneously unavailable during voluntary disruptions (node drains, cluster upgrades, rolling updates).

**Without PDB:** A node drain could evict all pods of a service at once, causing downtime.
**With PDB `minAvailable: 50%`:** Kubernetes will only evict pods if at least 50% remain available. If you have 4 pods, at most 2 can be evicted simultaneously.

PDBs do NOT protect against involuntary disruptions (node crashes, kernel panics). For those, you need pods spread across multiple nodes using topology spread constraints.

### 5.7 NetworkPolicy

NetworkPolicy is the Kubernetes firewall. By default, all pods can communicate with all other pods in the cluster. This is convenient but insecure.

NetworkPolicy implements "default deny" with explicit allow rules:
- **Ingress rules** define what traffic can reach the pod.
- **Egress rules** define what traffic the pod can send.

In this project, the API pods can only receive traffic from the ingress controller and can only send traffic to Redis and DNS. This limits the damage an attacker can do if they compromise an API pod.

### 5.8 Prometheus Metric Types

Prometheus has four metric types:

| Type | Purpose | Example |
|---|---|---|
| **Counter** | Monotonically increasing value | `http_requests_total` (total requests since start) |
| **Gauge** | Value that can go up and down | `http_active_connections` (current in-flight requests) |
| **Histogram** | Distribution of values in configurable buckets | `http_request_duration_seconds` (request latency percentiles) |
| **Summary** | Similar to histogram but calculates quantiles on the client | Rarely used; histograms are preferred in Kubernetes |

**Key insight for interviews:** Use `rate()` with counters (e.g., `rate(http_requests_total[5m])` gives requests per second). Use the value directly with gauges. Use `histogram_quantile()` with histograms (e.g., `histogram_quantile(0.99, ...)` gives the p99 latency).

### 5.9 Graceful Shutdown in Kubernetes

When Kubernetes terminates a pod, the following sequence occurs:

1. Pod state is set to `Terminating`.
2. Pod is removed from Service endpoints (no new traffic).
3. PreStop hook runs (if defined).
4. SIGTERM is sent to the container's PID 1.
5. Application drains in-flight requests.
6. Application exits with code 0.
7. If not exited within `terminationGracePeriodSeconds` (default 30s), SIGKILL is sent.

**The race condition:** Steps 2 and 4 happen in parallel. There is a brief window where the pod is still in the Service endpoints but has received SIGTERM. During this window, new requests can arrive at a pod that is shutting down.

**The fix:** Add a `preStop` hook with a short sleep:
```yaml
lifecycle:
  preStop:
    exec:
      command: ["sleep", "5"]
```
This gives kube-proxy and ingress controllers time to update their routing tables before the application starts draining.

---

## 6. Common Interview Questions

### Q1: What is GitOps and how does it differ from traditional CI/CD?

**Answer:** GitOps uses Git as the single source of truth for infrastructure and application state. A controller (like ArgoCD) inside the cluster continuously reconciles the live state with the desired state declared in Git.

Traditional CI/CD is push-based: the pipeline builds an artifact and pushes it to the target environment, requiring the pipeline to hold cluster credentials. GitOps is pull-based: the pipeline only updates Git, and the in-cluster controller handles deployment. This improves security (no external credentials), auditability (every change is a commit), and reliability (automatic drift detection and remediation).

### Q2: How does a canary deployment work in this project?

**Answer:** The project uses Argo Rollouts to implement canary deployments. When a new image tag is committed to the Kustomize overlay, ArgoCD syncs the Rollout resource. Argo Rollouts creates canary pods with the new version and shifts 5% of traffic to them. It then runs a Prometheus analysis for 5 minutes. If the canary's error rate and latency are within acceptable thresholds, traffic shifts to 25%, then 50%, then 100%. If at any step the analysis fails, the rollout is automatically aborted and traffic returns to the stable version.

### Q3: What is the difference between liveness and readiness probes?

**Answer:** A liveness probe tells Kubernetes whether to restart a pod. If it fails, the kubelet kills the container and restarts it. Use it to detect deadlocks or unrecoverable states. A readiness probe tells Kubernetes whether to send traffic to a pod. If it fails, the pod is removed from Service endpoints but not restarted. Use it to signal that a pod is temporarily unable to serve requests (e.g., warming up a cache, waiting for a dependency).

### Q4: How do you handle secrets in Kubernetes?

**Answer:** Kubernetes Secrets store sensitive data (passwords, API keys, TLS certificates) encoded in base64. For production, Secrets should be encrypted at rest using AWS KMS via EKS envelope encryption. For more robust solutions, use AWS Secrets Manager with the External Secrets Operator or HashiCorp Vault with the Vault Agent Injector. Never commit secrets to Git. Use sealed-secrets (Bitnami) or SOPS (Mozilla) for GitOps-compatible secret management.

### Q5: What is IRSA and why is it important?

**Answer:** IRSA (IAM Roles for Service Accounts) allows individual Kubernetes pods to assume specific IAM roles, implementing the principle of least privilege. Without IRSA, all pods on a node share the node's instance profile, which is overly permissive. With IRSA, each ServiceAccount maps to an IAM role via OIDC federation. The pod receives temporary STS credentials scoped to its specific IAM role. This prevents a compromised pod from accessing AWS resources that it should not need.

### Q6: How does the Horizontal Pod Autoscaler work?

**Answer:** The HPA periodically checks the metrics of the target workload (default: every 15 seconds). It calculates the desired replica count using the formula: `desired = ceil(current * (currentMetric / targetMetric))`. It then scales the workload to the desired count, bounded by minReplicas and maxReplicas. The HPA supports CPU, memory, and custom metrics. It has a stabilization window (default 5 minutes for scale-down) to prevent thrashing.

### Q7: What happens if ArgoCD detects drift between Git and the cluster?

**Answer:** ArgoCD marks the application as "OutOfSync." Depending on the sync policy, it either alerts the operator (manual sync) or automatically reconciles the drift (auto-sync). In this project, auto-sync is enabled for production, meaning any manual `kubectl edit` or other out-of-band change is automatically reverted to match the Git-declared state. This prevents configuration drift and enforces the principle that Git is the source of truth.

### Q8: Why use a multi-stage Docker build?

**Answer:** Multi-stage builds separate the build environment from the runtime environment. The first stage installs dependencies (including build tools for native modules). The second stage copies only the production artifacts into a minimal base image. This reduces the final image size (150MB vs 900MB+), shrinks the attack surface (fewer installed packages = fewer potential vulnerabilities), and speeds up deployments (smaller images pull faster).

### Q9: What is a Pod Disruption Budget and when would you use it?

**Answer:** A PDB limits the number of pods that can be simultaneously unavailable during voluntary disruptions such as node drains, cluster upgrades, or rolling updates. If your PDB specifies `minAvailable: 50%` and you have 4 pods, Kubernetes will only allow 2 to be unavailable at any time. This ensures the service remains available during maintenance operations. PDBs do not protect against involuntary disruptions like node crashes.

### Q10: How do you roll back a failed deployment in a GitOps workflow?

**Answer:** In GitOps, rollback is `git revert`. Revert the commit that introduced the bad change, and push. ArgoCD detects the new commit, sees that the desired state now points to the previous image tag, and syncs the cluster back. Alternatively, for immediate relief, you can use `kubectl argo rollouts abort` to stop a canary in progress, then follow up with a Git revert for permanent resolution.

### Q11: What is the difference between Kustomize and Helm?

**Answer:** Kustomize uses YAML patches to modify base manifests. It has no template language, no packaging, and is built into kubectl. Helm uses Go templates and a packaging system (charts) with a values file for parameterization. Kustomize is better for application-specific manifests where you need environment overlays. Helm is better for distributing reusable packages (community charts for tools like Prometheus, Nginx, etc.).

### Q12: How does Prometheus scraping work in Kubernetes?

**Answer:** Prometheus discovers scrape targets using Kubernetes service discovery. Pods or Services are annotated with `prometheus.io/scrape: "true"`, `prometheus.io/port`, and `prometheus.io/path`. Prometheus periodically queries the Kubernetes API for pods matching these annotations, then HTTP GETs the `/metrics` endpoint on each discovered pod. Alternatively, ServiceMonitor CRDs (from the Prometheus Operator) define scrape targets declaratively.

### Q13: What is the purpose of NetworkPolicy in this project?

**Answer:** The NetworkPolicy restricts network traffic to and from the API pods following the principle of least privilege. By default, Kubernetes allows all pod-to-pod communication. Our NetworkPolicy allows ingress only from the ingress controller (port 3000) and egress only to Redis (port 6379) and DNS (port 53). If an attacker compromises an API pod, they cannot reach other services in the cluster, limiting the blast radius.

### Q14: How would you handle a database migration in a zero-downtime deployment?

**Answer:** Database migrations must be backward-compatible. Use the expand-contract pattern: first, deploy a migration that adds new columns or tables without removing old ones (expand). Deploy application code that writes to both old and new schemas. Once all pods run the new version, deploy a second migration that removes the old schema (contract). This ensures the old version and new version can coexist during the canary rollout without database schema conflicts.

### Q15: What monitoring would you set up for a production e-commerce API?

**Answer:** The four golden signals: latency (p50, p95, p99 request duration), traffic (requests per second), errors (5xx rate, 4xx rate), and saturation (CPU, memory, connection pool utilization). Additionally: business metrics (orders per minute, cart abandonment rate), dependency health (Redis latency, upstream API availability), and infrastructure metrics (node CPU, disk I/O, network throughput). Alert on symptoms (high error rate) not causes (high CPU), because symptoms directly impact users.

---

## 7. Troubleshooting Guide

### Problem: Pods stuck in CrashLoopBackOff

**Symptoms:** `kubectl get pods` shows STATUS: CrashLoopBackOff, RESTARTS incrementing.

**Diagnosis:**
```bash
kubectl logs <pod-name> --previous    # Logs from the crashed container
kubectl describe pod <pod-name>       # Events section shows crash reason
```

**Common causes:**
- Application exits immediately (missing environment variable, bad config)
- OOMKilled -- container exceeds memory limit (increase `resources.limits.memory`)
- Liveness probe failing -- probe endpoint is wrong or returns non-200 too quickly after startup (add `initialDelaySeconds`)
- Image pull error -- wrong image tag, ECR permissions, or repository does not exist

### Problem: ArgoCD shows OutOfSync but does not auto-sync

**Symptoms:** ArgoCD UI shows the application as "OutOfSync" but no sync is initiated.

**Diagnosis:**
```bash
argocd app get ecommerce-api    # Check sync policy
argocd app diff ecommerce-api   # See what differs
```

**Common causes:**
- Auto-sync is disabled (check `.spec.syncPolicy.automated`)
- Sync window is active (check ArgoCD project sync windows)
- Webhook is not configured and polling interval has not elapsed (default 3 minutes)
- Git repository credentials expired

### Problem: Image pull errors (ErrImagePull / ImagePullBackOff)

**Symptoms:** Pods stuck in ImagePullBackOff.

**Diagnosis:**
```bash
kubectl describe pod <pod-name>   # Look for "Failed to pull image" in Events
```

**Common causes:**
- Image tag does not exist in ECR (verify with `aws ecr describe-images`)
- Node IAM role does not have ECR pull permissions
- ECR repository is in a different region than the EKS cluster
- Private registry requires an image pull secret that is not configured

### Problem: Redis connection refused

**Symptoms:** Application logs show "ECONNREFUSED" errors, readiness probe fails.

**Diagnosis:**
```bash
kubectl exec -it <pod-name> -- nc -zv redis-service 6379    # Test connectivity
kubectl get svc redis-service    # Verify service exists
kubectl get endpoints redis-service    # Verify endpoints are populated
```

**Common causes:**
- Redis pod is not running (check `kubectl get pods -l app=redis`)
- Service name is wrong (check `REDIS_HOST` environment variable)
- NetworkPolicy blocks egress to Redis (check egress rules)
- Redis is password-protected but application does not provide the password

### Problem: HPA not scaling up despite high load

**Symptoms:** CPU/memory is high but replica count stays at minimum.

**Diagnosis:**
```bash
kubectl get hpa ecommerce-api    # Check TARGETS column
kubectl describe hpa ecommerce-api    # Check events for errors
kubectl top pods -l app=ecommerce-api    # Actual resource usage
```

**Common causes:**
- Metrics Server is not installed (HPA cannot read metrics)
- Resource requests are not set on the pod spec (HPA needs requests to calculate utilization percentage)
- HPA is targeting the wrong resource (Deployment instead of Rollout, or wrong name)
- The maxReplicas is already reached

### Problem: Canary rollout stuck at a step

**Symptoms:** `kubectl argo rollouts get rollout ecommerce-api` shows the rollout paused indefinitely.

**Diagnosis:**
```bash
kubectl argo rollouts get rollout ecommerce-api --watch    # Watch rollout status
kubectl get analysisrun -l rollout=ecommerce-api    # Check analysis results
```

**Common causes:**
- Analysis template is querying a non-existent Prometheus metric
- Prometheus is not scraping the canary pods
- The canary service selector does not match any pods
- The pause step does not have a duration (it waits for manual promotion)

### Problem: Terraform state lock

**Symptoms:** `terraform apply` fails with "Error locking state."

**Resolution:**
```bash
# Check who holds the lock
terraform force-unlock <LOCK_ID>
```

**Prevention:** Use S3 backend with DynamoDB locking. Ensure only one pipeline or operator runs `terraform apply` at a time.

---

## 8. Further Reading

### Official Documentation

- **ArgoCD:** [argo-cd.readthedocs.io](https://argo-cd.readthedocs.io/en/stable/) -- GitOps controller documentation
- **Argo Rollouts:** [argoproj.github.io/argo-rollouts](https://argoproj.github.io/argo-rollouts/) -- Progressive delivery documentation
- **Kustomize:** [kustomize.io](https://kustomize.io/) -- Kubernetes manifest customization
- **Amazon EKS:** [docs.aws.amazon.com/eks](https://docs.aws.amazon.com/eks/latest/userguide/) -- Managed Kubernetes on AWS
- **Terraform AWS EKS Module:** [registry.terraform.io/modules/terraform-aws-modules/eks/aws](https://registry.terraform.io/modules/terraform-aws-modules/eks/aws/latest)
- **Prometheus:** [prometheus.io/docs](https://prometheus.io/docs/introduction/overview/) -- Monitoring and alerting toolkit
- **Grafana:** [grafana.com/docs](https://grafana.com/docs/grafana/latest/) -- Observability platform
- **Trivy:** [aquasecurity.github.io/trivy](https://aquasecurity.github.io/trivy/) -- Container vulnerability scanner

### Books

- *Kubernetes Up and Running* by Brendan Burns, Joe Beda, Kelsey Hightower -- Foundational Kubernetes concepts
- *The DevOps Handbook* by Gene Kim, Jez Humble, Patrick Debois -- DevOps principles and practices
- *Site Reliability Engineering* by Google -- SRE practices and philosophy
- *Infrastructure as Code* by Kief Morris -- IaC patterns and practices

### Community Resources

- **CNCF Landscape:** [landscape.cncf.io](https://landscape.cncf.io/) -- Overview of the cloud-native ecosystem
- **EKS Best Practices Guide:** [aws.github.io/aws-eks-best-practices](https://aws.github.io/aws-eks-best-practices/) -- AWS-specific Kubernetes guidance
- **Argo Project Slack:** [argoproj.github.io/community](https://argoproj.github.io/community/join-slack/) -- Community support for ArgoCD and Argo Rollouts
- **KubeCon Talks:** [youtube.com/c/CloudNativeComputingFoundation](https://www.youtube.com/c/CloudNativeComputingFoundation) -- Conference recordings on cloud-native topics
