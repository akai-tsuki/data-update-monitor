# 対応整理: input_recordsのタイムスタンプ分離とダッシュボード拡充

要望（2026-07-20）の整理。実装前のタスク分解と、先に決めるべき事項をまとめる。

> **ステータス**: 実装・適用・実機確認まで完了（2026-07-20）。DBスキーマ変更、check_job、
> demo_data_generator、Otel Collector設定、Grafana Dashboard（5パネル）・Alert ruleすべて反映済み。
> Table パネルは `reduce` transformationの `mode` を `seriesToRows`（`reduceFields`ではなく）に
> する必要がある点、Stat/Tableパネルで`instant`クエリがこの環境では機能せずRangeクエリ+
> reduce系transformationに切り替えた点が、実装時に判明した既知の注意点。

## 要望の内容

1. `input_records` に「ユーザが処理を実施した時間（ユーザ処理時間）」と「データが登録された時間
   （データ登録時間）」を別フィールドで持つ
2. ダッシュボードを以下の構成にする
   1. 全グループの「データ欠損ユーザ数」（最新値）※用語を「未登録」から「データ欠損」に変更
   2. 全グループのアクティブユーザ数（`users.status = 'active'`の数、最新値）
   3. グループ毎のデータ欠損ユーザ数（最新値）を、多い順のテーブルで表示
   4. データ欠損ユーザ数の時系列グラフ
   5. データ欠損ユーザのユーザIDを確認できるログ表示

## 必要な作業の分解

### 1. DBスキーマ変更（migrations/）

- [ ] 新規マイグレーション `0002_split_timestamps.sql` を作成する
  - `input_records` に2つの時刻を持たせる
    - `processed_at TIMESTAMPTZ NOT NULL` — ユーザ処理時間（ユーザが処理を実施した時刻）
    - `registered_at TIMESTAMPTZ NOT NULL` — データ登録時間（レコードがDBに登録された時刻）
  - 既存の `created_at` の扱いを決めて移行する（下記「要決定事項」参照）
  - インデックス `idx_input_records_user_created (user_id, created_at DESC)` を
    チェックで使う時刻カラムに合わせて張り直す

### 2. チェック処理の修正（check_job/）

- [ ] `repository.py` のクエリを「データ登録時間」基準に変更する
  （要件1・3・4の「データ登録が15分ないユーザ」= `registered_at` 基準で判定）
- [ ] 用語変更に伴うメトリクス名の変更（下記「要決定事項」参照）
  - 現行: `custom.googleapis.com/data_update_monitor/unregistered_user_count`
  - 案:   `custom.googleapis.com/data_update_monitor/missing_data_user_count`
- [ ] **新規メトリクスの追加**: アクティブユーザ数（要件2のため。現状は存在しない）
  - 案: `custom.googleapis.com/data_update_monitor/active_user_count`（group_idラベル付き）
  - ダッシュボードでは `sum()` で全グループ合計を出す
- [ ] ログ出力（`reporter.py`）のフィールド名を新スキーマに合わせる
  （`last_input_at` → 登録時間基準であることが分かる名前にするか検討）
- [ ] `checker.py` のユニットテストを新フィールド・新ロジックに合わせて更新
- [ ] イメージの再ビルド・push・デプロイ

### 3. デモデータ生成の修正（demo_data_generator/）

- [ ] `INSERT INTO input_records` を新スキーマ（`processed_at` / `registered_at`）に対応させる
  - デモとしては「処理時間と登録時間が少しずれる」データ（例: 登録が処理の数秒〜数分後）を
    入れると、2つの時刻を分けた意味が可視化しやすい
- [ ] イメージの再ビルド・push・デプロイ

### 4. Otel Collector設定の修正（otel-collector/）

- [ ] メトリクス名を変更する場合、`googlecloudmonitoring` receiver の `metrics_list` に
  新メトリクス名（データ欠損ユーザ数・アクティブユーザ数の2つ）を反映する
- [ ] terraform apply + GCEインスタンスのリセットで反映

### 5. Grafanaダッシュボード・アラートの再構成（terraform/grafana_alerting.tf）

現在の1パネル構成から、以下の5パネル構成に作り直す。

| # | パネル | 種類 | データソース | 内容 |
|---|---|---|---|---|
| 1 | 全グループのデータ欠損ユーザ数 | Stat | Mimir | `sum(<データ欠損メトリクス>)` の最新値 |
| 2 | 全グループのアクティブユーザ数 | Stat | Mimir | `sum(<アクティブユーザ数メトリクス>)` の最新値 |
| 3 | グループ別データ欠損ユーザ数 | Table | Mimir | 最新値、データ欠損ユーザ数の降順ソート |
| 4 | データ欠損ユーザ数の推移 | Timeseries | Mimir | group_id別の時系列（現行パネルの改称・流用） |
| 5 | データ欠損ユーザのログ | Logs | **Loki** | check_jobの構造化ログ（user_id含む）を表示 |

- [ ] パネル5のために、Lokiデータソースを参照するTerraform変数
  （例: `grafana_loki_datasource_name`）と `data "grafana_data_source"` を追加する
- [ ] Alert ruleの名称・アノテーション文言を「未登録」→「データ欠損」に変更する
- [ ] メトリクス名を変更する場合、Alert ruleのクエリも追従する

### 6. ドキュメント更新

- [ ] `docs/design.md` — テーブル定義（5.1節）、チェッククエリ（5.2節）、判定ロジック（5.4節）、
  メトリクス設計（6章）、ログフォーマットを新スキーマ・新用語に更新
- [ ] `docs/architecture.md` — 用語の更新（必要箇所のみ）
- [ ] 各READMEの用語・メトリクス名の更新

### 7. 適用手順（実装完了後）

1. `0002` マイグレーションを適用（IAPトンネル経由）
2. check_job・demo_data_generatorのイメージを再ビルド・push
3. `terraform apply`（Cloud Run Job env・Grafanaダッシュボード/アラート・Collector設定の反映）
4. GCEインスタンスをリセット（Collector設定の再読込）
5. デモデータで動作確認（メトリクス2種・ログ・ダッシュボード5パネル・アラート）

## 要決定事項（実装前に確認したい）

1. **既存 `created_at` カラムの移行方法**
   - 案A: `created_at` を `registered_at` にリネームし、`processed_at` を追加
     （既存データは `processed_at = registered_at` で埋める）。テーブルがきれいになるが、
     既存コード全箇所の同時修正が必要
   - 案B: `created_at` を残したまま2カラム追加。移行は楽だが冗長なカラムが残る
   - 検証環境でデータ保全の必要がなければ、案Aを推奨

2. **メトリクス名の変更有無**
   - ダッシュボード表記だけ「データ欠損」に変えてメトリクス名は現状維持か、
     メトリクス名自体も `missing_data_user_count` に変えるか
   - 変える場合、Cloud Monitoring上は新旧が別メトリクスになるため、過去データの連続性は切れる
     （検証環境なので影響は軽微）。名実一致の観点では変更を推奨

3. **「ユーザ処理時間」のデータ源**
   - 実システムではユーザ入力に処理時刻が含まれる想定か。デモ/検証では
     demo_data_generatorが適当なズレを付けて生成する、でよいか

4. **要件1・2のStatパネルの分母**
   - 「全グループ」は文字通り全グループ合計（sum）でよいか、グループ数などの表示も要るか
