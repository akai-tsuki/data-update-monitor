# ユーザー処理結果 データ欠損検知・アラートシステム 仕様設計

## 1. 概要

ユーザーが定期的に入力する処理結果の登録状況を監視し、一定期間データ登録がないユーザー
（「データ欠損ユーザー」）がいる場合に、運用者（Grafana Cloud利用）へアラート通知する仕組みを構築する。

> **用語について**：当初「未登録」という用語を使っていたが、システム未登録（アカウント未作成）
> と紛らわしいため、「一定期間データが登録されていない」ことを指す用語として「データ欠損」に
> 統一した（2026年7月）。

> **注記**：当初はDatadogを想定して設計していたが、検証環境の構築段階でDatadogアカウントを
> 準備できなかったため、Grafana Cloudへ切り替えた。Otel Collectorのexporter設定を変更するのみで
> 対応でき、GCP側のアーキテクチャ（データフロー、DB設計等）に変更はない。

## 2. 前提・規模

> **注記**：本ドキュメント中の規模感（グループ数・ユーザー数等）は、システム設計を検討するための
> **サンプル値**であり、実際の事業・システムの規模を示すものではありません。

| 項目 | 値（サンプル） |
|---|---|
| グループ数 | 数百 |
| ユーザー数 | 数万（各グループに所属） |
| 通常の登録頻度 | 1分に1回程度（ユーザーによって異なる想定） |
| チェック間隔 | 5分（仮値、変更可能） |
| データ欠損判定閾値 | 15分（仮値、変更可能） |

チェック間隔・閾値は固定値ではなく、環境変数または設定ファイルで変更可能とする。

## 3. データフロー

```
ユーザー入力
   ↓
Cloud SQL (PostgreSQL) … users テーブル / input_records テーブル
   ↓ (5分毎にポーリング)
Cloud Scheduler → Cloud Run Job（チェック処理）
   ↓
   ├─ グループ単位のデータ欠損ユーザー数・アクティブユーザー数 → Cloud Monitoring（カスタムメトリクス）
   │     ↓ (googlecloudmonitoring receiverが直接ポーリング)
   │   GCE上の Otel Collector
   │
   └─ データ欠損ユーザーの詳細（user_id等）→ Cloud Logging（構造化ログ）
         ↓ (Log Router sink)
       Pub/Sub topic
         ↓ (googlecloudpubsub receiver + googlecloudlogentryencoding extensionで購読・デコード)
       GCE上の Otel Collector
   ↓ (otlphttp exporter)
Grafana Cloud（Mimir/メトリクス, Loki/ログ）
   ├─ Dashboard: 全体・グループ単位のデータ欠損ユーザー数、アクティブユーザー数、
   │             データ欠損ユーザーのログを可視化
   └─ Alert rule: グループ単位のデータ欠損ユーザー数 > 0 でアラート発火
        （例:「グループAで3人データ欠損しています」）
   ↓
運用者がアラートを受信 → Grafana Cloud（Loki/Explore、またはDashboard内のログパネル）で
                        データ欠損ユーザーIDを確認
```

> **注記**：ログ経路は当初「Otel Collectorがgooglecloudlogging receiverでCloud Loggingを直接
> ポーリングする」想定だったが、そのようなreceiverはopentelemetry-collector-contribに存在しない
> ことが判明したため（2026年7月確認）、Log Router sink経由でPub/Subに転送する構成に変更した。
> メトリクス経路（googlecloudmonitoring receiver）は変更なし。

## 4. 検知タイミングに関する仕様

- チェックは5分間隔で実行するため、データ欠損判定の閾値を15分に設定していても、
  **実際の検知タイミングは最大20分（閾値15分 + チェック間隔5分のズレ）になり得る**。
  これは仕様として許容し、運用者にも明記する。

## 5. データベース設計

### 5.1 テーブル定義

```sql
-- ユーザー一覧テーブル（マスタ）
CREATE TABLE users (
    user_id      TEXT PRIMARY KEY,
    group_id     TEXT NOT NULL,
    status       TEXT NOT NULL DEFAULT 'active',  -- 'active' or 'disabled'
    -- その他ユーザー属性
);

CREATE INDEX idx_users_group  ON users (group_id);
CREATE INDEX idx_users_status ON users (status);

-- 処理結果登録テーブル
CREATE TABLE input_records (
    id             BIGSERIAL PRIMARY KEY,
    user_id        TEXT NOT NULL,
    processed_at   TIMESTAMPTZ NOT NULL,  -- ユーザが処理を実施した時刻（ユーザ処理時間）
    registered_at  TIMESTAMPTZ NOT NULL   -- データがDBに登録された時刻（データ登録時間）
    -- その他業務カラム
);

CREATE INDEX idx_input_records_user_registered
    ON input_records (user_id, registered_at DESC);
```

`processed_at`（ユーザ処理時間）と`registered_at`（データ登録時間）は別概念として分離している。
データ欠損判定は**データ登録時間**基準で行う（`processed_at`は判定には使わない。将来的な分析用途を
想定した保持）。

### 5.2 チェッククエリ（現行：B案 = 都度集計方式）

```sql
SELECT
    u.user_id,
    u.group_id,
    latest.last_registered_at
FROM users u
LEFT JOIN LATERAL (
    SELECT registered_at AS last_registered_at
    FROM input_records ir
    WHERE ir.user_id = u.user_id
    ORDER BY ir.registered_at DESC
    LIMIT 1
) latest ON true
WHERE u.status = 'active';
```

- `users` テーブルを起点にLEFT JOINすることで、一度も登録がないユーザー（新規ユーザー含む）も
  `last_registered_at = NULL` として検出できる。
- `status = 'active'` により、無効化（退会等）ユーザーはチェック対象から除外する。
- 新規ユーザーに対する猶予期間は設けない（登録直後でもデータ欠損判定の対象とする）。

### 5.3 将来の拡張：A案（最終登録時刻テーブルの別管理）

データ量が増加（目安：数百万レコード規模）し、都度集計のコストが無視できなくなった場合、
`user_last_input(user_id, group_id, last_registered_at)` のようなサマリテーブルを別途持ち、
`input_records` へのINSERT時にUPSERTする方式へ切り替える。

チェック処理の「集計・判定・出力」ロジック（5.4節以降、6章）はA案でも同一のインターフェースで
利用できるよう、クエリ部分とロジック部分を分離して実装する。

### 5.4 データ欠損判定ロジック

```
以下のいずれかに該当する場合、そのユーザーを「データ欠損」と判定する：
- last_registered_at が NULL（一度も登録なし）
- 現在時刻 - last_registered_at > 閾値（デフォルト15分）
```

判定後、group_id単位に集計し、以下2種類の出力を行う。書込内容の正確な仕様（メトリクスのkind・
ラベル・0埋めルール、ログの厳密なJSONスキーマ等）は
[`metrics-and-logs-spec.md`](./metrics-and-logs-spec.md) を参照。

- **Cloud Monitoringメトリクス**：グループごとのデータ欠損ユーザー数、およびアクティブユーザー数
- **Cloud Loggingログ**：データ欠損ユーザーの詳細一覧（下記フォーマット）

タイムスタンプのタイムゾーンは環境変数で設定可能（デフォルト`Asia/Tokyo`）。厳密な仕様は
[`metrics-and-logs-spec.md`](./metrics-and-logs-spec.md) 3章を参照。

```json
{
  "severity": "WARNING",
  "message": "user data not registered within threshold",
  "checked_at": "2026-07-19T19:50:00+09:00",
  "group_id": "group-001",
  "user_id": "user-12345",
  "last_registered_at": null,
  "status": "never_registered"
}
```

```json
{
  "severity": "WARNING",
  "message": "user data not registered within threshold",
  "checked_at": "2026-07-19T19:50:00+09:00",
  "group_id": "group-001",
  "user_id": "user-67890",
  "last_registered_at": "2026-07-19T19:32:00+09:00",
  "status": "stale",
  "elapsed_minutes": 18
}
```

## 6. メトリクス設計方針

> 厳密な仕様（メトリクスkind・値の型・ラベル・0埋めルール等）は
> [`metrics-and-logs-spec.md`](./metrics-and-logs-spec.md) を参照。

- **ユーザー単位のメトリクスは作成しない**（数万ユーザー分のカーディナリティはコスト・運用面で非現実的）。
- **グループ単位（数百系列）で集約**し、Cloud Monitoringのカスタムメトリクスとして出力する。出力は2種類。
  - `custom.googleapis.com/data_update_monitor/missing_data_user_count` — データ欠損ユーザー数
  - `custom.googleapis.com/data_update_monitor/active_user_count` — アクティブユーザー数
    （`users.status = 'active'`の数。ダッシュボードで全体の母数を示すために使う）
- ユーザー単位の詳細特定は、Cloud Loggingの構造化ログをGrafana Cloud（Loki）で検索することで対応する。

## 7. アラート設計方針（Grafana Cloud）

- Alert ruleはグループ単位のメトリクス（データ欠損ユーザー数）を対象とし、`> 0` 等の条件で発火する。
- 通知内容には「どのグループで何人データ欠損しているか」を含める（例：グループAで3人データ欠損しています）。
- 運用者はアラート受信後、Grafana CloudのExplore（Loki）またはDashboard内のログパネルで
  該当グループ・時間帯のログを検索し、データ欠損ユーザーIDを特定する。
- Dashboardでは以下を表示する（実装は`terraform/grafana_alerting.tf`、実装メモは
  [`grafana-implementation-notes.md`](./grafana-implementation-notes.md)）。
  1. 全グループのデータ欠損ユーザー数（最新値の合計）
  2. 全グループのアクティブユーザー数（最新値の合計）
  3. グループ別データ欠損ユーザー数（多い順のテーブル）
  4. データ欠損ユーザー数の推移（グループ別の時系列グラフ）
  5. データ欠損ユーザーのログ（user_idを確認するため）

## 8. チェック処理の実装方式

比較検討の結果、**Cloud Scheduler + Cloud Run (Job)** を採用する。

| 候補 | 採否 | 理由 |
|---|---|---|
| Cloud Scheduler + Cloud Run (Job) | **採用** | サーバーレスで運用負荷が低く、数万件規模の処理に十分な実行時間・リソースを確保できる |
| Cloud Scheduler + Cloud Functions | 見送り | 実行時間制限があり、データ量増加時の処理時間超過リスクがある |
| GKE CronJob | 見送り | 本要件のためだけにGKEを新設するのは過剰 |
| Cloud SQL + pg_cron | 見送り | DB内からCloud Monitoring/Loggingへの外部出力が困難 |
| GCE上でcron常駐 | 見送り | VM運用の保守コストが高い |
| Cloud Composer (Airflow) | 見送り | 単純な定期チェックにはオーバースペック |

## 9. Otel Collector構成

- GCE（GCE単体、GKE非使用）上でOtel Collectorを稼働（ディストリビューションはcontrib）。
- **メトリクス**：`googlecloudmonitoring` receiverでCloud Monitoringを直接ポーリング。
- **ログ**：Cloud LoggingをOtel Collectorが直接ポーリングするreceiverは
  opentelemetry-collector-contribに存在しない（同種の提案は
  [Issue #34056](https://github.com/open-telemetry/opentelemetry-collector-contrib/issues/34056)として
  "not planned" でクローズ済み、2026年7月確認）。そのため以下の経路を取る。
  - Cloud Logging → **Log Router sink** → **Pub/Subトピック**（`terraform/pubsub_logging.tf`）
  - Otel Collectorの `googlecloudpubsub` receiverが該当subscriptionを購読
  - Pub/Subメッセージは生の`LogEntry`（base64）のため、`googlecloudlogentryencoding` extensionで
    デコードする（旧来の組み込みencoding `cloud_logging` はv0.132.0で廃止済み）
- `otlphttp` exporterでGrafana CloudのOTLPエンドポイントへ送信（Basic認証：Instance ID + APIキー）。
- メトリクス側（`googlecloudmonitoring`）はPull型receiverのため、Collector再起動時の重複・欠損防止
  （チェックポイント管理）に留意する。ログ側はPub/Sub subscriptionのack機構に委ねるため、
  この懸念は当てはまらない。

## 10. GCP環境構成（検証環境）

Terraformで以下を構築（詳細は `terraform/README.md` 参照）。

- VPC / サブネット / Cloud NAT / ファイアウォール
- Cloud SQL for PostgreSQL（プライベートIPのみ）
- Secret Manager（DBパスワード、Grafana Cloud APIキー）
- Artifact Registry（Cloud Run Jobのイメージ格納）
- Cloud Run Job / Cloud Scheduler
- Pub/Subトピック・サブスクリプション、Log Router sink（Cloud Run Jobのログ転送用）
- GCEインスタンス（Otel Collector）
- 各種サービスアカウント・IAM

## 11. 未実装・今後の検討事項

- [x] チェック処理本体の実装（DBクエリ実行、集計、Cloud Monitoring/Loggingへの出力コード）
- [x] `users` / `input_records` テーブルのマイグレーションスクリプト
- [x] Otel Collectorの設定ファイル（otel-collector-config.yaml）
- [x] Grafana Cloud Alert rule / Dashboardの具体的な設定
- [x] チェック間隔・閾値の設定変更方式の実装（環境変数、`ALERT_THRESHOLD_MINUTES` /
      `check_interval_minutes`変数）
- [ ] 本番環境向けTerraform（可用性・削除保護等の見直し）
