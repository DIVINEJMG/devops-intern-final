# nginx-app.nomad.hcl - deploys the image that CI publishes to GHCR.
#
#   nomad job validate -var "image_tag=$(git rev-parse HEAD)" nomad/nginx-app.nomad.hcl
#   nomad job plan     -var "image_tag=$(git rev-parse HEAD)" nomad/nginx-app.nomad.hcl
#   nomad job run      -var "image_tag=$(git rev-parse HEAD)" nomad/nginx-app.nomad.hcl
#
# image_tag has no default on purpose: every deployment names an immutable
# commit-SHA tag that CI pushed, never "latest".

variable "image_repo" {
  type        = string
  description = "Registry path of the image (GHCR names are lower case)."
  default     = "ghcr.io/divinejmg/devops-intern-final"
}

variable "image_tag" {
  type        = string
  description = "Image tag to deploy: the full commit SHA that CI pushed."
}

job "nginx-app" {
  datacenters = ["dc1"]
  type        = "service"

  group "web" {
    count = 1

    network {
      # Nomad picks a free host port and maps it to container port 8080.
      port "http" {
        to = 8080
      }
    }

    service {
      name     = "nginx-app"
      port     = "http"
      provider = "consul"
      tags     = ["nginx", "web"]

      check {
        name     = "nginx-app-healthz"
        type     = "http"
        path     = "/healthz"
        interval = "10s"
        timeout  = "2s"
      }
    }

    # Rolling deployment: one allocation at a time, healthy for 10s before it
    # counts, 2m to get there, and roll back to the last good version if not.
    update {
      max_parallel      = 1
      health_check      = "checks"
      min_healthy_time  = "10s"
      healthy_deadline  = "2m"
      progress_deadline = "5m"
      auto_revert       = true
    }

    # Restart in place up to 3 times in 5 minutes, then mark the allocation
    # failed so the reschedule policy can place it again.
    restart {
      attempts = 3
      interval = "5m"
      delay    = "15s"
      mode     = "fail"
    }

    reschedule {
      attempts       = 5
      interval       = "1h"
      delay          = "30s"
      delay_function = "exponential"
      max_delay      = "5m"
      unlimited      = false
    }

    task "nginx" {
      driver = "docker"

      config {
        image = "${var.image_repo}:${var.image_tag}"
        ports = ["http"]

        # Docker labels read by Promtail (monitoring/promtail-config.yaml).
        # NOMAD_* values are filled in by Nomad when the task starts.
        labels {
          logging        = "promtail"
          job            = "${NOMAD_JOB_NAME}"
          service        = "nginx-app"
          nomad_alloc_id = "${NOMAD_ALLOC_ID}"
        }
      }

      resources {
        cpu    = 100 # MHz
        memory = 64  # MB
      }
    }
  }
}
