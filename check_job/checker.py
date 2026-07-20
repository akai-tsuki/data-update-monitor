"""データ欠損判定・グループ単位集計ロジック。docs/design.md 5.4節を参照。

外部I/O(DB・GCP)を持たない純粋なロジックとして、repository.py / reporter.py から独立させている。
判定は「データ登録時間（registered_at）」基準。
"""
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Optional

from check_job.repository import UserLastRegistration


@dataclass(frozen=True)
class MissingDataUser:
    user_id: str
    group_id: str
    last_registered_at: Optional[datetime]
    status: str  # "never_registered" or "stale"
    elapsed_minutes: Optional[int]


def find_missing_data(
    users: list[UserLastRegistration],
    threshold_minutes: int,
    now: Optional[datetime] = None,
) -> list[MissingDataUser]:
    now = now or datetime.now(timezone.utc)
    threshold = timedelta(minutes=threshold_minutes)

    missing = []
    for u in users:
        if u.last_registered_at is None:
            missing.append(
                MissingDataUser(u.user_id, u.group_id, None, "never_registered", None)
            )
            continue

        elapsed = now - u.last_registered_at
        if elapsed > threshold:
            missing.append(
                MissingDataUser(
                    u.user_id,
                    u.group_id,
                    u.last_registered_at,
                    "stale",
                    int(elapsed.total_seconds() // 60),
                )
            )
    return missing


def count_missing_by_group(
    users: list[UserLastRegistration],
    missing: list[MissingDataUser],
) -> dict[str, int]:
    """全アクティブグループを0件で初期化した上で、データ欠損ユーザ数を積み上げる。

    健全なグループも常に系列を持たせるため（docs/design.md 6章）、
    データ欠損ユーザが1人もいないグループも0件としてキーに含める。
    """
    counts: dict[str, int] = {u.group_id: 0 for u in users}
    for u in missing:
        counts[u.group_id] = counts.get(u.group_id, 0) + 1
    return counts


def count_active_by_group(users: list[UserLastRegistration]) -> dict[str, int]:
    """グループごとのアクティブユーザ数（users.status='active'のユーザ数）。"""
    counts: dict[str, int] = {}
    for u in users:
        counts[u.group_id] = counts.get(u.group_id, 0) + 1
    return counts
