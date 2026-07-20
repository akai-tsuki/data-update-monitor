resource "google_compute_instance" "otel_collector" {
  name         = "otel-collector-${var.environment}"
  machine_type = var.gce_machine_type
  zone         = var.zone
  tags         = ["otel-collector"]

  # 起動時にPub/Subの購読を開始するため、subscription・IAM権限が先に存在している必要がある
  depends_on = [
    google_project_service.apis,
    google_pubsub_subscription.otel_collector_logs,
    google_pubsub_subscription_iam_member.gce_otel_subscriber,
  ]

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = 20
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.subnet.id
    # 外部IPは付与しない（Cloud NAT経由で外部通信、IAP経由でSSH）
  }

  service_account {
    email  = google_service_account.gce_otel_sa.email
    scopes = ["cloud-platform"]
  }

  metadata = {
    environment                 = var.environment
    grafana_cloud_otlp_endpoint = var.grafana_cloud_otlp_endpoint
    grafana_cloud_instance_id   = var.grafana_cloud_instance_id
    # Grafana Cloud APIキーはSecret Manager経由で起動スクリプト内から取得する（メタデータには載せない）。

    # otel-collector/otel-collector-config.yaml をレンダリングした内容。
    # APIキーは埋め込まず __GRAFANA_CLOUD_API_KEY__ のプレースホルダのまま残るため、
    # このメタデータ自体に機密情報は含まれない（起動スクリプト側で置換する）。
    otel_collector_config = templatefile("${path.module}/../otel-collector/otel-collector-config.yaml", {
      project_id                  = var.project_id
      environment                 = var.environment
      grafana_cloud_otlp_endpoint = var.grafana_cloud_otlp_endpoint
      grafana_cloud_instance_id   = var.grafana_cloud_instance_id
    })
  }

  # Otel Collector(contrib)のインストール、Secret ManagerからのAPIキー取得・設定ファイルへの
  # 埋め込み、サービス起動を行う。Terraform側の${...}補間とbashの変数展開が衝突しないよう、
  # file()でそのまま読み込み、テンプレート処理は行っていない。
  metadata_startup_script = file("${path.module}/scripts/otel_collector_startup.sh")
}
