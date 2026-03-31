# Incident Response Runbook: E-Commerce API

## Overview

This runbook provides structured procedures for responding to incidents affecting the ecommerce-api service. It covers alert triage, investigation steps, common issues with resolutions, and the escalation matrix.

## Alert Triage

When an alert fires, follow this decision tree to determine severity and response:

### Step 1: Identify the Alert

| Alert Name | Default Severity | First Responder |
|---|---|---|
| HighErrorRate | Critical | On-Call Platform Engineer |
| HighLatency | Warning | On-Call Platform Engineer |
| PodCrashLooping | Critical | On-Call Platform Engineer |
| HighMemoryUsage | Warning | On-Call Platform Engineer |
| HighCPUUsage | Warning | On-Call Platform Engineer |
| RedisDown | Critical | On-Call Platform Engineer |
| TooManyActiveConnections | Warning | On-Call Platform Engineer |

### Step 2: Assess Impact

Determine the customer impact using these checks:

```bash
# Check current error rate
curl -s "http://prometheus:9090/api/v1/query?query=sum(rate(http_requests_total{service=%22ecommerce-api%22,status_code=~%225..%22}[5m]))/sum(rate(http_requests_total{service=%22ecommerce-api%22}[5m]))" | jq '.data.result[0].value[1]'

# Check if orders are still processing
curl -s "http://prometheus:9090/api/v1/query?query=rate(ecommerce_orders_total{status=%22confirmed%22}[5m])" | jq '.data.result[0].value[1]'

# Check number of healthy pods
kubectl -n ecommerce get pods -l app.kubernetes.io/name=ecommerce-api --field-selector=status.phase=Running --no-headers | wc -l
```

### Step 3: Assign Severity

| Severity | Criteria | Response Time |
|---|---|---|
| SEV-1 | Complete service outage. No orders processing. All health checks failing. | Immediate. Open incident bridge within 5 minutes. |
| SEV-2 | Degraded service. Error rate above 5% or p99 latency above 5 seconds. Orders partially failing. | Acknowledge within 15 minutes. Begin investigation immediately. |
| SEV-3 | Minor degradation. Warning-level alerts. Service functional but at risk. | Acknowledge within 30 minutes. Investigate within 1 hour. |
| SEV-4 | Informational. Threshold approaching but not breached. | Address during business hours. |

## Investigation Steps

### General Investigation Workflow

#### 1. Check Pod Status

```bash
kubectl -n ecommerce get pods -l app.kubernetes.io/name=ecommerce-api -o wide
kubectl -n ecommerce describe pod <POD_NAME>
```

Look for: `CrashLoopBackOff`, `OOMKilled`, `ImagePullBackOff`, `Pending` states.

#### 2. Check Pod Logs

```bash
# Current logs
kubectl -n ecommerce logs -l app.kubernetes.io/name=ecommerce-api --tail=100 --timestamps

# Previous container logs (if pod restarted)
kubectl -n ecommerce logs <POD_NAME> --previous --tail=100
```

Look for: Stack traces, connection errors, unhandled promise rejections, Redis timeout messages.

#### 3. Check Events

```bash
kubectl -n ecommerce get events --sort-by='.lastTimestamp' --field-selector type!=Normal
```

Look for: `FailedScheduling`, `FailedMount`, `Unhealthy`, `BackOff` events.

#### 4. Check Resource Usage

```bash
kubectl -n ecommerce top pods -l app.kubernetes.io/name=ecommerce-api
kubectl top nodes
```

Compare current usage against resource limits defined in the deployment (CPU: 500m limit, Memory: 512Mi limit).

#### 5. Check Redis Connectivity

```bash
kubectl -n ecommerce exec deploy/ecommerce-api -- wget -qO- http://localhost:3000/ready
kubectl -n ecommerce exec deploy/redis -- redis-cli ping
kubectl -n ecommerce exec deploy/redis -- redis-cli info clients
```

#### 6. Check Network Policies

```bash
kubectl -n ecommerce get networkpolicy
kubectl -n ecommerce describe networkpolicy
```

Verify the ecommerce-api pods can reach Redis and that ingress traffic is allowed.

#### 7. Check Recent Deployments

```bash
argocd app history ecommerce-api-prod --grpc-web
kubectl -n ecommerce rollout history deployment/ecommerce-api
```

Correlate the incident start time with recent deployments. If a deployment occurred within the last 30 minutes, it is the probable cause.

#### 8. Check Grafana Dashboards

Open `https://grafana.internal/d/ecommerce-api/ecommerce-api-dashboard` and examine:

- Request rate: Did traffic spike unexpectedly?
- Error rate: When did errors start? Which status codes?
- Latency: Are all percentiles elevated or just p99?
- Pod resources: Is any pod hitting CPU or memory limits?
- Redis: Is Redis connected? Are there connection spikes?

## Common Issues and Fixes

### HighErrorRate

**Symptoms**: 5xx error rate exceeds 5% for more than 5 minutes.

**Common Causes and Resolutions**:

1. **Bad deployment**:
   ```bash
   # Check if a recent deployment correlates with the error spike
   argocd app history ecommerce-api-prod --grpc-web

   # Rollback to previous version
   argocd app rollback ecommerce-api-prod <PREVIOUS_REVISION> --grpc-web
   argocd app wait ecommerce-api-prod --grpc-web --timeout 300 --health
   ```

2. **Redis connection failure**:
   ```bash
   kubectl -n ecommerce exec deploy/ecommerce-api -- wget -qO- http://localhost:3000/ready
   # If Redis is disconnected, check the Redis pod
   kubectl -n ecommerce get pods -l app.kubernetes.io/name=redis
   kubectl -n ecommerce logs deploy/redis --tail=50

   # Restart Redis if needed
   kubectl -n ecommerce rollout restart deployment/redis
   ```

3. **Upstream dependency failure**: Check application logs for connection errors to external services. Verify DNS resolution inside the pod:
   ```bash
   kubectl -n ecommerce exec deploy/ecommerce-api -- nslookup redis.ecommerce.svc.cluster.local
   ```

### HighLatency

**Symptoms**: p99 latency exceeds 2 seconds for more than 5 minutes.

**Common Causes and Resolutions**:

1. **Redis slow queries**:
   ```bash
   kubectl -n ecommerce exec deploy/redis -- redis-cli slowlog get 10
   kubectl -n ecommerce exec deploy/redis -- redis-cli info memory
   ```
   If Redis memory is near the limit, consider eviction policy or scaling.

2. **CPU throttling**:
   ```bash
   kubectl -n ecommerce top pods -l app.kubernetes.io/name=ecommerce-api
   ```
   If CPU usage is near the limit (500m), increase the CPU limit in the resource patch or scale up replicas:
   ```bash
   kubectl -n ecommerce scale deployment/ecommerce-api --replicas=5
   ```

3. **Node resource pressure**:
   ```bash
   kubectl top nodes
   kubectl describe nodes | grep -A5 "Conditions:"
   ```
   If nodes are under pressure, the EKS auto-scaler should add nodes. Verify the auto-scaler is running:
   ```bash
   kubectl -n kube-system get pods -l app.kubernetes.io/name=cluster-autoscaler
   ```

### PodCrashLooping

**Symptoms**: Pod restarts more than 3 times in 15 minutes.

**Common Causes and Resolutions**:

1. **Out of memory (OOMKilled)**:
   ```bash
   kubectl -n ecommerce describe pod <POD_NAME> | grep -A3 "Last State"
   ```
   If the reason is `OOMKilled`, increase the memory limit in the resource patch and redeploy.

2. **Application startup failure**:
   ```bash
   kubectl -n ecommerce logs <POD_NAME> --previous --tail=50
   ```
   Look for missing environment variables, failed Redis connection on startup, or invalid configuration.

3. **Failed liveness probe**:
   ```bash
   kubectl -n ecommerce describe pod <POD_NAME> | grep -A5 "Liveness"
   kubectl -n ecommerce get events --field-selector involvedObject.name=<POD_NAME>
   ```
   If the `/health` endpoint is timing out, the application may be deadlocked. Check logs for event loop blocking.

### RedisDown

**Symptoms**: Redis exporter reports `redis_up == 0`.

**Common Causes and Resolutions**:

1. **Redis pod not running**:
   ```bash
   kubectl -n ecommerce get pods -l app.kubernetes.io/name=redis
   kubectl -n ecommerce describe pod <REDIS_POD>
   ```
   Restart if needed:
   ```bash
   kubectl -n ecommerce rollout restart deployment/redis
   ```

2. **Redis OOM**:
   ```bash
   kubectl -n ecommerce exec deploy/redis -- redis-cli info memory
   ```
   If `used_memory` exceeds `maxmemory`, flush non-critical keys or increase the memory limit.

3. **Persistent volume issue**:
   ```bash
   kubectl -n ecommerce get pvc
   kubectl -n ecommerce describe pvc redis-data
   ```

### HighMemoryUsage / HighCPUUsage

**Symptoms**: Container resource utilization exceeds 80% of limits.

**Resolution**:

1. **Short-term**: Scale horizontally:
   ```bash
   kubectl -n ecommerce scale deployment/ecommerce-api --replicas=5
   ```

2. **Investigate memory leaks**: Check if memory usage grows monotonically:
   ```bash
   # Query Prometheus for memory trend over 24 hours
   # container_memory_working_set_bytes{namespace="ecommerce", container="ecommerce-api"}
   ```
   If memory grows continuously without plateauing, the application has a memory leak. File a bug and deploy a fix.

3. **Long-term**: Adjust resource limits in the Kustomize overlay and commit:
   ```bash
   # Edit kubernetes/overlays/prod/resource-patch.yaml
   # Increase limits as needed
   # Commit and push to trigger ArgoCD sync
   ```

### TooManyActiveConnections

**Symptoms**: Redis `connected_clients` exceeds 500.

**Resolution**:

1. **Check for connection leaks**:
   ```bash
   kubectl -n ecommerce exec deploy/redis -- redis-cli client list | wc -l
   kubectl -n ecommerce exec deploy/redis -- redis-cli client list | awk '{print $2}' | sort | uniq -c | sort -rn | head
   ```

2. **Identify the source of connections**:
   ```bash
   kubectl -n ecommerce exec deploy/redis -- redis-cli info clients
   ```

3. **Restart application pods** to clear leaked connections:
   ```bash
   kubectl -n ecommerce rollout restart deployment/ecommerce-api
   ```

4. **Configure connection pooling** if not already in place. Check the application's Redis client configuration for `maxRetriesPerRequest` and connection pool size settings.

## Escalation Matrix

### Level 1: On-Call Platform Engineer

**Responsibility**: First responder for all alerts. Triage, investigate, and resolve within defined SLOs.

**Contact**: PagerDuty rotation `platform-oncall`

**Escalate to Level 2 when**:
- Incident is not resolved within 30 minutes (SEV-1) or 1 hour (SEV-2).
- Root cause is unclear after initial investigation.
- The fix requires infrastructure changes outside the engineer's access level.

### Level 2: SRE Team Lead

**Responsibility**: Coordinate cross-team investigation. Approve emergency changes (scaling, rollbacks outside normal process).

**Contact**: PagerDuty rotation `sre-escalation`

**Escalate to Level 3 when**:
- Customer-facing outage exceeds 1 hour.
- The incident requires coordination with AWS support or third-party vendors.
- Data loss or security breach is suspected.

### Level 3: Engineering Management

**Responsibility**: Executive communication. Customer notification decisions. Post-incident review ownership.

**Contact**: Slack `#platform-leads` during business hours. PagerDuty phone tree for after-hours SEV-1.

### External Escalation

| Vendor | Contact Method | When to Engage |
|---|---|---|
| AWS Support | AWS Support Console (Business or Enterprise plan) | EKS node failures, ECR outages, networking issues not resolved by internal investigation |
| PagerDuty | support@pagerduty.com | Alert delivery failures |

## Post-Incident Actions

After every SEV-1 or SEV-2 incident:

1. **Create a post-incident review** document within 48 hours.
2. **Identify contributing factors** (not "root cause" singular -- incidents usually have multiple contributing factors).
3. **Define action items** with owners and due dates.
4. **Update this runbook** if the incident revealed a gap in documented procedures.
5. **Review and update alert thresholds** if the alert fired too late or too often.
6. **Share findings** in the weekly engineering retrospective.
