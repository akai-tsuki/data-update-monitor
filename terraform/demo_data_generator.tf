# デモ用の常設データ（demo-group-*）を維持するCloud Run Job + Cloud Scheduler。
# 本番のチェック処理（cloud_run_job.tf / scheduler.tf）とは無関係で、動作確認・デモ目的の
# 補助的な仕組み。詳細は demo_data_generator/README.md を参照。
#
# var.enable_demo_data_generator = false の場合、このファイルのリソース一式は作成されない
# （既に作成済みの場合は次の apply で削除される）。
#
# Cloud SchedulerジョブはGCPコンソール（Cloud Scheduler一覧のPause/Resume）から
# 開始・停止できる。IAPトンネルやローカルでのスクリプト常駐は不要。
# check_job用に作成済みのArtifact Registryリポジトリ・サービスアカウントを共用する。

resource "google_cloud_run_v2_job" "demo_data_generator" {
  count = var.enable_demo_data_generator ? 1 : 0

  name     = "demo-data-generator-${var.environment}"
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
        image = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.check_job_repo.repository_id}/demo-data-generator:latest"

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
          name  = "DEMO_GROUP_COUNT"
          value = tostring(var.demo_group_count)
        }
        env {
          name  = "DEMO_MAX_USERS_PER_GROUP"
          value = tostring(var.demo_max_users_per_group)
        }
      }

      max_retries = 1
      timeout     = "300s"
    }
  }
}

resource "google_cloud_scheduler_job" "demo_data_trigger" {
  count = var.enable_demo_data_generator ? 1 : 0

  name      = "demo-data-trigger-${var.environment}"
  region    = var.region
  schedule  = "*/${var.demo_data_interval_minutes} * * * *"
  time_zone = var.system_timezone

  depends_on = [google_project_service.apis]

  http_target {
    http_method = "POST"
    uri         = "https://${var.region}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${var.project_id}/jobs/${google_cloud_run_v2_job.demo_data_generator[0].name}:run"

    oauth_token {
      service_account_email = google_service_account.scheduler_sa.email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  retry_config {
    retry_count = 1
  }
}

resource "google_cloud_run_v2_job_iam_member" "scheduler_can_invoke_demo_data_generator" {
  count = var.enable_demo_data_generator ? 1 : 0

  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_job.demo_data_generator[0].name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.scheduler_sa.email}"
}
