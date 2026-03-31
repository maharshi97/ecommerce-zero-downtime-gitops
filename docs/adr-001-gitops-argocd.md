# ADR-001: Use ArgoCD for GitOps-based Deployments

## Status

Accepted

## Date

2026-03-30

## Context

The e-commerce platform requires a deployment strategy that provides:

- **Auditability**: Every change to the production environment must be traceable to a specific commit in version control.
- **Reliability**: Deployments must be repeatable, predictable, and produce the same outcome regardless of who triggers them.
- **Zero-downtime**: The platform serves customer-facing traffic continuously. Any deployment must complete without service interruption.
- **Rollback speed**: When a defective release reaches production, we need the ability to revert within minutes, not hours.
- **Developer self-service**: Engineers should be able to deploy by merging a pull request rather than running ad-hoc scripts or accessing the cluster directly.

The team evaluated multiple approaches to continuous delivery for Kubernetes workloads. The infrastructure runs on Amazon EKS, and the application is containerized and managed via Kustomize overlays across dev, staging, and production environments.

## Decision

We will use **ArgoCD** as the GitOps controller for all Kubernetes deployments.

The deployment model works as follows:

1. The CI pipeline (GitHub Actions) builds and tests the application, pushes a container image to Amazon ECR, and commits the updated image tag to the Kustomize overlays in the same repository.
2. ArgoCD monitors the Git repository and detects the manifest change.
3. ArgoCD reconciles the desired state (Git) with the actual state (cluster), applying changes automatically for staging and requiring manual sync approval for production.
4. ArgoCD continuously monitors drift between Git and the cluster, automatically correcting any unauthorized manual changes.

### Configuration Details

- **Sync Policy**: Auto-sync enabled for staging; manual sync with auto-prune for production.
- **Self-Heal**: Enabled on all environments to prevent configuration drift.
- **Prune**: Enabled to remove resources that are no longer defined in Git.
- **Retry**: Configured with exponential backoff (5s base, 3 retries, 120s max) to handle transient failures.
- **Health Checks**: ArgoCD uses Kubernetes readiness probes to determine deployment health before marking a sync as successful.

## Consequences

### Benefits

- **Single source of truth**: The Git repository is the canonical description of what is running in every environment. There is no ambiguity about the current state.
- **Immutable audit trail**: Every deployment maps to a Git commit with a message, author, timestamp, and linked CI run. This satisfies compliance and change management requirements.
- **Declarative rollback**: Reverting a deployment is a `git revert` on the manifest commit. ArgoCD detects the change and rolls back the cluster state automatically.
- **Drift detection**: If someone runs `kubectl apply` directly against the cluster, ArgoCD detects the drift and corrects it, enforcing the policy that Git is the only valid deployment path.
- **Reduced blast radius**: Because CI only updates image tags in overlays, a bad merge to Kubernetes manifests is caught by ArgoCD health checks before traffic is routed.
- **Multi-environment promotion**: The same image artifact is promoted from staging to production by updating the overlay, ensuring environment parity.

### Risks and Mitigations

- **Git repository as a single point of failure**: If GitHub is down, no deployments can proceed. Mitigation: The running workloads remain stable; only new deployments are blocked. ArgoCD caches the last known state.
- **Secrets management**: Kubernetes Secrets should not be stored in plaintext in Git. Mitigation: We use AWS Secrets Manager with the External Secrets Operator to inject secrets at runtime.
- **Learning curve**: The team needs to understand ArgoCD concepts (Applications, AppProjects, sync waves). Mitigation: Runbooks and internal documentation are maintained in the `docs/` directory of this repository.
- **Webhook latency**: Polling-based sync detection can introduce a 3-minute delay. Mitigation: GitHub webhooks are configured to trigger ArgoCD sync immediately on push.

## Alternatives Considered

### Flux CD

Flux is another mature GitOps operator for Kubernetes. It uses a pull-based model similar to ArgoCD. We chose ArgoCD because:

- ArgoCD provides a built-in web UI for visualizing application state, sync status, and resource health, which reduces the need for custom tooling.
- ArgoCD has native support for Kustomize overlays without additional controllers.
- The ArgoCD project has a larger community and broader adoption in production environments, based on CNCF survey data.

### Helm with CI-driven kubectl apply

The traditional approach of running `helm upgrade` or `kubectl apply` from the CI pipeline was considered. We rejected this because:

- It requires the CI system to have cluster credentials, expanding the attack surface.
- There is no continuous reconciliation; if someone manually edits a resource, the CI pipeline does not detect or correct the drift.
- Rollbacks require re-running a previous pipeline or manually constructing a `helm rollback` command, which is slower and more error-prone.

### Spinnaker

Spinnaker is a mature multi-cloud deployment platform. We rejected this because:

- Spinnaker requires significant operational overhead to run (multiple microservices, database, Redis, storage).
- The team's workloads are exclusively on Kubernetes/EKS, making Spinnaker's multi-cloud capabilities unnecessary.
- ArgoCD provides equivalent Kubernetes deployment features with a fraction of the operational complexity.
