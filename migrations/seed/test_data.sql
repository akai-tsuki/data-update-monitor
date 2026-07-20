-- データ欠損検知の動作確認用テストデータ。
-- migrations/ 直下ではなく seed/ 配下にあるため、apply_migrations.py の自動適用対象には含まれない。
-- 検証環境でのみ使用し、確認後は cleanup_test_data.sql で削除すること。

BEGIN;

INSERT INTO users (user_id, group_id, status) VALUES
    ('test-user-001', 'test-group-a', 'active'),   -- 5分前に登録あり  → 健全
    ('test-user-002', 'test-group-a', 'active'),   -- 20分前に登録あり → 閾値超過 (stale)
    ('test-user-003', 'test-group-a', 'active'),   -- 登録なし        → never_registered
    ('test-user-004', 'test-group-b', 'active'),   -- 2分前に登録あり  → 健全（test-group-bは0件のまま出る想定）
    ('test-user-005', 'test-group-b', 'disabled')  -- 無効ユーザー     → チェック対象外
ON CONFLICT (user_id) DO NOTHING;

INSERT INTO input_records (user_id, processed_at, registered_at) VALUES
    ('test-user-001', now() - interval '5 minutes 10 seconds', now() - interval '5 minutes'),
    ('test-user-002', now() - interval '20 minutes 10 seconds', now() - interval '20 minutes'),
    ('test-user-004', now() - interval '2 minutes 10 seconds', now() - interval '2 minutes');

COMMIT;
