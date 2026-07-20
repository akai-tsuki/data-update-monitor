# check_job — チェック処理本体

データ欠損ユーザー（一定期間データ登録がないユーザー）を検知し、グループ単位のメトリクスを
Cloud Monitoringへ、データ欠損ユーザーの詳細をCloud Loggingへ出力するCloud Run Jobの実装。
仕様の詳細は [`../docs/design.md`](../docs/design.md) の3〜6章を参照。

## 構成

`docs/design.md` 5.3節の方針（クエリ部とロジック部の分離）に沿って、レイヤーごとにモジュールを分けている。

| モジュール | 役割 |
|---|---|
| `config.py` | 環境変数の読み込み（`terraform/cloud_run_job.tf` の env と対応） |
| `repository.py` | DBから `users` × 最終データ登録時刻（`registered_at`）を取得するクエリ層（現行はB案＝都度集計） |
| `checker.py` | データ欠損判定・グループ単位集計（データ欠損ユーザー数・アクティブユーザー数）を行う純粋なロジック層（DB・GCP依存なし） |
| `reporter.py` | Cloud Monitoringへのメトリクス書込（`missing_data_user_count` / `active_user_count`）・標準出力への構造化ログ出力 |
| `main.py` | 上記を順に呼び出すエントリポイント |

ログはCloud Loggingへ直接APIを呼ぶのではなく、構造化JSONを標準出力に書き出し、Cloud Run側の
自動収集に任せる方式にしている。

## ローカルでのテスト実行

`checker.py` はDB・GCPに依存しない純粋なロジックなので、ユニットテストはローカルで完結する。

```bash
source .venv/bin/activate
pip install -r check_job/requirements-dev.txt
pytest check_job/tests/
```

## ローカルでの実行（DB接続あり）

Cloud SQLへの接続経路は [`../migrations/README.md`](../migrations/README.md) と同様（プライベートIP
のみのため、IAP経由のSSHポートフォワーディング等が必要）。

```bash
export DB_HOST=127.0.0.1
export DB_NAME=appdb
export DB_USER=app_user
export DB_PASSWORD=$(gcloud secrets versions access latest --secret=db-password-validation)
export GCP_PROJECT_ID=user-input-alert-made2026
export ALERT_THRESHOLD_MINUTES=15
export APP_TIMEZONE=Asia/Tokyo   # 省略時のデフォルトもAsia/Tokyo。ログのタイムスタンプ表示に使う

python3 -m check_job.main
```

Cloud Monitoringへの書込には、実行環境（ローカルの場合はADC）に `roles/monitoring.metricWriter`
相当の権限が必要。

`APP_TIMEZONE`はIANAタイムゾーン名（`Asia/Tokyo`、`UTC`等）で指定する。判定ロジック自体は
タイムゾーンに依存せず正しく動作し、ログの`checked_at`・`last_registered_at`の表示形式にのみ影響する
（詳細: [`../docs/metrics-and-logs-spec.md`](../docs/metrics-and-logs-spec.md)）。

## コンテナイメージのビルド・push

```bash
docker build -f check_job/Dockerfile -t check-job .

docker tag check-job <artifact_registry_repo_url>/check-job:latest
docker push <artifact_registry_repo_url>/check-job:latest
```

`<artifact_registry_repo_url>` は `terraform apply` の出力値。push後、
`terraform/cloud_run_job.tf` の `image` をプレースホルダからこのイメージに差し替えて
`terraform apply` を再実行する。
