"""環境変数からの設定読み込み。terraform/cloud_run_job.tf の env と対応する。"""
import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Config:
    db_host: str
    db_port: int
    db_name: str
    db_user: str
    db_password: str
    gcp_project_id: str
    alert_threshold_minutes: int
    timezone: str

    @classmethod
    def from_env(cls) -> "Config":
        return cls(
            db_host=os.environ["DB_HOST"],
            db_port=int(os.environ.get("DB_PORT", "5432")),
            db_name=os.environ["DB_NAME"],
            db_user=os.environ["DB_USER"],
            db_password=os.environ["DB_PASSWORD"],
            gcp_project_id=os.environ["GCP_PROJECT_ID"],
            alert_threshold_minutes=int(os.environ.get("ALERT_THRESHOLD_MINUTES", "15")),
            timezone=os.environ.get("APP_TIMEZONE", "Asia/Tokyo"),
        )
