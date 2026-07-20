# ユーザー処理結果 データ欠損検知・アラートシステム

ユーザーが定期的に入力する処理結果の登録状況を監視し、一定期間データ登録がないユーザー
（データ欠損ユーザー）がいる場合にGrafana Cloudへアラート通知するシステムの設計・構築リポジトリです。

> **Note**: ドキュメント中に記載のグループ数・ユーザー数等の規模感は、設計検討のための
> サンプル値です。実際の事業・システムの規模を示すものではありません。

## ディレクトリ構成

```
.
├── docs/
│   ├── design.md         # 仕様設計ドキュメント（データフロー、DB設計、メトリクス/アラート方針など）
│   ├── architecture.md   # GCPインフラ構成図（Terraformが構築するリソースのアーキテクチャ図）
│   └── dashboard-improvement-plan.md  # ダッシュボード拡充・時刻分離の作業整理
├── migrations/          # DBマイグレーション（生SQLファイル + 適用スクリプト）
│   └── README.md        # マイグレーションの使い方
├── check_job/           # チェック処理本体（Cloud Run Job、Python）
│   └── README.md        # 構成・ローカル実行・イメージビルドの手順
├── otel-collector/       # Otel Collector設定（GCE上で稼働）
│   └── README.md        # 設定の構成・動作確認方法・既知の未解決事項
├── demo_data_generator/  # デモ用データ生成（Cloud Run Job、動作確認・デモ専用）
│   └── README.md        # 仕組み・GCPコンソールからの開始/停止方法
└── terraform/          # GCP検証環境構築用Terraform一式
    └── README.md       # Terraformの使い方・前提条件
```

## ドキュメント

- 仕様設計の詳細は [`docs/design.md`](./docs/design.md) を参照してください。
- GCPインフラの構成図は [`docs/architecture.md`](./docs/architecture.md) を参照してください。
- DBマイグレーションの使い方は [`migrations/README.md`](./migrations/README.md) を参照してください。
- チェック処理本体（Cloud Run Job）の実装は [`check_job/README.md`](./check_job/README.md) を参照してください。
- Otel Collectorの設定は [`otel-collector/README.md`](./otel-collector/README.md) を参照してください。
- デモ用データ生成の仕組みは [`demo_data_generator/README.md`](./demo_data_generator/README.md) を参照してください。
- GCP環境（検証環境）の構築手順は [`terraform/README.md`](./terraform/README.md) を参照してください。

## 認証情報の取り扱いについて

**以下のファイル・値はリポジトリにコミットしないでください。**

- `terraform/terraform.tfvars`（`terraform.tfvars.example` はコミット可、実値を入れたものは不可）
- `*.tfstate` / `*.tfstate.*`（Cloud SQLのパスワード等、機密情報を含む可能性がある）
- Grafana Cloud APIキー、DBパスワードなどの実値

これらは `.gitignore` で除外設定済みですが、`git add -f` 等で強制追加しないよう注意してください。
Terraformのstateはローカルではなく、Cloud Storage等のリモートバックエンドで管理することを推奨します
（検証段階を過ぎたら移行を検討してください）。

## 現状のステータス

- [x] 仕様設計の合意（データフロー、DB設計、メトリクス/アラート方針）
- [x] GCP検証環境のTerraformコード一式
- [x] チェック処理本体（Cloud Run Job）の実装・デプロイ・動作確認済み
- [x] DBマイグレーションスクリプト（適用済み）
- [x] Otel Collector設定ファイル（実機で動作確認済み。Log Router→Pub/Sub経由の構成、詳細は[otel-collector/README.md](./otel-collector/README.md)参照）
- [x] Grafana Cloud Alert / Dashboard設定（`terraform/grafana_alerting.tf`で実装・適用済み、実機確認済み）
- [x] `input_records`のユーザ処理時間／データ登録時間の分離、ダッシュボード5パネル構成への拡充
      （`docs/dashboard-improvement-plan.md`。実装・適用・実機確認済み）

詳細な未実装項目は [`docs/design.md`](./docs/design.md) の「11. 未実装・今後の検討事項」を参照してください。
