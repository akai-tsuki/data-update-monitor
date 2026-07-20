# マイグレーション

`users` / `input_records` テーブルを作成するための軽量マイグレーション機構。専用ツールは使わず、
連番のSQLファイルと小さな適用スクリプトのみで構成する。

## 構成

- `NNNN_*.sql` — 適用したい変更を記述したSQLファイル。ファイル名の昇順に適用される。
- `apply_migrations.py` — 未適用のSQLファイルを検出し、順番に適用するスクリプト。適用履歴は
  DB内の `schema_migrations` テーブルで管理する（同じファイルは二度適用されない）。

## 使い方

### 1. Python仮想環境の作成・依存パッケージのインストール

Ubuntu/Debianでは`venv`モジュールの実体パッケージが別途必要な場合がある。

```bash
sudo apt install python3.10-venv   # venv作成が失敗する場合のみ

python3 -m venv .venv
source .venv/bin/activate
pip install -r migrations/requirements.txt
```

### 2. Cloud SQLへの接続経路を確保する

Cloud SQLはプライベートIPのみで構築されているため（`terraform/sql.tf`）、パブリックIPを持たない
ローカル端末（自宅PC・WSL等）からは**インターネット経由では直接到達できない**。この場合、
`cloud-sql-proxy`を単体で使っても解決しない（`--private-ip`を付けてもVPCへの経路自体がないため）。

代わりに、同じVPC内に構築済みのGCEインスタンス（`otel-collector-validation`）を踏み台にし、
IAP経由のSSHポートフォワーディングでCloud SQLへトンネルする。

```bash
gcloud compute ssh otel-collector-validation \
  --zone=asia-northeast1-a \
  --tunnel-through-iap \
  -- -L 5432:<cloud_sql_private_ip>:5432 -N
```

- `<cloud_sql_private_ip>` は `terraform apply` の出力（`cloud_sql_private_ip`）の値。
- このコマンドはフォアグラウンドで接続を維持し続けるので、別ターミナルで次のステップを行う。
- ローカルの5432番ポートが他のプロセス（Docker等）に使われている場合は、
  `-L <空いているポート>:<cloud_sql_private_ip>:5432` として空きポートに変更し、
  後述の `DB_PORT` もそれに合わせる。

> VPC内から直接実行できる環境（GCE、Cloud Shell等）であれば、上記のトンネルは不要で
> `cloud-sql-proxy <project_id>:<region>:pg-validation --port 5432` や直接接続で問題ない。

### 3. 環境変数を設定して実行する

Cloud Run Job（`terraform/cloud_run_job.tf`）と同じ環境変数名を使用する。

```bash
export DB_HOST=127.0.0.1      # 上記トンネル経由の場合
export DB_NAME=appdb
export DB_USER=app_user
export DB_PASSWORD=$(gcloud secrets versions access latest --secret=db-password-validation)

python3 migrations/apply_migrations.py
```

## 新しいマイグレーションの追加

`NNNN_` の連番を1つ増やし、`migrations/` 直下に `.sql` ファイルを追加する。適用済みのファイルは
内容を変更しない（変更すると、既に適用済みの環境との間に差分が生まれるため）。

## seed/ — 一時的なテストデータ

`migrations/seed/` はスキーマ変更ではなくデータ投入用で、`apply_migrations.py` の対象外
（`migrations/` 直下ではなくサブディレクトリのため自動適用されない）。

`test_data.sql` / `cleanup_test_data.sql` は一時的な動作確認用。投入 → 確認 → cleanupで
都度削除する使い捨てデータ（`test-user-*`）。

継続的なデモ用データ（常設・定期更新）は、ローカルスクリプトではなく
[`../demo_data_generator/`](../demo_data_generator/)（Cloud Run Job + Cloud Scheduler）で
GCP側に構築している。IAPトンネルを開いたままにする必要はなく、GCPコンソールから開始・停止できる。
詳細は [`../demo_data_generator/README.md`](../demo_data_generator/README.md) を参照。
