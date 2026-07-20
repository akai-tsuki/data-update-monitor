-- test_data.sql で投入したテストデータの削除。

BEGIN;

DELETE FROM input_records WHERE user_id LIKE 'test-user-%';
DELETE FROM users WHERE user_id LIKE 'test-user-%';

COMMIT;
