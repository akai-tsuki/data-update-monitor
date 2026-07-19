# ユーザー処理結果 未登録検知・アラートシステム

ユーザーが定期的に入力する処理結果の登録状況を監視し、一定期間登録がないユーザーが
いる場合にGrafana Cloudへアラート通知するシステムの設計・構築リポジトリです。

> **Note**: ドキュメント中に記載のグループ数・ユーザー数等の規模感は、設計検討のための
> サンプル値です。実際の事業・システムの規模を示すものではありません。

## ディレクトリ構成

```
.
├── docs/
│   └── design.md      # 仕様設計ドキュメント（データフロー、DB設計、メトリクス/アラート方針など）
└── terraform/          # GCP検証環境構築用Terraform一式
    └── README.md       # Terraformの使い方・前提条件
```

## ドキュメント

- 仕様設計の詳細は [`docs/design.md`](./docs/design.md) を参照してください。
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
- [ ] チェック処理本体（Cloud Run Job）の実装
- [ ] DBマイグレーションスクリプト
- [ ] Otel Collector設定ファイル
- [ ] Grafana Cloud Alert / Dashboard設定

詳細な未実装項目は [`docs/design.md`](./docs/design.md) の「11. 未実装・今後の検討事項」を参照してください。
