# Deployment Runbook: E-Commerce API

## Overview

This runbook covers the standard deployment process for the ecommerce-api service running on Amazon EKS, deployed via ArgoCD with a GitOps workflow. Deployments are triggered automatically when image tags are updated in the Kustomize overlays.

## Pre-Deployment Checks

### 1. Verify CI Pipeline Status

Before merging any change to `main`, confirm the CI pipeline has passed:

```bash
gh run list --branch main --limit 5
```

Confirm all jobs have passed:
- lint-and-test
- security-scan
- build-and-push

### 2. Verify Cluster Health

```bash
kubectl get nodes
kubectl top nodes
```

Ensure all nodes are in `Ready` state and resource utilization is below 80%.

### 3. Verify Current Application Health

```bash
kubectl -n ecommerce get pods -l app.kubernetes.io/name=ecommerce-api
kubectl -n ecommerce get rollout ecommerce-api -o wide
```

Confirm all pods are `Running` and `Ready` (all containers). Confirm the current rollout status is `Healthy`.

### 4. Check ArgoCD Application Status

```bash
argocd app get ecommerce-api-prod --grpc-web
```

Expected output:
- Sync Status: `Synced`
- Health Status: `Healthy`

If the status shows `OutOfSync` or `Degraded`, investigate before proceeding.

### 5. Review Redis Connectivity

```bash
kubectl -n ecommerce exec deploy/ecommerce-api -- wget -qO- http://localhost:3000/ready
```

Expected response:
```json
{"status":"ready","redis":"connected"}
```

### 6. Check Prometheus Alerts

Open the Prometheus alerts page or query for active alerts:

```bash
kubectl -n monitoring port-forward svc/prometheus 9090:9090
```

Navigate to `http://localhost:9090/alerts` and verify no critical alerts are firing for the ecommerce namespace.

### 7. Review Change Set

Review the exact changes being deployed:

```bash
git log --oneline HEAD~5..HEAD -- kubernetes/
```

Confirm the image tag change matches the expected build artifact.

## Deployment Steps

### Standard Deployment (Automated via CI)

1. **Merge the pull request** to `main`.

2. **CI pipeline executes automatically**:
   - Runs lint, tests, security scan.
   - Builds Docker image and pushes to ECR with the git SHA tag.
   - Commits updated image tag to `kubernetes/overlays/staging/kustomization.yaml` and `kubernetes/overlays/prod/kustomization.yaml`.

3. **ArgoCD detects the manifest change** (via webhook or polling within 3 minutes).

4. **Staging deployment proceeds automatically** (auto-sync enabled).

5. **Production deployment** requires manual sync approval in the ArgoCD UI or CLI:

```bash
argocd app sync ecommerce-api-prod --grpc-web --prune
```

6. **Monitor the canary rollout** (if Argo Rollouts is configured):

```bash
kubectl -n ecommerce get rollout ecommerce-api --watch
kubectl argo rollouts status ecommerce-api -n ecommerce --watch
```

### Manual Deployment (Emergency)

Use only when the CI pipeline is unavailable:

```bash
# Update the kustomize overlay directly
cd kubernetes/overlays/prod
kustomize edit set image "ecommerce-api:latest=<ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com/ecommerce-api:<TAG>"
git add .
git commit -m "chore(k8s): emergency image tag update to <TAG>"
git push origin main
```

Then trigger ArgoCD sync:

```bash
argocd app sync ecommerce-api-prod --grpc-web --prune
```

## Verification Steps

### 1. Confirm Pod Rollout Complete

```bash
kubectl -n ecommerce rollout status deployment/ecommerce-api --timeout=300s
```

All replicas should be updated and available.

### 2. Verify Health Endpoint

```bash
kubectl -n ecommerce exec deploy/ecommerce-api -- wget -qO- http://localhost:3000/health
```

Expected: `"status": "healthy"` with the correct `version` field.

### 3. Verify Readiness Endpoint

```bash
kubectl -n ecommerce exec deploy/ecommerce-api -- wget -qO- http://localhost:3000/ready
```

Expected: `"status": "ready"`, `"redis": "connected"`.

### 4. Run Smoke Tests Against Production

```bash
PROD_URL="https://api.ecommerce.example.com"

curl -s "${PROD_URL}/health" | jq .
curl -s "${PROD_URL}/api/products" | jq '.count'
curl -s "${PROD_URL}/metrics" | head -5
```

Confirm:
- Health returns `200 OK` with `"status": "healthy"`.
- Products API returns a non-zero count.
- Metrics endpoint returns Prometheus-formatted metrics.

### 5. Check ArgoCD Sync Status

```bash
argocd app get ecommerce-api-prod --grpc-web
```

Confirm: `Synced` and `Healthy`.

### 6. Monitor Error Rate

Open the Grafana dashboard at `https://grafana.internal/d/ecommerce-api/ecommerce-api-dashboard`.

Watch the error rate panel for 5 minutes after deployment. Acceptable: error rate below 0.5%.

### 7. Monitor Latency

On the same dashboard, check the latency percentiles panel. Confirm p99 latency is below 2 seconds.

## Rollback Procedure

### Option 1: ArgoCD Rollback (Preferred)

```bash
# List recent sync history
argocd app history ecommerce-api-prod --grpc-web

# Rollback to the previous revision
argocd app rollback ecommerce-api-prod <PREVIOUS_REVISION_ID> --grpc-web

# Wait for rollback to complete
argocd app wait ecommerce-api-prod --grpc-web --timeout 300 --health
```

### Option 2: Git Revert

```bash
# Identify the commit that updated the image tag
git log --oneline -5 -- kubernetes/

# Revert the specific commit
git revert <COMMIT_SHA> --no-edit
git push origin main
```

ArgoCD detects the revert and syncs the previous image tag automatically.

### Option 3: Argo Rollouts Abort (During Canary)

If the canary rollout is in progress and showing issues:

```bash
kubectl argo rollouts abort ecommerce-api -n ecommerce
```

This immediately shifts 100% of traffic back to the stable version.

### Post-Rollback Verification

After any rollback method:

1. Confirm pods are running the previous image:
   ```bash
   kubectl -n ecommerce get pods -o jsonpath='{.items[*].spec.containers[0].image}'
   ```

2. Run the same verification steps listed above (health, readiness, smoke tests).

3. Confirm error rate has returned to baseline on the Grafana dashboard.

## Escalation Contacts

| Role | Contact | Availability |
|---|---|---|
| On-Call Platform Engineer | PagerDuty rotation `platform-oncall` | 24/7 |
| Engineering Manager | Slack: `#platform-leads` | Business hours |
| SRE Team Lead | PagerDuty rotation `sre-escalation` | 24/7 |
| VP of Engineering | Phone tree via PagerDuty | SEV-1 only |

### Escalation Thresholds

- **SEV-3**: Deployment failed but service is healthy on previous version. Notify on-call engineer via Slack.
- **SEV-2**: Deployment caused degraded performance (elevated error rate or latency). Page on-call engineer via PagerDuty.
- **SEV-1**: Deployment caused full service outage. Page on-call engineer and SRE team lead. Open incident bridge immediately.
