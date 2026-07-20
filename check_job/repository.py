"""ユーザごとの最終データ登録時刻を取得するクエリ層。

現行はB案（都度LEFT JOIN LATERALで集計、docs/design.md 5.2節）。将来A案
（サマリテーブル、5.3節）に切り替える場合も、
fetch_active_users_last_registration() が同じ型のリストを返せば checker.py 以降の
ロジックは変更不要になるよう、クエリ部とロジック部を分離している。

データ欠損判定は「データ登録時間（registered_at）」基準で行う（ユーザ処理時間 processed_at は
判定には使わない）。
"""
from dataclasses import dataclass
from datetime import datetime
from typing import Optional

import psycopg2

from check_job.config import Config

_QUERY = """
    SELECT
        u.user_id,
        u.group_id,
        latest.last_registered_at
    FROM users u
    LEFT JOIN LATERAL (
        SELECT registered_at AS last_registered_at
        FROM input_records ir
        WHERE ir.user_id = u.user_id
        ORDER BY ir.registered_at DESC
        LIMIT 1
    ) latest ON true
    WHERE u.status = 'active'
"""


@dataclass(frozen=True)
class UserLastRegistration:
    user_id: str
    group_id: str
    last_registered_at: Optional[datetime]


def fetch_active_users_last_registration(config: Config) -> list[UserLastRegistration]:
    conn = psycopg2.connect(
        host=config.db_host,
        port=config.db_port,
        dbname=config.db_name,
        user=config.db_user,
        password=config.db_password,
    )
    try:
        with conn.cursor() as cur:
            cur.execute(_QUERY)
            rows = cur.fetchall()
        return [
            UserLastRegistration(
                user_id=user_id, group_id=group_id, last_registered_at=last_registered_at
            )
            for user_id, group_id, last_registered_at in rows
        ]
    finally:
        conn.close()
