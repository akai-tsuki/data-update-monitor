# Grafana Cloud側のAlert rule / Dashboard。docs/design.md 6・7章、
# docs/metrics-and-logs-spec.md、docs/grafana-implementation-notes.md を参照。
#
# メトリクスは check_job/reporter.py が group_id ラベル付きで書き込む2種
# （GCPメトリクス名 → Prometheus命名変換。実際にMetrics Explorerで確認した名称を使用）。
#   - custom.googleapis.com/data_update_monitor/missing_data_user_count
#       → custom_googleapis_com_data_update_monitor_missing_data_user_count
#   - custom.googleapis.com/data_update_monitor/active_user_count
#       → custom_googleapis_com_data_update_monitor_active_user_count
#
# ログはLoki側でデータ欠損ユーザーのuser_idを確認するためのパネルとして表示する。

locals {
  missing_data_metric = "custom_googleapis_com_data_update_monitor_missing_data_user_count"
  active_user_metric  = "custom_googleapis_com_data_update_monitor_active_user_count"
}

data "grafana_data_source" "mimir" {
  name = var.grafana_mimir_datasource_name
}

data "grafana_data_source" "loki" {
  name = var.grafana_loki_datasource_name
}

resource "grafana_folder" "data_update_monitor" {
  title = "データ更新監視"
}

resource "grafana_contact_point" "missing_data_email" {
  name = "data-update-monitor-email"

  email {
    addresses = [var.alert_notification_email]
    subject   = "[データ欠損検知] {{ len .Alerts.Firing }}グループでデータ欠損"
  }
}

# グループ単位（Prometheusクエリのgroup_idラベルごと）にアラートインスタンスを持つ
# マルチディメンショナルアラート。classic_conditionsはラベルを破棄してしまうため、
# reduce → threshold のパイプラインで group_id ラベルを保持したまま評価する。
resource "grafana_rule_group" "missing_data_users" {
  name             = "データ欠損ユーザー検知"
  folder_uid       = grafana_folder.data_update_monitor.uid
  interval_seconds = 300

  rule {
    name      = "グループ内データ欠損ユーザー数"
    condition = "C"

    # A: グループ単位のデータ欠損ユーザー数を直近10分間で取得
    data {
      ref_id         = "A"
      datasource_uid = data.grafana_data_source.mimir.uid

      relative_time_range {
        from = 600
        to   = 0
      }

      model = jsonencode({
        datasource = {
          type = "prometheus"
          uid  = data.grafana_data_source.mimir.uid
        }
        expr          = local.missing_data_metric
        intervalMs    = 1000
        maxDataPoints = 43200
        refId         = "A"
      })
    }

    # B: 直近10分の最新値に集約（group_idラベルはグループごとに保持される）
    data {
      ref_id         = "B"
      datasource_uid = "__expr__"

      relative_time_range {
        from = 0
        to   = 0
      }

      model = jsonencode({
        conditions = [{
          evaluator = { params = [], type = "gt" }
          operator  = { type = "and" }
          query     = { params = ["B"] }
          reducer   = { params = [], type = "last" }
          type      = "query"
        }]
        datasource = {
          type = "__expr__"
          uid  = "__expr__"
        }
        expression    = "A"
        intervalMs    = 1000
        maxDataPoints = 43200
        reducer       = "last"
        refId         = "B"
        type          = "reduce"
      })
    }

    # C: データ欠損ユーザー数 > 0 で発火
    data {
      ref_id         = "C"
      datasource_uid = "__expr__"

      relative_time_range {
        from = 0
        to   = 0
      }

      model = jsonencode({
        conditions = [{
          evaluator = { params = [0], type = "gt" }
          operator  = { type = "and" }
          query     = { params = ["C"] }
          reducer   = { params = [], type = "last" }
          type      = "query"
        }]
        datasource = {
          type = "__expr__"
          uid  = "__expr__"
        }
        expression    = "B"
        intervalMs    = 1000
        maxDataPoints = 43200
        refId         = "C"
        type          = "threshold"
      })
    }

    no_data_state  = "OK"
    exec_err_state = "Alerting"

    annotations = {
      summary = "グループ {{ $labels.group_id }} で {{ $values.B.Value }} 人のユーザーがデータ欠損しています"
    }

    labels = {
      severity = "warning"
    }

    notification_settings {
      contact_point = grafana_contact_point.missing_data_email.name
    }

    is_paused = false
  }
}

# ダッシュボード。docs/design.md 7章の5パネル構成。
#   1. 全グループのデータ欠損ユーザー数（Stat、最新値の合計）
#   2. 全グループのアクティブユーザー数（Stat、最新値の合計）
#   3. グループ別データ欠損ユーザー数（Table、多い順）
#   4. データ欠損ユーザー数の推移（Timeseries）
#   5. データ欠損ユーザーのログ（Logs、Loki）
resource "grafana_dashboard" "data_update_monitor" {
  folder = grafana_folder.data_update_monitor.uid

  config_json = jsonencode({
    title         = "データ更新監視"
    uid           = "data-update-monitor-${var.environment}"
    timezone      = var.system_timezone
    schemaVersion = 39
    time = {
      from = "now-6h"
      to   = "now"
    }
    panels = [
      {
        id    = 1
        type  = "stat"
        title = "データ欠損ユーザー数（全グループ合計）"
        gridPos = {
          h = 6
          w = 6
          x = 0
          y = 0
        }
        datasource = {
          type = "prometheus"
          uid  = data.grafana_data_source.mimir.uid
        }
        targets = [
          {
            refId = "A"
            expr  = "sum(${local.missing_data_metric})"
          }
        ]
      },
      {
        id    = 2
        type  = "stat"
        title = "アクティブユーザー数（全グループ合計）"
        gridPos = {
          h = 6
          w = 6
          x = 6
          y = 0
        }
        datasource = {
          type = "prometheus"
          uid  = data.grafana_data_source.mimir.uid
        }
        targets = [
          {
            refId = "A"
            expr  = "sum(${local.active_user_metric})"
          }
        ]
      },
      {
        id    = 3
        type  = "table"
        title = "グループ別 データ欠損ユーザー数（多い順）"
        gridPos = {
          h = 10
          w = 12
          x = 12
          y = 0
        }
        datasource = {
          type = "prometheus"
          uid  = data.grafana_data_source.mimir.uid
        }
        targets = [
          {
            refId        = "A"
            expr         = local.missing_data_metric
            legendFormat = "{{group_id}}"
          }
        ]
        transformations = [
          {
            id = "reduce"
            options = {
              reducers = ["lastNotNull"]
              mode     = "seriesToRows"
            }
          },
          {
            id = "organize"
            options = {
              renameByName = {
                "Field"  = "グループID"
                "Last *" = "データ欠損ユーザ数"
              }
            }
          },
          {
            id = "sortBy"
            options = {
              fields = {}
              sort = [
                { field = "データ欠損ユーザ数", desc = true }
              ]
            }
          }
        ]
      },
      {
        id    = 4
        type  = "timeseries"
        title = "データ欠損ユーザー数の推移（グループ別）"
        gridPos = {
          h = 10
          w = 24
          x = 0
          y = 10
        }
        datasource = {
          type = "prometheus"
          uid  = data.grafana_data_source.mimir.uid
        }
        targets = [
          {
            refId        = "A"
            expr         = local.missing_data_metric
            legendFormat = "{{group_id}}"
          }
        ]
      },
      {
        id    = 5
        type  = "logs"
        title = "データ欠損ユーザーのログ"
        gridPos = {
          h = 10
          w = 24
          x = 0
          y = 20
        }
        datasource = {
          type = "loki"
          uid  = data.grafana_data_source.loki.uid
        }
        targets = [
          {
            refId      = "A"
            datasource = { type = "loki", uid = data.grafana_data_source.loki.uid }
            expr       = "{service_name=~\".+\"} |= \"user data not registered within threshold\""
          }
        ]
      }
    ]
  })
}
