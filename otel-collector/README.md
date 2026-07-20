# Otel Collector設定

GCEインスタンス（`otel-collector-*`）上で稼働するOtel Collectorの設定。仕様は
[`../docs/design.md`](../docs/design.md) 9章を参照。

## 構成

- `otel-collector-config.yaml` — Collector本体の設定テンプレート。`${...}`のプレースホルダは
  `terraform/gce_otel_collector.tf` の `templatefile()` がapply時に埋め込む。
  `__GRAFANA_CLOUD_API_KEY__` だけは意図的にTerraform側で埋め込まず、GCEの起動スクリプト
  （[`../terraform/scripts/otel_collector_startup.sh`](../terraform/scripts/otel_collector_startup.sh)）が
  起動時にSecret Managerから取得して置換する。
- 起動スクリプト本体は`terraform/scripts/`に置いている（Terraformの`file()`でそのまま読み込む
  ため、Terraform側の`${...}`補間とbashの変数展開が衝突しない）。

## 動作の流れ

**メトリクス**：`googlecloudmonitoring` receiverがCloud Monitoringを直接ポーリングする。

**ログ**：Otel CollectorがCloud Loggingを直接ポーリングするreceiverは
opentelemetry-collector-contribに存在しない
（[Issue #34056](https://github.com/open-telemetry/opentelemetry-collector-contrib/issues/34056)は
同種の提案だが "not planned" でクローズ済み、2026年7月確認）。そのため以下の経路を取る。

1. Cloud Run Jobのログを`terraform/pubsub_logging.tf`のLog Router sinkがPub/Subトピックへ転送する。
2. `terraform apply` 時、`otel-collector-config.yaml`をレンダリングした内容（APIキー以外は
   埋め込み済み）をインスタンスメタデータ`otel_collector_config`として渡す。
3. GCE起動時、`otel_collector_startup.sh`が以下を行う。
   - Otel Collector(contrib)の最新リリース(.deb)をGitHubから取得してインストール
   - メタデータから`otel_collector_config`を取得し `/etc/otelcol-contrib/config.yaml` に配置
   - Secret Managerから`grafana-cloud-api-key-*`を取得し、設定ファイル内のプレースホルダを置換
   - `otelcol-contrib` systemdサービスを起動
4. `googlecloudpubsub` receiverがPub/Subサブスクリプションを購読し、`google_cloud_logentry_encoding`
   extensionで生の`LogEntry`（base64）をOTelログにデコードする
   （過去にあった組み込みencoding `cloud_logging` はv0.132.0で廃止済みのため使用不可）。

## 動作確認済み（2026年7月）

実機（GCE, Otel Collector v0.156.0）で以下を確認済み。

- ログ: Cloud Run Job → Cloud Logging → Log Router sink → Pub/Sub → `googlecloudpubsub` receiver →
  `google_cloud_logentry_encoding` extension → `otlp_http` exporter → Grafana Cloud（Loki）
- メトリクス: Cloud MonitoringへのカスタムメトリクスWrite自体はcheck_job側のテストで確認済み。
  Collector経由の到達は、グループ単位でデータ欠損が1件以上ある状態で別途確認が必要
  （`check_job/reporter.py`は`counts_by_group`が空の場合、書込自体をスキップする仕様のため、
  全員登録済みの状態では`googlecloudmonitoring`の受信件数が0でも異常ではない）。

動かして初めて判明した、設計時点の想定との差異：

- extension IDは `googlecloudlogentryencoding` ではなく `google_cloud_logentry_encoding`
  （`googlecloudlogentry_encoding` は非推奨エイリアス）
- exporter IDは `otlphttp` ではなく `otlp_http`（`otlphttp` は非推奨エイリアス）
- `otelcol-contrib` systemdサービスは専用ユーザーで動くため、起動スクリプトが配置する
  `config.yaml` の所有者・権限を明示的に合わせる必要がある（root所有のままだとpermission denied）

## 既知の未解決事項

- **`googlecloudmonitoring` receiverの再起動時の重複・欠損（docs/design.md 9章）**：
  メトリクス側はPull型receiverのため、チェックポイント管理（`file_storage`拡張等によるカーソル
  永続化）は未実装。Collector再起動をまたぐと、直近ポーリング分のメトリクスが重複または
  欠落しうる。検証環境では許容し、本番移行時に対応を検討する。ログ側はPub/Sub subscriptionの
  ack機構に委ねるため、この懸念は当てはまらない。

## 動作確認方法

```bash
gcloud compute ssh otel-collector-validation --zone=asia-northeast1-a --tunnel-through-iap

# インスタンス内で
sudo systemctl status otelcol-contrib
sudo journalctl -u otelcol-contrib -f
```

`journalctl -f`はreceiver/exporterの正常系（メッセージ受信・送信）を1件ごとにログ出力しないため、
起動時のエラー以外の切り分けには次のCollector自己メトリクス（デフォルトで
`http://127.0.0.1:8888/metrics`にPrometheus形式で公開されている。設定変更・再起動は不要）の方が
確実。実際にこの一連の動作確認でも、ここで初めて「Pub/Subからの受信は成功しているが
Grafanaへの送信で失敗している」ような切り分けができた。

```bash
curl -s http://127.0.0.1:8888/metrics | grep -i receiver_accepted   # 受信できているか
curl -s http://127.0.0.1:8888/metrics | grep -i receiver_refused    # デコード等で拒否されていないか
curl -s http://127.0.0.1:8888/metrics | grep -i exporter_sent       # Grafana Cloudへ送信できているか
curl -s http://127.0.0.1:8888/metrics | grep -i exporter_send_failed
```

いずれも`{receiver="googlecloudpubsub", ...}` / `{exporter="otlp_http", ...}`のラベルで
signal（logs/metrics）ごとに件数が出る。`accepted`は増えているのに`exporter_sent`が増えない
場合はexporter側（認証・エンドポイント）を、`accepted`自体が0のままならreceiver側
（Pub/Sub購読・デコード）を疑う、という切り分けに使える。

Grafana Cloud側でMimir/LokiにCloud Monitoring/Loggingのデータが実際に表示されるかは、
Grafana CloudのExplore画面から確認する。
