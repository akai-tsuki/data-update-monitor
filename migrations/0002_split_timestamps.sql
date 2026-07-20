-- input_records の時刻を「ユーザ処理時間（processed_at）」と「データ登録時間（registered_at）」に
-- 分離する。詳細は docs/design.md 5.1節、docs/metrics-and-logs-spec.md を参照。
--
-- 既存データは保全不要（検証環境・デモデータのみ）と確認済みのため、テーブルを作り直す。
-- データ欠損判定は registered_at 基準で行うため、インデックスも registered_at に張る。

BEGIN;

DROP TABLE input_records;

CREATE TABLE input_records (
    id             BIGSERIAL PRIMARY KEY,
    user_id        TEXT NOT NULL,
    processed_at   TIMESTAMPTZ NOT NULL,  -- ユーザが処理を実施した時刻
    registered_at  TIMESTAMPTZ NOT NULL   -- データがDBに登録された時刻
);

CREATE INDEX idx_input_records_user_registered
    ON input_records (user_id, registered_at DESC);

COMMIT;
