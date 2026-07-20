"""Cloud Monitoring / Cloud Loggingへの出力層。docs/design.md 5.4・6章を参照。

ログはCloud Run Jobの標準出力に構造化JSONを書き出す方式とし、Cloud Loggingへの
取り込みはCloud Run側の自動収集に任せる（Logging APIを直接呼ばない）。

メトリクスは2種類をグループ単位（group_idラベル）で出力する。
  - missing_data_user_count: データ欠損ユーザ数（登録が閾値以上ないユーザ数）
  - active_user_count:       アクティブユーザ数（users.status='active'のユーザ数）
"""
import json
import logging
import sys
import time
from datetime import datetime, tzinfo

from google.cloud import monitoring_v3

from check_job.checker import MissingDataUser
from check_job.config import Config

_MISSING_METRIC_TYPE = "custom.googleapis.com/data_update_monitor/missing_data_user_count"
_ACTIVE_METRIC_TYPE = "custom.googleapis.com/data_update_monitor/active_user_count"

_logger = logging.getLogger("check_job")
_handler = logging.StreamHandler(sys.stdout)
_handler.setFormatter(logging.Formatter("%(message)s"))
_logger.addHandler(_handler)
_logger.setLevel(logging.INFO)
_logger.propagate = False


def log_missing_data_users(
    missing: list[MissingDataUser], checked_at: datetime, tz: tzinfo
) -> None:
    for u in missing:
        last_registered_at = u.last_registered_at.astimezone(tz) if u.last_registered_at else None
        entry = {
            "severity": "WARNING",
            "message": "user data not registered within threshold",
            "checked_at": checked_at.isoformat(),
            "group_id": u.group_id,
            "user_id": u.user_id,
            "last_registered_at": last_registered_at.isoformat() if last_registered_at else None,
            "status": u.status,
        }
        if u.elapsed_minutes is not None:
            entry["elapsed_minutes"] = u.elapsed_minutes
        _logger.info(json.dumps(entry, ensure_ascii=False))


def _build_series(
    config: Config,
    metric_type: str,
    counts_by_group: dict[str, int],
    interval: monitoring_v3.TimeInterval,
) -> list[monitoring_v3.TimeSeries]:
    series_list = []
    for group_id, count in counts_by_group.items():
        series = monitoring_v3.TimeSeries()
        series.metric.type = metric_type
        series.metric.labels["group_id"] = group_id
        series.resource.type = "global"
        series.resource.labels["project_id"] = config.gcp_project_id
        series.points = [monitoring_v3.Point({"interval": interval, "value": {"int64_value": count}})]
        series_list.append(series)
    return series_list


def write_group_metrics(
    config: Config,
    missing_by_group: dict[str, int],
    active_by_group: dict[str, int],
) -> None:
    if not missing_by_group and not active_by_group:
        return

    client = monitoring_v3.MetricServiceClient()
    project_name = f"projects/{config.gcp_project_id}"

    now = time.time()
    seconds = int(now)
    nanos = int((now - seconds) * 10**9)
    interval = monitoring_v3.TimeInterval({"end_time": {"seconds": seconds, "nanos": nanos}})

    series_list = _build_series(config, _MISSING_METRIC_TYPE, missing_by_group, interval)
    series_list += _build_series(config, _ACTIVE_METRIC_TYPE, active_by_group, interval)

    client.create_time_series(name=project_name, time_series=series_list)
