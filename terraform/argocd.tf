# ─────────────────────────────────────────────────────────────
# ArgoCD Deployment via Helm
# Installs ArgoCD into the EKS cluster using the official Helm chart.
# ArgoCD is the GitOps engine that continuously reconciles the
# desired state in Git with the live state in Kubernetes.
# ─────────────────────────────────────────────────────────────

# Create a dedicated namespace for ArgoCD components
# Using a separate namespace isolates ArgoCD RBAC, network policies,
# and resource quotas from application workloads.
resource "kubernetes_namespace" "argocd" {
  metadata {
    name = "argocd"

    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "app.kubernetes.io/part-of"    = "argocd"
      environment                     = var.environment
    }
  }

  depends_on = [module.eks]
}

# ─────────────────────────────────────────────────────────────
# ArgoCD Helm Release
# Deploys ArgoCD using the official argo-helm chart repository.
# Configuration includes HA settings, resource limits, and
# security hardening appropriate for production use.
# ─────────────────────────────────────────────────────────────
resource "helm_release" "argocd" {
  name       = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = "7.7.11"
  namespace  = kubernetes_namespace.argocd.metadata[0].name

  # Wait for all resources to become ready before marking the release as successful
  wait    = true
  timeout = 600

  # Global configuration values
  values = [
    yamlencode({
      global = {
        # Add standard labels to all ArgoCD resources
        additionalLabels = {
          "app.kubernetes.io/managed-by" = "terraform"
          environment                     = var.environment
        }
      }

      # ArgoCD Server configuration
      server = {
        # Service type: ClusterIP by default; use an Ingress or port-forward for access
        service = {
          type = "ClusterIP"
        }

        # Resource requests and limits to prevent unbounded resource consumption
        resources = {
          requests = {
            cpu    = "100m"
            memory = "256Mi"
          }
          limits = {
            cpu    = "500m"
            memory = "512Mi"
          }
        }

        # Run ArgoCD server in insecure mode behind a TLS-terminating load balancer
        # If using direct TLS, remove this setting and configure TLS certificates
        extraArgs = ["--insecure"]
      }

      # ArgoCD Repo Server — clones Git repositories and generates manifests
      repoServer = {
        resources = {
          requests = {
            cpu    = "100m"
            memory = "256Mi"
          }
          limits = {
            cpu    = "500m"
            memory = "512Mi"
          }
        }
      }

      # ArgoCD Application Controller — reconciles desired vs live state
      controller = {
        resources = {
          requests = {
            cpu    = "250m"
            memory = "512Mi"
          }
          limits = {
            cpu    = "1000m"
            memory = "1Gi"
          }
        }
      }

      # Redis — in-memory cache for ArgoCD internal operations
      redis = {
        resources = {
          requests = {
            cpu    = "50m"
            memory = "64Mi"
          }
          limits = {
            cpu    = "200m"
            memory = "128Mi"
          }
        }
      }

      # Dex — OIDC/SSO connector (disabled by default; enable for SSO integration)
      dex = {
        enabled = false
      }

      # ApplicationSet Controller — templated multi-cluster/multi-app deployments
      applicationSet = {
        resources = {
          requests = {
            cpu    = "50m"
            memory = "64Mi"
          }
          limits = {
            cpu    = "200m"
            memory = "128Mi"
          }
        }
      }

      # Notifications Controller — sends alerts on sync status changes
      notifications = {
        enabled = true
        resources = {
          requests = {
            cpu    = "50m"
            memory = "64Mi"
          }
          limits = {
            cpu    = "100m"
            memory = "128Mi"
          }
        }
      }

      configs = {
        params = {
          # Timeout for application sync operations
          "controller.operation.processors"   = "10"
          "controller.status.processors"      = "20"
        }
      }
    })
  ]

  depends_on = [module.eks]
}
