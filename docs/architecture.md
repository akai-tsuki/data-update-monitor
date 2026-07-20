# GCPインフラ構成図

`terraform/` が実際に構築するGCPリソースと、その間を流れるデータ・制御・認証情報のフローを示す。
この図に含まれる構成のみが `terraform apply` でプロビジョニングされる。Cloud Run Jobの中身や
Otel Collectorの設定など、アプリケーションロジック自体は含まない（詳細は [design.md 11章](./design.md#11-未実装今後の検討事項) を参照）。

```mermaid
flowchart TB
    subgraph PROJECT["GCPプロジェクト (project_id)"]
        SCHED["Cloud Scheduler<br/>check-trigger-*<br/>*/5 * * * *"]
        RUN["Cloud Run Job<br/>check-job-*"]
        MON["Cloud Monitoring<br/>カスタムメトリクス"]
        LOG["Cloud Logging<br/>構造化ログ"]
        SINK["Log Router sink<br/>check-job-logs-sink-*"]
        PUBSUB["Pub/Sub<br/>topic + subscription<br/>check-job-logs-*"]
        AR["Artifact Registry<br/>check-job-*"]
        SM_DB["Secret Manager<br/>db-password-*"]
        SM_GF["Secret Manager<br/>grafana-cloud-api-key-*"]

        subgraph VPC["VPC: vpc-* / subnet 10.10.0.0/24 (PSA)"]
            SQL["Cloud SQL for PostgreSQL<br/>pg-*<br/>プライベートIPのみ"]
            GCE["GCE: otel-collector-*<br/>外部IPなし"]
        end
    end

    subgraph EXTERNAL["外部"]
        GRAFANA["Grafana Cloud<br/>Mimir / Loki"]
        OPS["運用者"]
    end

    SCHED -->|"実行トリガー (scheduler-sa)"| RUN
    AR -.->|"イメージ pull"| RUN
    RUN -->|"クエリ実行 (プライベートIP直結)"| SQL
    RUN -->|"メトリクス書込"| MON
    RUN -->|"ログ書込"| LOG
    RUN -.->|"シークレット取得 (cloud-run-job-sa)"| SM_DB
    LOG -->|"sinkでルーティング"| SINK
    SINK -->|"publish"| PUBSUB
    GCE -->|"読取 (monitoring.viewer)"| MON
    GCE -->|"購読 (pubsub.subscriber)"| PUBSUB
    GCE -.->|"シークレット取得 (gce-otel-sa)"| SM_GF
    GCE -->|"otlphttp送信 (Cloud NAT経由)"| GRAFANA
    GRAFANA -->|"Alert発火 (データ欠損数>0)"| OPS
    OPS -.->|"Loki Explore で user_id 特定"| GRAFANA

    style PROJECT fill:#fafbfa,stroke:#c7d0d3,stroke-width:1px
    style VPC fill:#f4f8f7,stroke:#5b7a80,stroke-width:1.5px,stroke-dasharray: 4 3
    style EXTERNAL fill:#fff8ef,stroke:#e0ad73,stroke-width:1px,stroke-dasharray: 2 2

    classDef compute fill:#dceeec,stroke:#1f6f6b,stroke-width:1.5px,color:#122023
    classDef data fill:#e2e9f2,stroke:#3d5a80,stroke-width:1.5px,color:#122023
    classDef security fill:#f1e3ce,stroke:#8a5a2b,stroke-width:1.5px,color:#3a2a15
    classDef support fill:#eaecea,stroke:#5b7a80,stroke-width:1.5px,color:#122023
    classDef external fill:#fbe6c8,stroke:#c9762b,stroke-width:1.5px,color:#3a2a15

    class SCHED,RUN,GCE compute
    class SQL,MON,LOG data
    class SM_DB,SM_GF security
    class AR,SINK,PUBSUB support
    class GRAFANA,OPS external
```

## 凡例

| 種別 | 色 | 対象 |
|---|---|---|
| コンピュート | 緑 | Cloud Scheduler / Cloud Run Job / GCE (Otel Collector) |
| データ／観測ストア | 青 | Cloud SQL、Cloud Monitoring、Cloud Logging |
| シークレット | 茶 | Secret Manager（DBパスワード／Grafana APIキー） |
| サポートリソース | 灰 | Artifact Registry（コンテナイメージ）、Log Router sink、Pub/Sub（ログ転送経路） |
| 外部 | 橙 | Grafana Cloud、運用者 |

- **実線矢印**：データ・制御フロー（クエリ、メトリクス／ログ書込、実行トリガー、ログ転送）
- **点線矢印**：IAM経由のアクセス（シークレット取得・イメージpull）／運用者の事後確認
- **破線の枠（VPC）**：プライベートIP範囲の境界。外部IPを持たない

Otel Collectorのログ取得は、当初「Cloud Loggingを直接ポーリングするreceiver」を想定していたが、
そのようなコンポーネントはopentelemetry-collector-contribに存在しなかったため、Log Router sink →
Pub/Sub経由に変更した（詳細: [docs/design.md 9章](./design.md#9-otel-collector構成)）。

## 現在の実装状況

- Cloud Run Job（チェック処理本体）・DBマイグレーション・Otel Collector（メトリクス/ログ両経路）・
  Grafana Cloud側のAlert rule／Dashboardは実装・適用・実機での動作確認済み
- デモ用データ生成（`demo_data_generator/`、Cloud Run Job + Cloud Scheduler、
  `enable_demo_data_generator`で構築有無を切替可能）は本図には含めていない補助的な仕組み
