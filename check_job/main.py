"""Cloud Run Jobのエントリポイント。

DBからデータ欠損ユーザ（データ登録が閾値以上ないユーザ）を判定し、グループ単位の
メトリクス（データ欠損ユーザ数・アクティブユーザ数）をCloud Monitoringへ、
データ欠損ユーザの詳細をCloud Loggingへ出力する。docs/design.md 3〜6章を参照。

判定ロジック自体（経過時間の計算）はタイムゾーンに依存せず正しく動作する
（タイムゾーン付きdatetime同士の差分は、表現に使ったタイムゾーンに関わらず同じ絶対時間になるため）。
タイムゾーンは出力（ログのタイムスタンプ表示）にのみ影響する。
"""
from datetime import datetime
from zoneinfo import ZoneInfo

from check_job.checker import count_active_by_group, count_missing_by_group, find_missing_data
from check_job.config import Config
from check_job.repository import fetch_active_users_last_registration
from check_job.reporter import log_missing_data_users, write_group_metrics


def run() -> None:
    config = Config.from_env()
    tz = ZoneInfo(config.timezone)
    checked_at = datetime.now(tz)

    users = fetch_active_users_last_registration(config)
    missing = find_missing_data(users, config.alert_threshold_minutes, now=checked_at)
    missing_counts = count_missing_by_group(users, missing)
    active_counts = count_active_by_group(users)

    log_missing_data_users(missing, checked_at, tz)
    write_group_metrics(config, missing_counts, active_counts)

    print(
        f"checked {len(users)} users, {len(missing)} missing data "
        f"across {len(missing_counts)} groups"
    )


if __name__ == "__main__":
    run()
