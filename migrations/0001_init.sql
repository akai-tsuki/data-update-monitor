-- ユーザー一覧テーブル（マスタ）と処理結果登録テーブルを作成する。
-- 詳細は docs/design.md の「5. データベース設計」を参照。

BEGIN;

CREATE TABLE users (
    user_id      TEXT PRIMARY KEY,
    group_id     TEXT NOT NULL,
    status       TEXT NOT NULL DEFAULT 'active'  -- 'active' or 'disabled'
);

CREATE INDEX idx_users_group  ON users (group_id);
CREATE INDEX idx_users_status ON users (status);

CREATE TABLE input_records (
    id           BIGSERIAL PRIMARY KEY,
    user_id      TEXT NOT NULL,
    created_at   TIMESTAMPTZ NOT NULL
);

CREATE INDEX idx_input_records_user_created
    ON input_records (user_id, created_at DESC);

COMMIT;
