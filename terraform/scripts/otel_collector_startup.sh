#!/bin/bash
# GCE起動スクリプト。Otel Collector(contrib)をインストールし、Secret ManagerからGrafana Cloud
# APIキーを取得して設定ファイルに埋め込んだ上で起動する。
#
# Terraformのmetadata_startup_scriptにはfile()でそのまま渡しており、Terraform側の
# ${...}補間は一切行っていない（bashの変数展開とTerraformの補間構文が衝突するのを避けるため）。
# 必要な値はすべてインスタンスメタデータ経由で実行時に取得する。
set -eu -o pipefail

apt-get update -y
apt-get install -y curl jq

# --- メタデータから設定値を取得 ---
PROJECT_ID=$(curl -s -H "Metadata-Flavor: Google" \
  "http://metadata.google.internal/computeMetadata/v1/project/project-id")
ENVIRONMENT=$(curl -s -H "Metadata-Flavor: Google" \
  "http://metadata.google.internal/computeMetadata/v1/instance/attributes/environment")

# --- Otel Collector (contrib) の最新安定版をインストール ---
LATEST_URL=$(curl -sL -o /dev/null -w '%{url_effective}' \
  "https://github.com/open-telemetry/opentelemetry-collector-releases/releases/latest")
VERSION=$(basename "$LATEST_URL" | sed 's/^v//')

curl -sL -o /tmp/otelcol-contrib.deb \
  "https://github.com/open-telemetry/opentelemetry-collector-releases/releases/download/v${VERSION}/otelcol-contrib_${VERSION}_linux_amd64.deb"
dpkg -i /tmp/otelcol-contrib.deb || apt-get install -f -y

# --- 設定ファイルの配置 ---
# project_id / environment / grafana_cloud_otlp_endpoint / grafana_cloud_instance_id /
# cloud_run_job_name はTerraform（templatefile）側で埋め込み済み。
# APIキーだけはプレースホルダのままなので、ここでSecret Managerから取得して置換する。
curl -s -H "Metadata-Flavor: Google" \
  "http://metadata.google.internal/computeMetadata/v1/instance/attributes/otel_collector_config" \
  > /etc/otelcol-contrib/config.yaml

ACCESS_TOKEN=$(curl -s -H "Metadata-Flavor: Google" \
  "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token" \
  | jq -r .access_token)

GRAFANA_API_KEY=$(curl -s \
  -H "Authorization: Bearer ${ACCESS_TOKEN}" \
  "https://secretmanager.googleapis.com/v1/projects/${PROJECT_ID}/secrets/grafana-cloud-api-key-${ENVIRONMENT}/versions/latest:access" \
  | jq -r .payload.data | base64 -d)

sed -i "s|__GRAFANA_CLOUD_API_KEY__|${GRAFANA_API_KEY}|" /etc/otelcol-contrib/config.yaml

# otelcol-contribサービスはroot以外の専用ユーザーで動作するため、そのユーザーが読める
# 所有者・権限に設定する（サービスに設定済みのUser/Groupを動的に取得して合わせる）。
SERVICE_USER=$(systemctl show otelcol-contrib -p User --value)
SERVICE_GROUP=$(systemctl show otelcol-contrib -p Group --value)
chown "${SERVICE_USER:-root}:${SERVICE_GROUP:-root}" /etc/otelcol-contrib/config.yaml
chmod 640 /etc/otelcol-contrib/config.yaml

systemctl enable otelcol-contrib
systemctl restart otelcol-contrib
