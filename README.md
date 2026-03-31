# Zero-Downtime GitOps Deployment Pipeline for E-Commerce Platform

> A production-grade GitOps deployment pipeline that delivers zero-downtime releases for a Node.js e-commerce API using ArgoCD, Argo Rollouts canary deployments, Kubernetes on AWS EKS, and full observability with Prometheus and Grafana.

**Author:** Maharshi Pathak | [LinkedIn](https://www.linkedin.com/in/mpathak7/) | [GitHub](https://github.com/maharshi97)
**Date:** March 30, 2026 | Day 1 of Daily DevOps/Cloud/SRE Project Series

---

## Business Problem

Every minute of downtime costs an e-commerce platform real revenue. According to Gartner, the average cost of IT downtime is $5,600 per minute. For an e-commerce company processing even modest traffic, a 10-minute deployment window translates to thousands of dollars in lost sales, abandoned carts, and degraded customer trust.

Traditional deployment strategies that involve stopping the old version before starting the new one create unavoidable gaps in service availability. During peak traffic periods such as flash sales, holiday shopping events, or marketing campaign launches, these deployment windows become unacceptable business risks.

**This project solves three critical business problems:**

1. **Revenue Protection** -- Canary deployments gradually shift traffic to the new version. If the new release introduces a regression, only a small percentage of users are affected, and the rollout is automatically reversed. The remaining 95% of customers continue shopping without interruption.

2. **Release Velocity** -- GitOps with ArgoCD enables developers to ship multiple times per day with confidence. The declarative deployment model means that what is in Git is what runs in production. No manual kubectl commands, no SSH-ing into servers, no deployment runbooks that drift from reality.

3. **Operational Reliability** -- Automated health checks, Prometheus alerting, and Grafana dashboards provide real-time visibility into deployment health. The platform self-heals through Horizontal Pod Autoscaling and Pod Disruption Budgets, reducing the 3 AM pager fatigue that plagues traditional operations teams.

**Real-world scenario this pipeline handles:**
A developer merges a pull request at 2:00 PM. GitHub Actions runs linting, unit tests, and a Trivy security scan. If all checks pass, it builds a Docker image, pushes it to Amazon ECR, and updates the Kubernetes manifests in Git. ArgoCD detects the manifest change within 3 minutes and begins a canary rollout: 5% of traffic goes to the new version. Prometheus monitors error rates and latency for 5 minutes. If metrics are healthy, traffic shifts to 25%, then 50%, then 100%. The entire rollout completes in under 15 minutes with zero dropped requests.

---

## Architecture

```mermaid
graph TB
    subgraph "Developer Workflow"
        DEV[Developer] -->|git push| GH[GitHub Repository]
    end

    subgraph "CI Pipeline - GitHub Actions"
        GH -->|webhook| GA[GitHub Actions]
        GA -->|1. Lint & Test| LINT[ESLint + Jest]
        GA -->|2. Security Scan| TRIVY[Trivy Scanner]
        GA -->|3. Build & Push| ECR[Amazon ECR]
        GA -->|4. Update Manifests| GITOPS[Git Commit - K8s Manifests]
    end

    subgraph "CD Pipeline - GitOps"
        GITOPS -->|detect changes| ARGO[ArgoCD]
        ARGO -->|sync| EKS[Amazon EKS Cluster]
    end

    subgraph "Kubernetes Cluster - EKS"
        EKS --> ROLLOUT[Argo Rollouts Controller]
        ROLLOUT -->|canary strategy| CANARY[Canary Deployment]
        CANARY --> SVC[Kubernetes Service]
        SVC --> ALB[AWS ALB Ingress]

        subgraph "Workloads"
            POD1[Pod v2 - Canary 5%]
            POD2[Pod v1 - Stable 95%]
            REDIS[(Redis 7)]
        end

        subgraph "Observability"
            PROM[Prometheus]
            GRAF[Grafana]
            PROM -->|dashboards| GRAF
        end

        POD1 --> REDIS
        POD2 --> REDIS
        POD1 -->|metrics /metrics| PROM
        POD2 -->|metrics /metrics| PROM
    end

    ALB -->|HTTPS traffic| USERS[End Users]

    style DEV fill:#e1f5fe
    style ARGO fill:#ff7043
    style EKS fill:#326ce5
    style PROM fill:#e6522c
    style GRAF fill:#f9a825
    style ECR fill:#ff9900
```

---

## Tech Stack

| Technology | Version | Purpose |
|---|---|---|
| **Node.js** | 20 LTS | Runtime for e-commerce API server |
| **Express** | 4.21 | HTTP framework with middleware support |
| **Redis** | 7.x | Session caching, product catalog cache, rate limiting |
| **Docker** | 24+ | Containerization with multi-stage production builds |
| **Kubernetes** | 1.29 | Container orchestration on AWS EKS |
| **Kustomize** | built-in | Environment-specific manifest overlays (dev/staging/prod) |
| **ArgoCD** | 2.12 | GitOps continuous delivery controller |
| **Argo Rollouts** | 1.7 | Progressive delivery with canary and blue-green strategies |
| **Terraform** | 1.5+ | Infrastructure as Code for AWS resources |
| **GitHub Actions** | v4 | CI/CD pipeline automation |
| **Prometheus** | 2.x | Metrics collection and alerting |
| **Grafana** | 10.x | Metrics visualization and dashboards |
| **Trivy** | 0.50+ | Container image vulnerability scanning |
| **AWS EKS** | 1.29 | Managed Kubernetes control plane |
| **AWS ECR** | -- | Private container image registry |
| **AWS ALB** | -- | Application Load Balancer for ingress |

---

## Project Structure

```
day-01-2026-03-30-ecommerce-zero-downtime-gitops/
|
|-- app/
|   |-- src/
|   |   |-- server.js              # Express API: routes, middleware, metrics, graceful shutdown
|   |   |-- routes/
|   |   |   |-- products.js        # GET /api/products, GET /api/products/:id
|   |   |   |-- orders.js          # POST /api/orders, GET /api/orders/:id
|   |   |   |-- health.js          # /healthz (liveness), /readyz (readiness)
|   |   |-- middleware/
|   |   |   |-- metrics.js         # Prometheus prom-client middleware
|   |   |   |-- errorHandler.js    # Centralized error handling
|   |   |-- config/
|   |   |   |-- redis.js           # Redis connection with retry logic
|   |   |   |-- index.js           # Environment configuration
|   |   |-- __tests__/
|   |       |-- products.test.js   # Jest unit tests for product routes
|   |       |-- orders.test.js     # Jest unit tests for order routes
|   |       |-- health.test.js     # Jest tests for health probes
|   |-- package.json
|   |-- package-lock.json
|   |-- .eslintrc.json
|   |-- Dockerfile                 # Multi-stage: build + production
|   |-- Dockerfile.dev             # Development build with hot reload
|   |-- .dockerignore
|
|-- docker-compose.yml             # Local dev: app + redis + prometheus + grafana
|
|-- terraform/
|   |-- main.tf                    # Provider config, backend, data sources
|   |-- variables.tf               # Input variables with descriptions and defaults
|   |-- outputs.tf                 # EKS endpoint, ECR URL, ArgoCD URL
|   |-- vpc.tf                     # VPC, subnets, NAT Gateway, route tables
|   |-- eks.tf                     # EKS cluster, node groups, IRSA roles
|   |-- ecr.tf                     # ECR repository with lifecycle policy
|   |-- argocd.tf                  # ArgoCD Helm release on EKS
|   |-- terraform.tfvars.example   # Example variable values
|
|-- kubernetes/
|   |-- base/
|   |   |-- kustomization.yaml     # Base Kustomize config
|   |   |-- deployment.yaml        # Argo Rollout with canary strategy
|   |   |-- service.yaml           # ClusterIP service
|   |   |-- hpa.yaml               # HorizontalPodAutoscaler (CPU/memory)
|   |   |-- pdb.yaml               # PodDisruptionBudget (minAvailable: 50%)
|   |   |-- networkpolicy.yaml     # Restrict ingress/egress traffic
|   |   |-- serviceaccount.yaml    # ServiceAccount with IRSA annotation
|   |   |-- configmap.yaml         # Non-sensitive configuration
|   |-- overlays/
|   |   |-- dev/
|   |   |   |-- kustomization.yaml # 1 replica, relaxed limits, debug logging
|   |   |   |-- patch-resources.yaml
|   |   |-- staging/
|   |   |   |-- kustomization.yaml # 2 replicas, production-like limits
|   |   |   |-- patch-resources.yaml
|   |   |-- prod/
|   |       |-- kustomization.yaml # 3+ replicas, strict limits, full monitoring
|   |       |-- patch-resources.yaml
|   |       |-- patch-hpa.yaml
|
|-- .github/
|   |-- workflows/
|       |-- ci-cd.yaml             # Full CI/CD pipeline
|
|-- monitoring/
|   |-- prometheus/
|   |   |-- prometheus.yml         # Scrape configs for app and Kubernetes
|   |   |-- alert-rules.yml        # Alerting rules: error rate, latency, pod restarts
|   |-- grafana/
|       |-- dashboards/
|       |   |-- ecommerce-api.json # API performance dashboard
|       |-- provisioning/
|           |-- datasources.yaml   # Auto-provision Prometheus datasource
|           |-- dashboards.yaml    # Auto-provision dashboard directory
|
|-- README.md                      # This file
|-- EXPLANATION.md                 # Detailed walkthrough for learning
|-- LICENSE                        # MIT License
|-- .gitignore                     # Node.js + Terraform + K8s ignores
```

---

## Prerequisites

Before running this project, ensure you have the following tools installed:

| Tool | Minimum Version | Installation |
|---|---|---|
| Docker | 24.0+ | [docs.docker.com/get-docker](https://docs.docker.com/get-docker/) |
| Docker Compose | 2.20+ | Included with Docker Desktop |
| Node.js | 20 LTS | [nodejs.org](https://nodejs.org/) |
| kubectl | 1.29+ | [kubernetes.io/docs/tasks/tools](https://kubernetes.io/docs/tasks/tools/) |
| Terraform | 1.5+ | [terraform.io/downloads](https://developer.hashicorp.com/terraform/downloads) |
| AWS CLI | 2.x | [aws.amazon.com/cli](https://aws.amazon.com/cli/) |
| Helm | 3.14+ | [helm.sh/docs/intro/install](https://helm.sh/docs/intro/install/) |
| ArgoCD CLI | 2.12+ | [argo-cd.readthedocs.io](https://argo-cd.readthedocs.io/en/stable/cli_installation/) |

**AWS account requirements:**
- An AWS account with permissions for EKS, ECR, VPC, IAM, and EC2
- AWS CLI configured with `aws configure` or environment variables
- A registered domain (optional) for ALB Ingress with TLS

---

## Quick Start

### Local Development (Docker Compose)

```bash
# 1. Clone the repository
git clone https://github.com/maharshi97/day-01-ecommerce-zero-downtime-gitops.git
cd day-01-ecommerce-zero-downtime-gitops

# 2. Start the full local stack
docker-compose up -d

# 3. Verify all services are running
docker-compose ps

# 4. Test the API
curl http://localhost:3000/healthz          # Liveness probe
curl http://localhost:3000/readyz           # Readiness probe
curl http://localhost:3000/api/products     # List products
curl http://localhost:3000/metrics          # Prometheus metrics

# 5. Access monitoring
# Prometheus: http://localhost:9090
# Grafana:    http://localhost:3001 (admin/admin)
```

### Run Tests Locally

```bash
cd app
npm install
npm run lint          # ESLint check
npm test              # Jest unit tests
npm run test:coverage # Coverage report
```

### Deploy to AWS (Full Pipeline)

```bash
# 1. Provision infrastructure with Terraform
cd terraform
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your AWS region and preferences

terraform init
terraform plan
terraform apply

# 2. Configure kubectl for the new EKS cluster
aws eks update-kubeconfig --name ecommerce-eks --region us-east-1

# 3. Verify ArgoCD is running
kubectl get pods -n argocd

# 4. Get ArgoCD admin password
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d

# 5. Port-forward ArgoCD UI
kubectl port-forward svc/argocd-server -n argocd 8080:443

# 6. Access ArgoCD at https://localhost:8080
# Username: admin
# Password: (from step 4)

# 7. Push a code change and watch the canary deployment
git add . && git commit -m "feat: trigger canary deployment" && git push
```

---

## Architecture Deep Dive

### Application Layer -- Node.js Express API

The e-commerce API is a stateless REST service designed for horizontal scaling. It exposes four primary concerns:

- **Product endpoints** (`/api/products`) -- Serve product catalog data with Redis caching. Cache TTL is 60 seconds, reducing database load by approximately 90% for read-heavy workloads.
- **Order endpoints** (`/api/orders`) -- Accept and process customer orders. Orders are validated, persisted, and a confirmation response is returned synchronously.
- **Health probes** (`/healthz`, `/readyz`) -- Kubernetes uses these to determine pod lifecycle. The liveness probe checks if the process is alive. The readiness probe verifies Redis connectivity, ensuring traffic only routes to pods that can actually serve requests.
- **Prometheus metrics** (`/metrics`) -- Exposes request duration histograms, request counters by status code, active connection gauges, and Node.js runtime metrics (event loop lag, heap usage, GC pauses).

The server implements **graceful shutdown**: on receiving SIGTERM (which Kubernetes sends during pod termination), it stops accepting new connections, drains in-flight requests with a 30-second timeout, closes the Redis connection, and exits cleanly. This is critical for zero-downtime deployments.

### Data Layer -- Redis

Redis serves three purposes in this architecture:

1. **Product catalog cache** -- Frequently accessed product data is cached in Redis with a 60-second TTL, reducing latency from ~50ms (upstream) to ~2ms (cache hit).
2. **Session state** -- Stateless API pods share session data through Redis, enabling true horizontal scaling without sticky sessions on the load balancer.
3. **Rate limiting** -- Redis-backed sliding window rate limiting protects the API from abuse.

In production, Redis runs as an ElastiCache cluster with automatic failover. Locally, it runs as a Docker container.

### Infrastructure Layer -- Terraform on AWS

The Terraform configuration provisions:

- **VPC** with 3 public subnets and 3 private subnets across availability zones, NAT Gateway for egress from private subnets, and proper tagging for Kubernetes cloud integration.
- **EKS cluster** with managed node groups (t3.medium instances), IRSA (IAM Roles for Service Accounts) for fine-grained pod-level IAM permissions, and cluster add-ons (CoreDNS, kube-proxy, vpc-cni).
- **ECR repository** with a lifecycle policy that retains the last 30 images and deletes untagged images after 7 days.
- **ArgoCD** installed via Helm chart into the cluster, pre-configured to watch the application repository.

### Deployment Layer -- Kustomize + ArgoCD

Kubernetes manifests are organized using Kustomize:

- **Base** contains the canonical deployment, service, HPA, PDB, and NetworkPolicy definitions.
- **Overlays** customize per environment: dev uses 1 replica with relaxed resource limits, staging uses 2 replicas with production-like limits, and prod uses 3+ replicas with strict limits and aggressive HPA scaling.

ArgoCD watches the Git repository for changes to the `kubernetes/overlays/prod` directory. When a CI pipeline updates the image tag in the Kustomize overlay, ArgoCD detects the drift and initiates a sync. The sync uses Argo Rollouts to perform a canary deployment with progressive traffic shifting.

### Monitoring Layer -- Prometheus + Grafana

- **Prometheus** scrapes the `/metrics` endpoint on each pod every 15 seconds. Alert rules fire on: error rate > 1% over 5 minutes, p99 latency > 500ms, pod restart count > 3 in 10 minutes, and memory usage > 80%.
- **Grafana** provides a pre-built dashboard showing request rate, error rate, latency percentiles (p50, p95, p99), active connections, Redis cache hit ratio, and pod resource utilization.

---

## Key Design Decisions

### Why ArgoCD over FluxCD?

Both are CNCF-graduated GitOps tools. ArgoCD was chosen for this project because:

- **Web UI** -- ArgoCD ships with a rich visual dashboard showing application topology, sync status, and resource health. This is invaluable for debugging and for demonstrating GitOps to teams new to the pattern. FluxCD is CLI-first.
- **Application CRD** -- ArgoCD's Application resource makes it straightforward to define which Git path maps to which cluster/namespace. FluxCD's Kustomization CRD is more flexible but requires more configuration.
- **Multi-tenancy** -- ArgoCD's project-level RBAC works well for organizations with multiple teams. FluxCD handles multi-tenancy through namespace isolation, which requires more Kubernetes-native RBAC setup.
- **Ecosystem** -- ArgoCD integrates natively with Argo Rollouts for progressive delivery, creating a cohesive deployment experience.

### Why Kustomize over Helm for Application Manifests?

- **Simplicity** -- Kustomize uses plain YAML with strategic merge patches. There is no template language to learn, no `values.yaml` indirection, and no `{{ .Release.Name }}` debugging.
- **Native Kubernetes** -- Kustomize is built into kubectl (`kubectl apply -k`). No additional tooling required.
- **Overlay model** -- The base + overlay pattern maps cleanly to environment promotion (dev -> staging -> prod) without duplicating manifests.

Helm is used for third-party charts (ArgoCD, Prometheus stack) where upstream maintainers publish Helm charts. For our application-specific manifests, Kustomize provides better readability and maintainability.

### Why Canary over Blue-Green?

- **Resource efficiency** -- Blue-green requires 2x the infrastructure during deployment (both full environments running). Canary requires only a small additional capacity (1-2 canary pods alongside the stable set).
- **Gradual risk exposure** -- Canary shifts 5% -> 25% -> 50% -> 100% of traffic progressively. If the new version has a latency regression that only manifests under load, the 5% canary step catches it before most users are affected.
- **Automated analysis** -- Argo Rollouts integrates with Prometheus to perform automated canary analysis. If the error rate of canary pods exceeds the stable baseline, the rollout is automatically aborted.

### Why Redis for Session and Cache?

- **Sub-millisecond latency** -- Redis operates entirely in-memory, delivering read latency under 1ms.
- **Shared state** -- In a horizontally scaled Kubernetes deployment, pods come and go. Redis provides a shared data layer that survives pod restarts and scaling events.
- **Atomic operations** -- Redis's INCR, EXPIRE, and Lua scripting support enable race-condition-free rate limiting without application-level locking.

---

## CI/CD Pipeline

```
+----------+     +-----------+     +----------+     +-----------+     +----------+
|  Commit  | --> |   Lint    | --> |   Test   | --> | Security  | --> |  Build   |
|  (push)  |     | (ESLint)  |     |  (Jest)  |     |  (Trivy)  |     | (Docker) |
+----------+     +-----------+     +----------+     +-----------+     +----------+
                                                                           |
                                                                           v
+----------+     +-----------+     +----------+     +-----------+     +----------+
|  Deploy  | <-- |   Sync    | <-- |  ArgoCD  | <-- |  Update   | <-- | Push to  |
| (Canary) |     | (Auto)    |     | (Detect) |     | Manifests |     |   ECR    |
+----------+     +-----------+     +----------+     +-----------+     +----------+
```

### Pipeline Stages

| Stage | Tool | Duration | What Happens |
|---|---|---|---|
| **Lint** | ESLint | ~15s | Checks code style and catches common JavaScript errors |
| **Test** | Jest | ~30s | Runs unit tests, fails pipeline if coverage < 80% |
| **Security Scan** | Trivy | ~45s | Scans Docker image for CVEs, fails on CRITICAL/HIGH |
| **Build** | Docker | ~60s | Multi-stage build produces optimized production image |
| **Push** | AWS ECR | ~20s | Pushes image tagged with Git SHA to private registry |
| **Update Manifests** | Git | ~10s | Commits new image tag to Kustomize overlay |
| **GitOps Sync** | ArgoCD | ~3min | Detects manifest change, begins canary rollout |
| **Canary Rollout** | Argo Rollouts | ~10min | Progressive traffic shift: 5% -> 25% -> 50% -> 100% |

**Total time from commit to full production rollout: approximately 15 minutes.**

### GitOps Pattern

The pipeline follows strict GitOps principles:

1. **Git as single source of truth** -- The desired state of every environment is declared in Git. There are no imperative `kubectl apply` commands in the pipeline.
2. **Pull-based deployment** -- ArgoCD pulls the desired state from Git, rather than CI pushing to the cluster. This means the CI pipeline never needs cluster credentials.
3. **Drift detection** -- ArgoCD continuously compares the live cluster state with the Git-declared state. If someone manually modifies a resource (e.g., `kubectl edit`), ArgoCD detects the drift and reverts it.
4. **Audit trail** -- Every deployment is a Git commit. Who deployed what, when, and why is captured in the Git log. Rollback is `git revert`.

---

## Monitoring & Observability

### Metrics Collected

| Metric | Type | Description |
|---|---|---|
| `http_request_duration_seconds` | Histogram | Request latency distribution (p50, p95, p99) |
| `http_requests_total` | Counter | Total requests by method, route, and status code |
| `http_active_connections` | Gauge | Currently in-flight requests |
| `redis_cache_hits_total` | Counter | Cache hit count for product catalog |
| `redis_cache_misses_total` | Counter | Cache miss count triggering upstream fetch |
| `nodejs_eventloop_lag_seconds` | Gauge | Event loop lag indicating saturation |
| `nodejs_heap_size_bytes` | Gauge | V8 heap memory usage |
| `process_cpu_seconds_total` | Counter | Process CPU consumption |

### Alert Rules

| Alert | Condition | Severity | Action |
|---|---|---|---|
| HighErrorRate | Error rate > 1% for 5 min | Critical | Page on-call, check recent deployments |
| HighLatency | p99 latency > 500ms for 5 min | Warning | Check Redis connectivity, pod resources |
| PodRestartLoop | Restart count > 3 in 10 min | Critical | Check logs for crash reason |
| HighMemoryUsage | Memory > 80% of limit for 5 min | Warning | Review for memory leaks, increase limits |
| CanaryFailure | Canary error rate > baseline + 5% | Critical | Automatic rollout abort triggered |

### Grafana Dashboards

The pre-built dashboard includes:

- **Request Rate** -- Requests per second broken down by endpoint and status code
- **Error Rate** -- Percentage of 4xx and 5xx responses over time
- **Latency Percentiles** -- p50, p95, and p99 response times
- **Active Connections** -- Concurrent request count
- **Redis Performance** -- Cache hit ratio, connection pool status
- **Pod Resources** -- CPU and memory utilization per pod
- **Deployment Status** -- Canary weight, rollout phase, replica counts

---

## Cost Estimation

Monthly AWS cost estimate for a staging/small-production environment:

| Resource | Configuration | Monthly Cost (USD) |
|---|---|---|
| EKS Control Plane | 1 cluster | $73 |
| EC2 Instances (Node Group) | 3x t3.medium (on-demand) | $100 |
| NAT Gateway | 1 gateway + data transfer | $45 |
| Application Load Balancer | 1 ALB + LCU hours | $25 |
| ECR | ~5 GB image storage | $1 |
| ElastiCache (Redis) | cache.t3.micro | $13 |
| CloudWatch Logs | ~10 GB/month | $5 |
| **Total** | | **~$262/month** |

**Cost optimization strategies:**

- Use Spot Instances for non-production node groups (save up to 70%)
- Use Karpenter for intelligent node provisioning and bin-packing
- Set ECR lifecycle policies to prune old images
- Use NAT Gateway only in production; use NAT Instance for dev/staging
- Schedule non-production clusters to shut down outside business hours

---

## What I Learned

As someone transitioning from IT Infrastructure Support to DevOps and Cloud Engineering, building this project from scratch taught me several things that no tutorial or certification study guide fully conveys:

1. **GitOps changes how you think about deployments.** In my previous IT support role, deployments meant SSH-ing into servers, running scripts, and hoping nothing broke. With GitOps, the deployment process is a `git push`. The cluster converges to the declared state automatically. This shift from imperative to declarative operations was the biggest mental model change for me.

2. **Kubernetes health probes are not optional -- they are fundamental.** I initially added `/healthz` and `/readyz` as an afterthought. Then I realized the entire zero-downtime promise depends on them. Without a readiness probe that checks Redis connectivity, Kubernetes happily routes traffic to pods that cannot serve requests. Without a liveness probe, crashed Node.js processes sit in a broken state indefinitely. These probes are the contract between your application and the orchestrator.

3. **Graceful shutdown is harder than it sounds.** When Kubernetes sends SIGTERM to a pod, you have a 30-second window (by default) to drain in-flight requests, close database connections, and exit. If you ignore SIGTERM, Kubernetes sends SIGKILL after the grace period and your users see dropped connections. I had to carefully implement signal handling, stop accepting new connections, and wait for in-flight requests to complete.

4. **Kustomize overlays enforce environment consistency.** Before Kustomize, I would have copy-pasted YAML files for each environment and manually changed values. Overlays let me define the base once and patch only what differs (replica count, resource limits, log level). This eliminates the "works in staging, breaks in prod" class of bugs caused by configuration drift.

5. **Prometheus metrics require intentional design.** Simply exposing default Node.js metrics is not enough. I had to think about what questions the operations team would ask during an incident: "What is the error rate?", "Which endpoints are slow?", "Is the cache working?" Then I instrumented the application to answer those questions with properly labeled counters, histograms, and gauges.

6. **Terraform state management is a production concern.** Running `terraform apply` locally with a `terraform.tfstate` file works for learning. In a team, you need remote state in S3 with DynamoDB locking. I learned this the hard way when I accidentally deleted my local state file and had to import every resource back.

7. **The CI/CD pipeline is a product, not a script.** A good pipeline is fast (parallelized stages), secure (Trivy scanning, no credentials in logs), and reliable (idempotent operations, proper error handling). Building this pipeline taught me more about software engineering practices than any individual coding exercise.

---

## Connect With Me

I am building one DevOps/Cloud/SRE project every day to demonstrate real-world skills while transitioning from IT Infrastructure Support to DevOps Engineering.

- **LinkedIn:** [linkedin.com/in/mpathak7](https://www.linkedin.com/in/mpathak7/)
- **GitHub:** [github.com/maharshi97](https://github.com/maharshi97)

If you are a hiring manager, recruiter, or fellow engineer, I would genuinely appreciate connecting. I am actively seeking DevOps, Cloud, or SRE roles where I can apply the infrastructure, automation, and observability skills I am building through projects like this one.

---

## License

This project is licensed under the MIT License. See the [LICENSE](LICENSE) file for details.
