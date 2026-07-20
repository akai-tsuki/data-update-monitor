"""デモ用の常設データを維持するCloud Run Job。

Cloud Schedulerから定期実行される想定（terraform/demo_data_generator.tf）。毎回の実行で:
  - DEMO_GROUP_COUNT分のデモグループが存在しなければ、グループごとに1〜DEMO_MAX_USERS_PER_GROUP人の
    ランダムな人数のユーザーを、ランダムな役割（active/stale/never）で作成する（冪等。
    既に作成済みのグループは人数・構成を変更しない）
  - 「stale」役割のユーザーのうち、まだ入力が1件もない者へ、閾値（15分）を超えた古い入力を1件だけ
    投入する（`input_records`が作り直された直後などでも自己修復するよう、グループの新規作成有無に
    関わらず毎回チェックする）
  - 全グループの「active」役割のユーザーへ新しい入力を1件追加する

役割はユーザーIDに埋め込む（demo-user-g{グループ番号}-{役割}-{連番}）ことで、次回実行時にも
「どのユーザーがactiveか」をDBから引き直せるようにしている。
「never」役割のユーザーには一切入力しないため、何もしなくても常にその状態を維持する。

input_records は「ユーザ処理時間（processed_at）」と「データ登録時間（registered_at）」を
別々に持つ（docs/dashboard-improvement-plan.md）。デモでは処理時刻の方が登録時刻より少し早い
（数秒〜数分のずれがある）データを生成し、2つの時刻が別物であることを可視化しやすくしている。

DEMO_MODE=cleanup で実行すると、投入したデモデータを全て削除する
（GCPコンソールのCloud Run Job実行画面で環境変数を上書きして手動実行する）。
"""
import random
from datetime import datetime, timedelta, timezone

import psycopg2

from demo_data_generator.config import Config

ROLES = ("active", "stale", "never")

# ユーザ処理時間 → データ登録時間のずれの範囲（デモ用）
_MIN_PROCESSING_LAG_SECONDS = 5
_MAX_PROCESSING_LAG_SECONDS = 180

# 「stale」役割ユーザーの初期データ登録時刻（閾値15分を超える複数パターンを再現する）
_STALE_ELAPSED_MINUTES_CHOICES = (16, 20, 30)


def get_connection(config: Config):
    return psycopg2.connect(
        host=config.db_host,
        port=config.db_port,
        dbname=config.db_name,
        user=config.db_user,
        password=config.db_password,
    )


def _random_processed_registered_at(registered_at: datetime) -> tuple[datetime, datetime]:
    lag = timedelta(
        seconds=random.randint(_MIN_PROCESSING_LAG_SECONDS, _MAX_PROCESSING_LAG_SECONDS)
    )
    return registered_at - lag, registered_at


def ensure_demo_users(conn, group_count: int, max_users_per_group: int) -> None:
    with conn.cursor() as cur:
        for i in range(1, group_count + 1):
            group_id = f"demo-group-{i}"

            cur.execute("SELECT 1 FROM users WHERE group_id = %s LIMIT 1", (group_id,))
            if cur.fetchone():
                continue  # このグループは初期化済み（人数・構成を再抽選しない）

            user_count = random.randint(1, max_users_per_group)
            for n in range(1, user_count + 1):
                role = random.choice(ROLES)
                user_id = f"demo-user-g{i}-{role}-{n}"

                cur.execute(
                    """
                    INSERT INTO users (user_id, group_id, status)
                    VALUES (%s, %s, 'active')
                    ON CONFLICT (user_id) DO NOTHING
                    """,
                    (user_id, group_id),
                )
    conn.commit()


def ensure_stale_input_records(conn) -> None:
    """staleユーザーのうち入力が1件もない者へ、16/20/30分前の入力を1件だけ投入する。

    「グループの新規作成時にしか投入しない」実装だと、input_recordsだけが作り直された
    （マイグレーション等）場合に取りこぼすため、毎回・ユーザー単位で存在確認して自己修復する。
    """
    with conn.cursor() as cur:
        cur.execute(
            """
            SELECT u.user_id
            FROM users u
            WHERE u.user_id LIKE 'demo-user-g%-stale-%'
              AND NOT EXISTS (
                  SELECT 1 FROM input_records ir WHERE ir.user_id = u.user_id
              )
            """
        )
        stale_user_ids = [row[0] for row in cur.fetchall()]

        for user_id in stale_user_ids:
            elapsed_minutes = random.choice(_STALE_ELAPSED_MINUTES_CHOICES)
            processed_at, registered_at = _random_processed_registered_at(
                datetime.now(timezone.utc) - timedelta(minutes=elapsed_minutes)
            )
            cur.execute(
                """
                INSERT INTO input_records (user_id, processed_at, registered_at)
                VALUES (%s, %s, %s)
                """,
                (user_id, processed_at, registered_at),
            )
    conn.commit()


def refresh_active_users(conn) -> None:
    with conn.cursor() as cur:
        cur.execute("SELECT user_id FROM users WHERE user_id LIKE 'demo-user-g%-active-%'")
        active_user_ids = [row[0] for row in cur.fetchall()]

        for user_id in active_user_ids:
            processed_at, registered_at = _random_processed_registered_at(
                datetime.now(timezone.utc)
            )
            cur.execute(
                """
                INSERT INTO input_records (user_id, processed_at, registered_at)
                VALUES (%s, %s, %s)
                """,
                (user_id, processed_at, registered_at),
            )
    conn.commit()


def cleanup(conn) -> None:
    with conn.cursor() as cur:
        cur.execute("DELETE FROM input_records WHERE user_id LIKE 'demo-user-%'")
        cur.execute("DELETE FROM users WHERE user_id LIKE 'demo-user-%'")
    conn.commit()


def run() -> None:
    config = Config.from_env()

    conn = get_connection(config)
    try:
        if config.mode == "cleanup":
            cleanup(conn)
            print("デモデータを削除しました")
            return

        ensure_demo_users(conn, config.group_count, config.max_users_per_group)
        ensure_stale_input_records(conn)
        refresh_active_users(conn)
        print(
            f"{config.group_count}グループ（グループあたり最大{config.max_users_per_group}人）分の"
            "デモデータを確認・更新しました"
        )
    finally:
        conn.close()


if __name__ == "__main__":
    run()
