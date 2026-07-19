# ユーザー処理結果 未登録検知・アラートシステム 仕様設計

## 1. 概要

ユーザーが定期的に入力する処理結果の登録状況を監視し、一定期間登録がないユーザーが
いる場合に、運用者（Grafana Cloud利用）へアラート通知する仕組みを構築する。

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
| 未登録判定閾値 | 15分（仮値、変更可能） |

チェック間隔・閾値は固定値ではなく、環境変数または設定ファイルで変更可能とする。

## 3. データフロー

```
ユーザー入力
   ↓
Cloud SQL (PostgreSQL) … users テーブル / input_records テーブル
   ↓ (5分毎にポーリング)
Cloud Scheduler → Cloud Run Job（チェック処理）
   ↓
   ├─ グループ単位の未登録ユーザー数 → Cloud Monitoring（カスタムメトリクス）
   └─ 未登録ユーザーの詳細（user_id等）→ Cloud Logging（構造化ログ）
   ↓
GCE上の Otel Collector（googlecloudmonitoring / googlecloudlogging receiver）
   ↓ (otlphttp exporter)
Grafana Cloud（Mimir/メトリクス, Loki/ログ）
   ├─ Dashboard: グループ単位の未登録ユーザー数を可視化
   └─ Alert rule: 未登録ユーザー数 > 0 でアラート発火
        （例:「グループAで◯人データ登録がされていません」）
   ↓
運用者がアラートを受信 → Grafana Cloud（Loki/Explore）で未登録ユーザーIDを確認
```

## 4. 検知タイミングに関する仕様

- チェックは5分間隔で実行するため、未登録判定の閾値を15分に設定していても、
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
    id           BIGSERIAL PRIMARY KEY,
    user_id      TEXT NOT NULL,
    created_at   TIMESTAMPTZ NOT NULL
    -- その他業務カラム
);

CREATE INDEX idx_input_records_user_created
    ON input_records (user_id, created_at DESC);
```

### 5.2 チェッククエリ（現行：B案 = 都度集計方式）

```sql
SELECT
    u.user_id,
    u.group_id,
    latest.last_input_at
FROM users u
LEFT JOIN LATERAL (
    SELECT created_at AS last_input_at
    FROM input_records ir
    WHERE ir.user_id = u.user_id
    ORDER BY ir.created_at DESC
    LIMIT 1
) latest ON true
WHERE u.status = 'active';
```

- `users` テーブルを起点にLEFT JOINすることで、一度も登録がないユーザー（新規ユーザー含む）も
  `last_input_at = NULL` として検出できる。
- `status = 'active'` により、無効化（退会等）ユーザーはチェック対象から除外する。
- 新規ユーザーに対する猶予期間は設けない（登録直後でも未登録判定の対象とする）。

### 5.3 将来の拡張：A案（最終登録時刻テーブルの別管理）

データ量が増加（目安：数百万レコード規模）し、都度集計のコストが無視できなくなった場合、
`user_last_input(user_id, group_id, last_input_at)` のようなサマリテーブルを別途持ち、
`input_records` へのINSERT時にUPSERTする方式へ切り替える。

チェック処理の「集計・判定・出力」ロジック（5.4節以降、6章）はA案でも同一のインターフェースで
利用できるよう、クエリ部分とロジック部分を分離して実装する。

### 5.4 未登録判定ロジック

```
以下のいずれかに該当する場合、そのユーザーを「未登録」と判定する：
- last_input_at が NULL（一度も登録なし）
- 現在時刻 - last_input_at > 閾値（デフォルト15分）
```

判定後、group_id単位に集計し、以下2種類の出力を行う。

- **Cloud Monitoringメトリクス**：グループごとの未登録ユーザー数
- **Cloud Loggingログ**：未登録ユーザーの詳細一覧（下記フォーマット）

```json
{
  "severity": "WARNING",
  "message": "user input not registered within threshold",
  "group_id": "group-001",
  "user_id": "user-12345",
  "last_input_at": null,
  "status": "never_registered"
}
```

```json
{
  "severity": "WARNING",
  "message": "user input not registered within threshold",
  "group_id": "group-001",
  "user_id": "user-67890",
  "last_input_at": "2026-07-19T10:32:00Z",
  "status": "stale",
  "elapsed_minutes": 18
}
```

## 6. メトリクス設計方針

- **ユーザー単位のメトリクスは作成しない**（数万ユーザー分のカーディナリティはコスト・運用面で非現実的）。
- **グループ単位（数百系列）で集約**し、Cloud Monitoringのカスタムメトリクスとして出力する。
- ユーザー単位の詳細特定は、Cloud Loggingの構造化ログをGrafana Cloud（Loki）で検索することで対応する。

## 7. アラート設計方針（Grafana Cloud）

- Alert ruleはグループ単位のメトリクス（未登録ユーザー数）を対象とし、`> 0` 等の条件で発火する。
- 通知内容には「どのグループで何人未登録か」を含める（例：グループAで3人データ登録がされていません）。
- 運用者はアラート受信後、Grafana CloudのExplore（Loki）で該当グループ・時間帯のログを検索し、
  未登録ユーザーIDを特定する。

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

- GCE（GCE単体、GKE非使用）上でOtel Collectorを稼働。
- `googlecloudmonitoring` receiverでCloud Monitoringのメトリクスを取得。
- `googlecloudlogging` receiverでCloud Loggingのログを取得（メトリクス・ログとも同一Collector経由）。
- `otlphttp` exporterでGrafana CloudのOTLPエンドポイントへ送信（Basic認証：Instance ID + APIキー）。
- Pull型receiverのため、Collector再起動時の重複・欠損防止（チェックポイント管理）に留意する。

## 10. GCP環境構成（検証環境）

Terraformで以下を構築（詳細は `terraform/README.md` 参照）。

- VPC / サブネット / Cloud NAT / ファイアウォール
- Cloud SQL for PostgreSQL（プライベートIPのみ）
- Secret Manager（DBパスワード、Grafana Cloud APIキー）
- Artifact Registry（Cloud Run Jobのイメージ格納）
- Cloud Run Job / Cloud Scheduler
- GCEインスタンス（Otel Collector）
- 各種サービスアカウント・IAM

## 11. 未実装・今後の検討事項

- [ ] チェック処理本体の実装（DBクエリ実行、集計、Cloud Monitoring/Loggingへの出力コード）
- [ ] `users` / `input_records` テーブルのマイグレーションスクリプト
- [ ] Otel Collectorの設定ファイル（otel-collector-config.yaml）
- [ ] Grafana Cloud Alert rule / Dashboardの具体的な設定
- [ ] チェック間隔・閾値の設定変更方式の実装（環境変数 or 設定ファイル）
- [ ] 本番環境向けTerraform（可用性・削除保護等の見直し）
