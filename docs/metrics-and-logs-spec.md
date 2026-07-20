# Cloud Monitoring / Cloud Logging 出力仕様

チェック処理（データ欠損判定）が Cloud Monitoring・Cloud Logging へ何を・どのように書き込むかの
**インターフェース契約**。別チームがこの部分を別言語・別実装で作り直す場合や、Otel Collector /
Grafana側の設定を変更する場合は、このドキュメントを一次情報として参照すること。

「なぜこの設計にしたか」という背景・比較検討は [`design.md`](./design.md)（特に5〜7章）を参照。
このドキュメントは「正確に何を書き込むか」だけを定義する。

参照実装：[`../check_job/reporter.py`](../check_job/reporter.py)、
[`../check_job/checker.py`](../check_job/checker.py)。

## 1. 前提

- チェック処理は一定間隔（デフォルト5分、`check_interval_minutes`で変更可）で実行される。
- 1回の実行を以下「1チェック」と呼ぶ。1チェックの中で、対象ユーザー全員のデータ欠損判定を行い、
  その結果をメトリクス・ログとしてまとめて出力する。
- データ欠損判定ロジック自体（`registered_at`基準、閾値超過の定義等）は
  [`design.md` 5.4節](./design.md#54-データ欠損判定ロジック)を参照。このドキュメントでは
  「判定済みの結果をどう出力するか」のみを扱う。

## 2. メトリクス仕様（Cloud Monitoring）

### 2.1 共通仕様

| 項目 | 値 |
|---|---|
| メトリクスの種類 | カスタムメトリクス（`custom.googleapis.com/`配下） |
| メトリクスの種類（kind） | GAUGE（その時点の値。cumulativeではない） |
| 値の型 | INT64 |
| resource.type | `global` |
| resource.labels.project_id | 実行先のGCPプロジェクトID |
| メトリクスラベル | `group_id`（string） |
| ディスクリプタの事前作成 | 不要。初回書込時にCloud Monitoringが自動生成する |

### 2.2 メトリクス一覧

| メトリクスタイプ | 意味 | 値の範囲 |
|---|---|---|
| `custom.googleapis.com/data_update_monitor/missing_data_user_count` | そのグループの、データ欠損と判定されたユーザー数 | 0以上の整数 |
| `custom.googleapis.com/data_update_monitor/active_user_count` | そのグループの、`users.status = 'active'`であるユーザー数（母数） | 1以上の整数 |

### 2.3 書込ルール

- **対象グループの決め方**：1チェックで実際に評価対象となった（＝`users`テーブルに
  `status = 'active'`のユーザーが1人以上存在する）グループのみが対象。ユーザーが1人もいない
  グループについては、そもそもメトリクスの系列自体が存在しない（0件のポイントも書かれない）。
- **`missing_data_user_count`は「健全なグループ」も明示的に0として書く**。対象グループのうち、
  データ欠損ユーザーが1人もいなくても、そのグループのポイントは `0` として書き込む
  （欠測ではなく明示的な0にすることで、ダッシュボードのTableパネルや複数系列アラートで
  「対象だが健全」なグループを正しく扱える）。
- **`active_user_count`は性質上、0にはならない**。対象グループとして系列が存在する時点で、
  そのグループには`active`なユーザーが最低1人いる（0人のグループはそもそも系列が存在しない）。
- **両メトリクスとも対象グループが1つもない場合（＝アクティブユーザーが1人もいない場合）、
  Cloud Monitoringへの書込リクエスト自体を行わない**（0件のAPI呼び出しはスキップする）。
- **書込タイムスタンプ**：1チェックの実行時刻（後述の`checked_at`と同一のタイミング）を
  end_timeとして書き込む。start_timeは指定しない（GAUGEのため）。

### 2.4 冪等性・リトライについて

- Cloud Monitoringは、同一メトリクス・同一ラベルの組み合わせに対して、直前の書込から
  短時間（実運用上おおよそ数秒〜十数秒程度）以内に近いタイムスタンプで再度書き込もうとすると
  エラーになることがある。チェック処理自体を短時間に多重実行しない運用が前提。
- 現行実装（Cloud Run Job、`max_retries = 1`）では、書込失敗時の詳細なリトライ・ロールバック制御は
  行っていない。次回チェック（デフォルト5分後）で改めて最新状態が書き込まれることで実質的に
  収束する設計であり、単発の書込失敗を許容する前提。書込が失敗した場合、そのチェックの
  ログ出力（3章）も行われない可能性がある点に留意すること。

## 3. ログ仕様（Cloud Logging）

### 3.1 出力経路

- Cloud Run Jobの**標準出力**に、1行1件のJSONを書き出す。Logging APIを直接呼び出すのではなく、
  Cloud Run側の標準出力自動収集の仕組みに任せる。
- Cloud Logging上では `logName` が `projects/<project>/logs/run.googleapis.com%2Fstdout`、
  `resource.type` が `cloud_run_job`、`resource.labels.job_name` がCloud Run Job名となる。
- 別言語・別実行基盤で作り直す場合、標準出力に書く方式を踏襲するか、Cloud Logging APIを
  直接呼ぶ方式にするかは実装側の裁量だが、後段（Log Router sink、Otel Collector）の
  フィルタ条件が`resource.type` / `resource.labels.job_name`を前提にしている点に注意
  （[`../terraform/pubsub_logging.tf`](../terraform/pubsub_logging.tf)）。

### 3.2 出力タイミング・件数

- 1チェックにつき、**データ欠損と判定されたユーザー1人につき1行**を出力する。
- 健全なユーザーについてはログを出力しない（欠損ユーザーの詳細特定が目的のログのため）。

### 3.3 JSONスキーマ

| フィールド | 型 | 必須 | 説明 |
|---|---|---|---|
| `severity` | string | 必須 | 常に`"WARNING"`固定 |
| `message` | string | 必須 | 常に`"user data not registered within threshold"`固定 |
| `checked_at` | string (ISO 8601、オフセット付き) | 必須 | このチェックを実行した時刻。判定基準時刻（現在時刻）と同一 |
| `group_id` | string | 必須 | 対象ユーザーの所属グループID |
| `user_id` | string | 必須 | 対象ユーザーID |
| `last_registered_at` | string (ISO 8601、オフセット付き) または `null` | 必須 | 最終データ登録時刻。一度も登録がない場合は`null` |
| `status` | string | 必須 | `"never_registered"`（一度も登録なし）または`"stale"`（閾値超過）のいずれか |
| `elapsed_minutes` | integer | 条件付き | `status = "stale"`のときのみ存在するフィールド。`checked_at`時点での未登録経過分数（切り捨て）。`status = "never_registered"`のときはフィールド自体が存在しない（`null`ではなくキーがない） |

**タイムゾーンは`APP_TIMEZONE`環境変数（Terraform変数`system_timezone`）で設定可能。
デフォルトは`Asia/Tokyo`（JST、`+09:00`）。** UTCでの出力に固定したい場合は`APP_TIMEZONE=UTC`を
設定する。判定ロジック自体（経過時間の計算）はタイムゾーンに依存せず正しく動作する
（タイムゾーン付き時刻同士の差分は表現に使ったタイムゾーンに関わらず同じ絶対時間になるため）。

### 3.4 出力例（`APP_TIMEZONE=Asia/Tokyo`、デフォルトの場合）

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

## 4. 用語集

| 用語 | 意味 |
|---|---|
| データ欠損ユーザー | 一定期間（閾値、デフォルト15分）データ登録がないユーザー。かつては「未登録ユーザー」と呼んでいたが、システム未登録（アカウント未作成）と紛らわしいため改称した |
| `never_registered` | 一度もデータ登録がないユーザー（`last_registered_at`が`NULL`） |
| `stale` | 過去にデータ登録はあるが、閾値を超えて更新がないユーザー |
| アクティブユーザー | `users.status = 'active'`であるユーザー。チェック対象そのもの（データ欠損の有無を問わない） |
