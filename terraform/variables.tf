variable "project_id" {
  description = "GCPプロジェクトID"
  type        = string
}

variable "region" {
  description = "リソースを配置するリージョン"
  type        = string
  default     = "asia-northeast1"
}

variable "zone" {
  description = "GCEインスタンスを配置するゾーン"
  type        = string
  default     = "asia-northeast1-a"
}

variable "environment" {
  description = "環境名（リソース名のサフィックスに使用）"
  type        = string
  default     = "validation"
}

# --------------------------------------------------------------------------
# Cloud SQL
# --------------------------------------------------------------------------
variable "db_tier" {
  description = "Cloud SQLのマシンタイプ（検証用に小さめのデフォルト）"
  type        = string
  default     = "db-custom-1-3840"
}

variable "db_name" {
  description = "作成するデータベース名"
  type        = string
  default     = "appdb"
}

variable "db_user" {
  description = "アプリケーション用DBユーザー名"
  type        = string
  default     = "app_user"
}

# --------------------------------------------------------------------------
# チェック処理の閾値（Cloud Run Jobへ環境変数として渡す）
# --------------------------------------------------------------------------
variable "alert_threshold_minutes" {
  description = "この分数以上データ登録がない場合にデータ欠損と判定する閾値"
  type        = number
  default     = 15
}

variable "check_interval_minutes" {
  description = "Cloud Schedulerによるチェック実行間隔（分）"
  type        = number
  default     = 5
}

variable "system_timezone" {
  description = "システム全体で使うタイムゾーン（IANA名）。ログのタイムスタンプ表示、Grafana Dashboardの表示、Cloud Schedulerのcron解釈に使う"
  type        = string
  default     = "Asia/Tokyo"
}

# --------------------------------------------------------------------------
# GCE（Otel Collector）
# --------------------------------------------------------------------------
variable "gce_machine_type" {
  description = "Otel CollectorをのせるGCEインスタンスのマシンタイプ"
  type        = string
  default     = "e2-small"
}

# --------------------------------------------------------------------------
# Grafana Cloud
# --------------------------------------------------------------------------
variable "grafana_cloud_otlp_endpoint" {
  description = "Grafana CloudのOTLPエンドポイント（例: https://otlp-gateway-prod-ap-northeast-0.grafana.net/otlp）。Grafana Cloudのポータル > Configuration > OpenTelemetry で確認できる"
  type        = string
}

variable "grafana_cloud_instance_id" {
  description = "Grafana CloudのInstance ID（OTLP認証のBasic認証ユーザー名として使用）"
  type        = string
}

variable "grafana_cloud_api_key" {
  description = "Grafana CloudのAPIキー/Access Policy Token（Secret Managerに格納。terraform.tfvarsで指定し、Gitにはコミットしないこと）"
  type        = string
  sensitive   = true
}

# --------------------------------------------------------------------------
# Grafana Cloud Alert rule / Dashboard（grafanaプロバイダで管理）
# --------------------------------------------------------------------------
variable "grafana_cloud_url" {
  description = "Grafana CloudスタックのURL（例: https://xxxxx.grafana.net）"
  type        = string
}

variable "grafana_sa_token" {
  description = "Grafana Cloudスタック内で発行したService Account Token（Admin権限。Dashboard/Alert rule管理用。Gitにはコミットしないこと）"
  type        = string
  sensitive   = true
}

variable "grafana_mimir_datasource_name" {
  description = "データ欠損ユーザー数メトリクスが格納されているGrafana内Prometheus/Mimirデータソース名（例: grafanacloud-xxxxx-prom）"
  type        = string
}

variable "grafana_loki_datasource_name" {
  description = "データ欠損ユーザーのログが格納されているGrafana内Lokiデータソース名（例: grafanacloud-xxxxx-logs）"
  type        = string
}

variable "alert_notification_email" {
  description = "データ欠損ユーザー検知アラートの通知先メールアドレス"
  type        = string
}

# --------------------------------------------------------------------------
# デモ用データ生成（demo_data_generator.tf）
# --------------------------------------------------------------------------
variable "enable_demo_data_generator" {
  description = "デモ用データ生成のCloud Run Job / Cloud Schedulerを構築するかどうか"
  type        = bool
  default     = false
}

variable "demo_group_count" {
  description = "デモ用に維持するグループ数（demo-group-1 〜 demo-group-N が作成される）"
  type        = number
  default     = 3
}

variable "demo_max_users_per_group" {
  description = "デモ用グループ1つあたりのユーザー数の最大値。実際の人数はグループごとに1〜この値の範囲でランダムに決まる"
  type        = number
  default     = 5
}

variable "demo_data_interval_minutes" {
  description = "デモ用「健全」ユーザーへ新しい入力を追加する間隔（分）"
  type        = number
  default     = 1
}
