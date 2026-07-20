from datetime import datetime, timedelta, timezone

from check_job.checker import count_active_by_group, count_missing_by_group, find_missing_data
from check_job.repository import UserLastRegistration

NOW = datetime(2026, 7, 19, 12, 0, 0, tzinfo=timezone.utc)
THRESHOLD_MINUTES = 15


def test_never_registered_user_is_missing():
    users = [UserLastRegistration(user_id="u1", group_id="g1", last_registered_at=None)]

    result = find_missing_data(users, THRESHOLD_MINUTES, now=NOW)

    assert len(result) == 1
    assert result[0].status == "never_registered"
    assert result[0].elapsed_minutes is None


def test_stale_user_beyond_threshold_is_missing():
    users = [
        UserLastRegistration(
            user_id="u1", group_id="g1", last_registered_at=NOW - timedelta(minutes=20)
        )
    ]

    result = find_missing_data(users, THRESHOLD_MINUTES, now=NOW)

    assert len(result) == 1
    assert result[0].status == "stale"
    assert result[0].elapsed_minutes == 20


def test_user_within_threshold_is_not_missing():
    users = [
        UserLastRegistration(
            user_id="u1", group_id="g1", last_registered_at=NOW - timedelta(minutes=5)
        )
    ]

    result = find_missing_data(users, THRESHOLD_MINUTES, now=NOW)

    assert result == []


def test_user_exactly_at_threshold_is_not_missing():
    users = [
        UserLastRegistration(
            user_id="u1",
            group_id="g1",
            last_registered_at=NOW - timedelta(minutes=THRESHOLD_MINUTES),
        )
    ]

    result = find_missing_data(users, THRESHOLD_MINUTES, now=NOW)

    assert result == []


def test_count_missing_by_group_defaults_healthy_groups_to_zero():
    users = [
        UserLastRegistration(user_id="u1", group_id="g1", last_registered_at=None),
        UserLastRegistration(user_id="u2", group_id="g2", last_registered_at=NOW),
    ]
    missing = find_missing_data(users, THRESHOLD_MINUTES, now=NOW)

    counts = count_missing_by_group(users, missing)

    assert counts == {"g1": 1, "g2": 0}


def test_count_missing_by_group_aggregates_multiple_missing_in_same_group():
    users = [
        UserLastRegistration(user_id="u1", group_id="g1", last_registered_at=None),
        UserLastRegistration(user_id="u2", group_id="g1", last_registered_at=None),
        UserLastRegistration(user_id="u3", group_id="g1", last_registered_at=NOW),
    ]
    missing = find_missing_data(users, THRESHOLD_MINUTES, now=NOW)

    counts = count_missing_by_group(users, missing)

    assert counts == {"g1": 2}


def test_count_active_by_group_counts_all_active_users_regardless_of_status():
    users = [
        UserLastRegistration(user_id="u1", group_id="g1", last_registered_at=None),
        UserLastRegistration(user_id="u2", group_id="g1", last_registered_at=NOW),
        UserLastRegistration(user_id="u3", group_id="g2", last_registered_at=NOW),
    ]

    counts = count_active_by_group(users)

    assert counts == {"g1": 2, "g2": 1}
