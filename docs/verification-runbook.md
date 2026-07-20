# 動作確認runbook

システム全体（DB → チェック処理 → Cloud Monitoring/Logging → Otel Collector → Grafana Cloud）が
エンドツーエンドで動作しているかを確認する手順。各コンポーネントの詳細（構成・実装）は
それぞれのREADMEを参照し、このドキュメントは「通しで確認する手順」に絞る。

## 0. 前提

- `terraform apply` 済みで、各リソース（Cloud SQL、Cloud Run Job、Otel Collector等）が作成されていること
- ローカル端末に `gcloud` CLI・Python仮想環境（`.venv`）がセットアップ済みであること
  （[`../migrations/README.md`](../migrations/README.md) の手順1参照）

## 1. Cloud SQLへの接続経路を確保する

Cloud SQLはプライベートIPのみのため、GCEインスタンス（`otel-collector-*`）を踏み台にした
IAP経由のSSHポートフォワーディングが必要（詳細: [`../migrations/README.md`](../migrations/README.md) 手順2）。

```bash
gcloud compute ssh otel-collector-validation \
  --zone=asia-northeast1-a \
  --tunnel-through-iap \
  -- -L 5432:<cloud_sql_private_ip>:5432 -N
```

このターミナルは接続を維持したまま、以降の作業は別ターミナルで行う。

```bash
export DB_HOST=127.0.0.1
export DB_NAME=appdb
export DB_USER=app_user
export DB_PASSWORD=$(gcloud secrets versions access latest --secret=db-password-validation)
export GCP_PROJECT_ID=<project_id>
```

## 2. データを用意する

以下のいずれか、または両方。

- **一時的な検証用データ**：[`../migrations/seed/test_data.sql`](../migrations/seed/test_data.sql) を
  psqlで投入し、確認後は[`cleanup_test_data.sql`](../migrations/seed/cleanup_test_data.sql)で削除する
  （手順: [`../migrations/README.md`](../migrations/README.md) の「seed/」節）。
- **常設のデモデータ**：[`../demo_data_generator/README.md`](../demo_data_generator/README.md) の通り、
  Cloud Schedulerを有効化しておけば自動的に混在データが維持される。

## 3. チェック処理を手動実行する

```bash
gcloud run jobs execute check-job-validation --region=asia-northeast1
```

## 4. ログを確認する

```bash
gcloud logging read 'resource.type="cloud_run_job" AND resource.labels.job_name="check-job-validation"' \
  --limit=20 --format="table(timestamp, textPayload)" --freshness=10m
```

`checked N users, M missing data across K groups` という行と、`status`/`user_id`等を含む
構造化JSON（データ欠損ユーザーがいる場合）が出力されていれば正常。ログの正確なフォーマットは
[`metrics-and-logs-spec.md`](./metrics-and-logs-spec.md) 3章を参照。

## 5. Cloud Monitoringのメトリクスを直接確認する

Otel Collector/Grafanaを経由せず、Cloud Monitoring側に実際に書き込まれているかを直接確認する
（切り分けの基本形）。

```bash
for METRIC in missing_data_user_count active_user_count; do
  echo "=== $METRIC ==="
  curl -s -G "https://monitoring.googleapis.com/v3/projects/${GCP_PROJECT_ID}/timeSeries" \
    -H "Authorization: Bearer $(gcloud auth print-access-token)" \
    --data-urlencode "filter=metric.type=\"custom.googleapis.com/data_update_monitor/$METRIC\"" \
    --data-urlencode "interval.endTime=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --data-urlencode "interval.startTime=$(date -u -d '-10 minutes' +%Y-%m-%dT%H:%M:%SZ)" \
  | python3 -c "
import json, sys
data = json.load(sys.stdin)
for ts in data.get('timeSeries', []):
    print(ts['metric']['labels'].get('group_id'), ts['points'][0]['value'].get('int64Value'))
"
done
```

各グループの値が出力されれば、check_job → Cloud Monitoringの経路は正常。

## 6. Otel Collectorを確認する

```bash
gcloud compute ssh otel-collector-validation --zone=asia-northeast1-a --tunnel-through-iap
sudo systemctl status otelcol-contrib
sudo journalctl -u otelcol-contrib -n 30 --no-pager
```

`Everything is ready. Begin running and processing data.` まで到達し、`error`が出ていなければ正常。

`journalctl`だけでは受信・送信の正常系が1件ごとにログ出力されないため、切り分けにはCollectorの
自己メトリクス（`http://127.0.0.1:8888/metrics`、デフォルトで公開されている）を使う方が確実。

```bash
curl -s http://127.0.0.1:8888/metrics | grep -i receiver_accepted   # 受信できているか
curl -s http://127.0.0.1:8888/metrics | grep -i receiver_refused    # デコード等で拒否されていないか
curl -s http://127.0.0.1:8888/metrics | grep -i exporter_sent       # Grafana Cloudへ送信できているか
curl -s http://127.0.0.1:8888/metrics | grep -i exporter_send_failed
```

`accepted`は増えているが`exporter_sent`が増えない・`exporter_send_failed`が増える場合は、
`journalctl`でexporterのエラーメッセージ（認証エラー等）を確認する。
詳細: [`../otel-collector/README.md`](../otel-collector/README.md)。

## 7. Grafana Cloudを確認する

- **Dashboard**: 「データ更新監視」フォルダのDashboardを開き、5パネル（データ欠損数/アクティブ数の
  Stat、グループ別Table、推移のTimeseries、ログ）にデータが表示されているか確認する
- **Alert rule**: 「Alerts & IRM」→「Alerting」→「Alert rules」の「データ欠損ユーザー検知」を開き、
  データ欠損ユーザーがいるグループの状態が`Firing`になっているか、Instancesタブでグループごとの
  インスタンスが確認できるかを見る
- **メール通知**: Alertが発火してから数分以内に、設定したメールアドレスに通知が届くか確認する

パネルが「No data」になる等の典型的な落とし穴は
[`grafana-implementation-notes.md`](./grafana-implementation-notes.md) を参照。

## 8. 後片付け

```bash
PGPASSWORD=$DB_PASSWORD psql -h 127.0.0.1 -U app_user -d appdb \
  -f migrations/seed/cleanup_test_data.sql
```

デモ用データ生成を一時停止したい場合は、Cloud SchedulerでPauseする
（[`../demo_data_generator/README.md`](../demo_data_generator/README.md)）。

## トラブルシューティング早見表

| 症状 | 主な原因・対処 |
|---|---|
| Otel Collectorが起動に失敗する / configエラー | コンポーネントID・extension名のスペルミス。特に `googlecloudlogentry_encoding`（非推奨）と `google_cloud_logentry_encoding`（正式）、`otlphttp`（非推奨）と `otlp_http`（正式）を混同しやすい |
| `config.yaml`の読み込みで`permission denied` | `otelcol-contrib`は専用ユーザーで動くため、起動スクリプトで配置したファイルの所有者・権限を合わせる必要がある |
| exporterで`401 Unauthorized` | Grafana Cloud APIキー（OTLP用）が失効・不一致。Secret Manager更新後、GCEインスタンスをリセットしないと反映されない点に注意 |
| Grafana Dashboardの Stat/Table パネルが「No data」 | `instant`クエリがこの環境で機能しない既知の問題。Rangeクエリ+`reduce` transformationへ変更する（[`grafana-implementation-notes.md`](./grafana-implementation-notes.md)） |
| `terraform apply`でContact Pointの削除が409エラー | 新旧リソースで`name`が重複している。`terraform state rm`で旧リソースをTerraform管理から外す |
| Pub/Subに何もメッセージが届かない | Otel Collectorが起動していると同じsubscriptionを取り合うため、`gcloud pubsub subscriptions pull`だけでは切り分けにならない。Collectorを一時停止してから確認する |
