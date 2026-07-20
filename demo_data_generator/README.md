# demo_data_generator — デモ用データ生成

検証環境で常に「健全なユーザー」と「データ欠損ユーザー」が混在した状態を再現し続けるための、
デモ・動作確認専用のCloud Run Job。本番のチェック処理（[`../check_job/`](../check_job/)）とは
無関係。

## 仕組み

`DEMO_GROUP_COUNT`（Terraform変数 `demo_group_count`）で指定した数だけ`demo-group-1`〜`N`を
維持する。各グループの人数は、`DEMO_MAX_USERS_PER_GROUP`（Terraform変数
`demo_max_users_per_group`）を上限に、グループごとに1〜その値の範囲でランダムに決まる。
人数・役割構成はグループの初回作成時に一度だけ決まり、以降は変わらない。

各ユーザーには`active`・`stale`・`never`のいずれかの役割がランダムに割り当てられる
（ユーザーIDに`demo-user-g{グループ番号}-{役割}-{連番}`として埋め込まれる）。

| 役割 | 状態 | 理由 |
|---|---|---|
| `active` | 常に健全 | このJobが実行のたびに新しい入力を追加し続ける |
| `stale` | 常にstale | 入力は1件あるが、閾値（15分）を超えて更新されない |
| `never` | 常にnever_registered | 一度も入力しない |

`stale`役割のユーザーには、初回に16分・20分・30分前のいずれか（ランダム）のデータ登録時刻で
入力を1件だけ投入する。閾値15分を確実に超えた、かつ経過時間の異なる複数パターンを再現するため。
以降は二度と入力しないため、経過時間は実行のたびに伸び続ける。この投入はユーザー単位で
「入力が1件もなければ補う」形で毎回チェックしており、`input_records`だけが作り直された場合
（マイグレーション適用時など）でも自動的に復元される。

グループによっては`active`役割のユーザーが1人もいない（＝そのグループは常にアラート対象）
ということも起こり得る。これもランダム構成の一部として許容している。

Cloud SchedulerがこのJobを`demo_data_interval_minutes`分間隔（デフォルト1分）で実行し続ける限り、
グループ・人数を問わず「健全」「stale」「never_registered」が混在した状態が維持される。
`check-job`側は通常通り5分毎に自動実行され、この状態を検知してアラート・メトリクスに反映する。

## GCPコンソールからの開始・停止

IAPトンネルやローカルでのスクリプト常駐は不要。すべてGCP側で完結する。

- **開始／停止**: Cloud Scheduler（`demo-data-trigger-validation`）の一覧画面で
  Pause/Resumeを切り替える。停止すると`active`役割のユーザーへの入力も止まるため、
  時間経過とともに全ユーザーがstale化していく（それ自体も一つのデモになる）。
- **データの完全削除**: Cloud Run Jobs（`demo-data-generator-validation`）の画面から
  「Execute job」→ 環境変数`DEMO_MODE`を`cleanup`で上書きして実行する。
  投入済みの`demo-user-*`が全て削除される。
- **構築するかどうか自体の切り替え**: `terraform.tfvars` の `enable_demo_data_generator`
  （`true`/`false`）で、この仕組み自体を構築するかどうかを選べる。

## グループ数・人数上限の変更

`terraform/terraform.tfvars` の `demo_group_count` / `demo_max_users_per_group` を変更して
`terraform apply` する。既存グループの人数・構成は変わらず、新しく増えたグループ番号分だけ
ランダムな人数・構成で追加作成される（グループ数を減らしても、既存の余剰グループのデータは
自動削除されない。不要なら手動で`DELETE FROM users WHERE group_id = 'demo-group-N'`等で
削除するか、一度cleanupしてから再度通常実行する）。

## ローカルでのテスト実行（任意）

```bash
export DB_HOST=127.0.0.1   # IAP経由のトンネル等
export DB_NAME=appdb
export DB_USER=app_user
export DB_PASSWORD=$(gcloud secrets versions access latest --secret=db-password-validation)
export DEMO_GROUP_COUNT=3
export DEMO_MAX_USERS_PER_GROUP=5

python3 -m demo_data_generator.main
```

## コンテナイメージのビルド・push

```bash
docker build -f demo_data_generator/Dockerfile -t demo-data-generator .
docker tag demo-data-generator <artifact_registry_repo_url>/demo-data-generator:latest
docker push <artifact_registry_repo_url>/demo-data-generator:latest
```

`<artifact_registry_repo_url>` は `terraform apply` の出力値（`check_job`と共用のリポジトリ）。
push後、`terraform apply` を再実行するとCloud Run Jobに反映される。
