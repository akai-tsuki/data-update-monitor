# チェックシステム 検証環境 Terraform

ユーザーの処理結果登録状況をチェックし、Grafana Cloudへアラート連携するシステムの
検証（validation）環境一式を構築するTerraformコードです。

## 構築されるリソース

- VPC / サブネット / Cloud NAT / ファイアウォール
- Cloud SQL for PostgreSQL（プライベートIPのみ）
- Secret Manager（DBパスワード、Grafana Cloud APIキー）
- Artifact Registry（Cloud Run Jobのイメージ格納）
- Pub/Subトピック・サブスクリプション、Log Router sink（Cloud Run Jobのログ転送用）
- Cloud Run Job（チェック処理本体。イメージは後述の通り別途pushが必要）
- Cloud Scheduler（Cloud Run Jobを定期実行）
- GCEインスタンス（Otel Collector稼働用）
- Grafana Cloud側のAlert rule / Dashboard（`grafana`プロバイダ、`grafana_alerting.tf`）
- デモ用データ生成のCloud Run Job / Cloud Scheduler（動作確認・デモ専用、`demo_data_generator.tf`。
  詳細は[`../demo_data_generator/README.md`](../demo_data_generator/README.md)）
- 各種サービスアカウント・IAM権限

## 前提条件

- Terraform >= 1.5.0
- gcloud CLIでの認証済み（`gcloud auth application-default login`）
- 対象プロジェクトの請求先アカウント設定済み
- Terraformを実行するユーザー/サービスアカウントに、プロジェクトオーナーもしくは
  各リソース作成に必要な権限があること
- Grafana Cloudスタック内で発行したService Account Token（Admin権限。Alert rule / Dashboard管理用。
  Administration > Users and access > Service accountsから作成。Grafana CloudポータルのAccess
  Policyトークンとは別物）

## 使い方

```bash
# 1. 変数ファイルを準備
cp terraform.tfvars.example terraform.tfvars
# terraform.tfvars を編集し、project_id, grafana_cloud_api_key 等を設定

# 2. 初期化
terraform init

# 3. 内容確認
terraform plan

# 4. 適用
terraform apply
```

## 適用後に必要な作業（このTerraformの範囲外）

1. **チェック処理の実装・イメージpush**
   `check_job/`（[`../check_job/README.md`](../check_job/README.md)）で実装・ビルド・push・
   デプロイ・実機動作確認済みです。

2. **DBスキーマ作成**
   `users` / `input_records` テーブルは本Terraformでは作成していません。
   Cloud SQL Auth Proxy等で接続し、別途マイグレーションを実行してください。

3. **Otel Collectorの設定**
   `gce_otel_collector.tf` の起動スクリプト（`scripts/otel_collector_startup.sh`）とCollector設定
   （`../otel-collector/otel-collector-config.yaml`）は実装・実機動作確認済みです。ログはCloud Run
   Jobから Log Router sink → Pub/Sub（`pubsub_logging.tf`）経由でCollectorが購読する構成です
   （`googlecloudlogging` receiverは実在しないため不採用、詳細は
   [`../docs/design.md`](../docs/design.md) 9章）。動作確認時に判明した詳細や既知の未解決事項は
   [`../otel-collector/README.md`](../otel-collector/README.md) を参照してください。

4. **Grafana Cloud Alert / Dashboard設定**
   `grafana_alerting.tf` で実装済みです。グループ単位のデータ欠損ユーザー数（`custom.googleapis.com/
   data_update_monitor/missing_data_user_count`）が0より大きいグループがあればメールで通知します。
   Dashboardは、全体のデータ欠損ユーザー数／アクティブユーザー数（Stat）、グループ別データ欠損
   ユーザー数（多い順のTable）、その推移（Timeseries）、データ欠損ユーザーのログ（Loki）の
   5パネル構成です。`grafana_mimir_datasource_name`（Prometheus/Mimirデータソース名）、
   `grafana_loki_datasource_name`（Lokiデータソース名）、`alert_notification_email`の設定が必要です。

5. **デモ用データ生成のイメージpush**
   `demo_data_generator.tf` の `image` は `demo-data-generator:latest` を指しますが、
   check_jobと同様に事前にイメージのビルド・pushが必要です（未pushの状態で`apply`すると
   Cloud Run Jobの作成に失敗します）。手順は
   [`../demo_data_generator/README.md`](../demo_data_generator/README.md) を参照してください。

## 検証環境における簡略化ポイント（本番移行時に見直すこと）

- Cloud SQLの `deletion_protection` は `false`（誤って `terraform destroy` してもすぐ削除される）
- Cloud SQLは単一ゾーン・スタンバイなし（可用性が必要な場合はHA構成に変更）
- GCEインスタンスは単一台構成（冗長化なし）
- IAMは必要最小限を意識しているが、本番投入前に権限の棚卸しを推奨
