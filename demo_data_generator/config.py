"""環境変数からの設定読み込み。terraform/demo_data_generator.tf の env と対応する。"""
import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Config:
    db_host: str
    db_port: int
    db_name: str
    db_user: str
    db_password: str
    group_count: int
    max_users_per_group: int
    mode: str  # "run"（デモデータの確認・更新） or "cleanup"（全削除）

    @classmethod
    def from_env(cls) -> "Config":
        return cls(
            db_host=os.environ["DB_HOST"],
            db_port=int(os.environ.get("DB_PORT", "5432")),
            db_name=os.environ["DB_NAME"],
            db_user=os.environ["DB_USER"],
            db_password=os.environ["DB_PASSWORD"],
            group_count=int(os.environ.get("DEMO_GROUP_COUNT", "3")),
            max_users_per_group=int(os.environ.get("DEMO_MAX_USERS_PER_GROUP", "5")),
            mode=os.environ.get("DEMO_MODE", "run"),
        )
