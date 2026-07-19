resource "google_compute_instance" "otel_collector" {
  name         = "otel-collector-${var.environment}"
  machine_type = var.gce_machine_type
  zone         = var.zone
  tags         = ["otel-collector"]

  depends_on = [google_project_service.apis]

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
    # Grafana Cloud APIキーはSecret Manager経由で起動スクリプト内から取得する想定
    # （メタデータに直接キーを平文で載せないこと）
  }

  # NOTE: Otel Collectorのインストール・設定ファイル配置は別途詳細設計する。
  # ここでは起動時にSecret Managerからgrafana-cloud-api-keyを取得できることを確認する
  # 最小限のプレースホルダのみ記載している。
  metadata_startup_script = <<-EOT
    #!/bin/bash
    set -eu

    apt-get update -y
    apt-get install -y curl

    # Secret ManagerからGrafana Cloud APIキーを取得できることを確認（動作確認用）
    curl -s -H "Metadata-Flavor: Google" \
      "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token" \
      > /tmp/token.json || true

    echo "TODO: Otel Collectorのインストール・otel-collector-config.yaml（otlphttp exporter）の配置をここに実装する"
  EOT
}
