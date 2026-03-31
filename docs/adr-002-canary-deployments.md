# ADR-002: Use Argo Rollouts with Canary Deployment Strategy

## Status

Accepted

## Date

2026-03-30

## Context

The e-commerce platform processes customer orders and product browsing traffic in real time. A deployment that introduces a regression (elevated error rates, increased latency, or incorrect business logic) directly impacts revenue and customer trust.

The standard Kubernetes `RollingUpdate` strategy replaces pods incrementally, but it has significant limitations:

- **No traffic shaping**: All new pods receive traffic immediately. There is no way to send only 5% of traffic to the new version while validating it.
- **No automated analysis**: The rollout proceeds to completion unless pods fail health checks. It does not evaluate business-level metrics (error rate, latency percentiles) to decide whether to continue.
- **Slow rollback**: By the time operators notice a problem, the rollout may already be complete. Reverting requires a new deployment.

We need a deployment strategy that enables progressive delivery with automated quality gates.

## Decision

We will use **Argo Rollouts** with a **canary deployment strategy** for the ecommerce-api workload.

The canary strategy works as follows:

1. A new image tag is committed to the Kustomize overlay (triggered by the CI pipeline).
2. ArgoCD detects the change and syncs the Rollout resource.
3. Argo Rollouts creates a canary ReplicaSet with the new version.
4. Traffic is shifted progressively according to defined steps:
   - **Step 1**: 5% of traffic to canary, pause for 2 minutes.
   - **Step 2**: Run automated analysis (Prometheus metrics query) to verify error rate < 1% and p99 latency < 1.5s.
   - **Step 3**: 25% of traffic to canary, pause for 3 minutes.
   - **Step 4**: Run automated analysis again.
   - **Step 5**: 50% of traffic to canary, pause for 3 minutes.
   - **Step 6**: Run final automated analysis.
   - **Step 7**: 100% of traffic to canary. Promotion complete.
5. If any analysis step fails, Argo Rollouts automatically rolls back to the stable version and aborts the rollout.

### Traffic Management

Traffic splitting is handled by an **NGINX Ingress Controller** with canary annotations. Argo Rollouts manages the canary and stable Services, updating the Ingress annotations to control the traffic weight at each step.

### Analysis Template

The AnalysisTemplate queries Prometheus for two key metrics:

- **Error rate**: `sum(rate(http_requests_total{status_code=~"5..", service="ecommerce-api", rollouts_pod_template_hash="{{args.canary-hash}}"}[2m])) / sum(rate(http_requests_total{service="ecommerce-api", rollouts_pod_template_hash="{{args.canary-hash}}"}[2m]))` must be below 0.01 (1%).
- **p99 latency**: `histogram_quantile(0.99, sum(rate(http_request_duration_seconds_bucket{service="ecommerce-api", rollouts_pod_template_hash="{{args.canary-hash}}"}[2m])) by (le))` must be below 1.5 seconds.

Both conditions must pass for the analysis to succeed. The analysis runs every 60 seconds with a failure limit of 2 (allowing one transient failure before aborting).

## Consequences

### Benefits

- **Controlled blast radius**: At the initial 5% traffic step, a defective version impacts at most 5% of users. This limits revenue loss and customer impact.
- **Automated quality gates**: The analysis template makes promotion decisions based on real production metrics, not human judgment. This removes operator toil and reduces mean time to detect regressions.
- **Fast automated rollback**: If the canary fails analysis, Argo Rollouts immediately shifts 100% of traffic back to the stable version. This happens in seconds, not minutes.
- **Observability integration**: The canary process is directly connected to Prometheus metrics, which means the same dashboards and alerts used for monitoring also power deployment decisions.
- **Progressive confidence**: Each step increases traffic to the new version only after validating the previous step. This builds confidence that the release is safe before full promotion.
- **Audit trail**: Each rollout is recorded as a Kubernetes resource with status, step history, and analysis results. This integrates with ArgoCD's sync history for complete deployment traceability.

### Risks and Mitigations

- **Prometheus availability**: If Prometheus is down during a rollout, the analysis template cannot evaluate metrics. Mitigation: The analysis template has a `failureLimit` of 2, allowing transient scrape failures. If Prometheus is fully unavailable, the rollout pauses at the current step rather than auto-promoting, and an alert fires for the on-call engineer.
- **Metric cardinality**: Adding `rollouts_pod_template_hash` as a label increases metric cardinality. Mitigation: The label is only present during active rollouts (typically under 15 minutes) and is pruned by Prometheus retention.
- **Canary traffic not representative**: At 5% traffic, the canary may not receive sufficient request volume to produce statistically meaningful metrics. Mitigation: The 2-minute measurement window combined with the platform's baseline traffic (approximately 200 requests per second) ensures at least 600 requests reach the canary per analysis window, which is sufficient for error rate and latency evaluation.
- **Database schema changes**: Canary deployments assume backward-compatible changes. A breaking database migration would affect both canary and stable versions simultaneously. Mitigation: Database migrations are executed as separate pre-deployment jobs and must be backward-compatible (expand-and-contract pattern).
- **Increased deployment time**: A full canary promotion takes approximately 12 minutes compared to 3 minutes for a standard rolling update. Mitigation: The increased safety margin justifies the additional time for production deployments. Development and staging environments use a standard rolling update strategy for faster iteration.

## Alternatives Considered

### Blue-Green Deployment

Blue-green deployments maintain two identical environments and switch traffic atomically between them.

We rejected this approach because:

- It requires double the compute resources during the deployment window (a full replica of the production environment running idle as the standby).
- Traffic switching is all-or-nothing. There is no option to expose 5% of traffic to the new version for validation before full promotion.
- Argo Rollouts supports blue-green as well, but the canary strategy provides more granular control for a customer-facing e-commerce workload where partial failures are preferable to full-environment failures.

### Standard Kubernetes RollingUpdate

We rejected this as the sole strategy because:

- It does not support traffic-weighted rollouts. New pods receive traffic as soon as they pass readiness checks, regardless of application-level health.
- There is no mechanism for automated metric-based analysis during the rollout.
- Rollback requires deploying a new version, which goes through the same rolling process. There is no instant traffic revert.

### Feature Flags (LaunchDarkly / Unleash)

Feature flags control feature visibility at the application level rather than the infrastructure level.

We did not reject feature flags entirely; they are complementary. However, feature flags alone do not address:

- Infrastructure-level regressions (memory leaks, dependency failures, runtime panics).
- Configuration drift between the canary and stable deployments.
- The need for a consistent deployment pipeline that works across all types of changes, not just feature-flagged code paths.

Canary deployments handle the infrastructure layer, and feature flags can be layered on top for granular feature control within the application.
