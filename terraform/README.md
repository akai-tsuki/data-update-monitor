# チェックシステム 検証環境 Terraform

ユーザーの処理結果登録状況をチェックし、Grafana Cloudへアラート連携するシステムの
検証（validation）環境一式を構築するTerraformコードです。

## 構築されるリソース

- VPC / サブネット / Cloud NAT / ファイアウォール
- Cloud SQL for PostgreSQL（プライベートIPのみ）
- Secret Manager（DBパスワード、Grafana Cloud APIキー）
- Artifact Registry（Cloud Run Jobのイメージ格納）
- Cloud Run Job（チェック処理本体。イメージは後述の通り別途pushが必要）
- Cloud Scheduler（Cloud Run Jobを定期実行）
- GCEインスタンス（Otel Collector稼働用。設定ファイルは別途詳細化）
- 各種サービスアカウント・IAM権限

## 前提条件

- Terraform >= 1.5.0
- gcloud CLIでの認証済み（`gcloud auth application-default login`）
- 対象プロジェクトの請求先アカウント設定済み
- Terraformを実行するユーザー/サービスアカウントに、プロジェクトオーナーもしくは
  各リソース作成に必要な権限があること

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
   `cloud_run_job.tf` の `image` はプレースホルダです。
   チェック処理（DBクエリ→集計→Cloud Monitoring/Loggingへ出力）を実装したコンテナイメージを、
   `artifact_registry_repo_url` の出力先へpushし、`cloud_run_job.tf` の image を差し替えて
   再度 `terraform apply` してください。

2. **DBスキーマ作成**
   `users` / `input_records` テーブルは本Terraformでは作成していません。
   Cloud SQL Auth Proxy等で接続し、別途マイグレーションを実行してください。

3. **Otel Collectorの設定**
   `gce_otel_collector.tf` の起動スクリプトは動作確認用のプレースホルダです。
   Otel Collectorのインストール、`googlecloudmonitoring` / `googlecloudlogging` receiver、
   `otlphttp` exporter（Grafana Cloud向け）を含む設定ファイル（otel-collector-config.yaml）の配置は
   別途詳細設計・実装が必要です。

4. **Grafana Cloud Alert / Dashboard設定**
   Grafana Cloud側のアラートルール（グループ単位の未登録数）、Dashboardの作成は
   Grafana Cloudコンソール、またはTerraformの`grafana`プロバイダで別途行ってください。

## 検証環境における簡略化ポイント（本番移行時に見直すこと）

- Cloud SQLの `deletion_protection` は `false`（誤って `terraform destroy` してもすぐ削除される）
- Cloud SQLは単一ゾーン・スタンバイなし（可用性が必要な場合はHA構成に変更）
- GCEインスタンスは単一台構成（冗長化なし）
- IAMは必要最小限を意識しているが、本番投入前に権限の棚卸しを推奨
