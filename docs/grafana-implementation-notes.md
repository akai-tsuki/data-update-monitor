# Grafana Dashboard実装メモ — 落とし穴と対処

2026-07-20、`input_records`のタイムスタンプ分離とダッシュボード5パネル化（データ欠損ユーザー数・
アクティブユーザー数の可視化）を行った際の実装メモ。

正式な仕様は以下を参照（このドキュメントは仕様書ではなく、実装時に判明した
Grafana固有の落とし穴の記録）。

- テーブル設計・判定ロジック・メトリクス方針・ダッシュボード構成: [`design.md`](./design.md) 5〜7章
- メトリクス・ログの正確な出力仕様: [`metrics-and-logs-spec.md`](./metrics-and-logs-spec.md)
- 実際のパネル構成: [`../terraform/grafana_alerting.tf`](../terraform/grafana_alerting.tf)

## 実装時に判明した落とし穴

### 1. Stat / TableパネルでInstantクエリが機能しなかった

`grafana_rule_group`（Alert rule）のクエリでは`instant: true`が問題なく機能する一方、
`grafana_dashboard`のStat/Tableパネルでは、ターゲットに`instant = true, range = false`を
指定しても、パネル編集画面で「Type: Instant」と正しく表示されているにもかかわらず
「No data」になる現象が起きた（このGrafana Cloud環境固有の可能性がある。原因未特定）。

**対処**：Instantクエリを使わず、Timeseriesパネルと同じ通常のRangeクエリにし、
Stat側はパネルの「Calculation: Last」で最新値を表示、Table側は下記の`reduce`
transformationで最新値に変換する方式に変更した。

### 2. `reduce` transformationの`mode`は`seriesToRows`を使う

複数系列（グループごとのメトリクス）を「1系列＝1行」のテーブルにするには、
`reduce` transformationの`mode`を`seriesToRows`にする必要がある。

`reduceFields`（デフォルトで選びがちな方）にすると、各系列が横に並んだ**1行**の
ワイドテーブルになり、パネル上は先頭の系列しか見えず、あたかも「1件しかない」ように
見えてしまう（実際は横スクロールで他の系列も見える状態）。`merge` transformationを
前段に挟んでも解決しない。`seriesToRows`であれば`merge`は不要で、各系列が
そのまま1行に変換される。

### 3. Terraformでリソース名（アドレス）を変えても`name`引数を変えないと衝突する

`grafana_contact_point`等のTerraformリソースアドレスをリネームした際、Grafana側の
`name`引数を変え忘れると、Grafana側では「同じ名前の同一オブジェクト」として扱われる。
その状態で新リソースを作成→旧リソースを削除、という順でapplyすると、旧リソースの削除が
「新しいAlert ruleがまさにそれを使っている」ために409 Conflictで失敗する。

**対処**：新旧で`name`を変えて衝突を避けるのが理想だが、既に同名で運用中の場合は
`terraform state rm <旧リソースアドレス>`で旧リソースをTerraform管理から外す
（実体は削除されず、新リソースが同じ実体を指し続ける）。

### 4. `terraform fmt`は引数なしだと`terraform.tfvars`も対象にする

`terraform fmt -check -diff`を対象ファイルを指定せず実行すると、カレントディレクトリの
`.tf`/`.tfvars`すべてが対象になり、`terraform.tfvars`（実値入り、Git管理外）の中身が
diffとして**標準出力にそのまま表示される**。認証情報が入っている場合は漏えいにつながるため、
`terraform fmt`は必ず対象ファイルを明示して実行すること
（例: `terraform fmt -check -diff main.tf variables.tf`）。
