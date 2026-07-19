# NOTE:
# imageは初回applyの時点ではまだビルドされていないため、暫定的にプレースホルダイメージを指定している。
# 実際のチェック処理を実装したイメージをArtifact Registryへpushした後、
# `terraform apply` を再実行して image を差し替えること。
#   例: ${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.check_job_repo.repository_id}/check-job:latest

resource "google_cloud_run_v2_job" "check_job" {
  name     = "check-job-${var.environment}"
  location = var.region

  depends_on = [google_project_service.apis]

  template {
    template {
      service_account = google_service_account.cloud_run_job_sa.email

      # Cloud SQL(プライベートIP)へ到達するため、VPCへ直接接続する
      vpc_access {
        network_interfaces {
          network    = google_compute_network.vpc.id
          subnetwork = google_compute_subnetwork.subnet.id
        }
        egress = "PRIVATE_RANGES_ONLY"
      }

      containers {
        image = "us-docker.pkg.dev/cloudrun/container/job:latest" # プレースホルダ。実装イメージに差し替える

        env {
          name  = "DB_HOST"
          value = google_sql_database_instance.postgres.private_ip_address
        }
        env {
          name  = "DB_NAME"
          value = var.db_name
        }
        env {
          name  = "DB_USER"
          value = var.db_user
        }
        env {
          name = "DB_PASSWORD"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.db_password.secret_id
              version = "latest"
            }
          }
        }
        env {
          name  = "ALERT_THRESHOLD_MINUTES"
          value = tostring(var.alert_threshold_minutes)
        }
        env {
          name  = "GCP_PROJECT_ID"
          value = var.project_id
        }
      }

      max_retries = 1
      timeout     = "300s"
    }
  }
}
