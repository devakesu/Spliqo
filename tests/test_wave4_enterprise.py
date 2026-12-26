"""Wave 4 enterprise hardening tests: N+1 batching, probes, timeouts, and role lint."""

from pathlib import Path
from typing import Any
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from httpx import ASGITransport, AsyncClient

from app.core import database
from app.main import app
from app.repositories import claims_repo, sessions_repo, settlements_repo


@pytest.mark.asyncio
async def test_healthz_probe_no_db_call() -> None:
    """/healthz returns 200 without acquiring a database connection."""
    with patch("app.api.v1.health.check_db_readiness", AsyncMock()) as db_check:
        async with AsyncClient(
            transport=ASGITransport(app=app),
            base_url="http://test",
        ) as client:
            resp = await client.get("/healthz")
    assert resp.status_code == 200
    body = resp.json()
    assert body["status"] == "ok"
    assert "timestamp" in body
    db_check.assert_not_awaited()


@pytest.mark.asyncio
async def test_readyz_probe_ready_and_unavailable() -> None:
    """/readyz returns 200 when DB is reachable and 503 when unavailable."""
    with patch("app.api.v1.health.check_db_readiness", AsyncMock(return_value=True)):
        async with AsyncClient(
            transport=ASGITransport(app=app),
            base_url="http://test",
        ) as client:
            ok_resp = await client.get("/readyz")
    assert ok_resp.status_code == 200
    assert ok_resp.json()["status"] == "ready"
    assert ok_resp.json()["database"] == "ok"

    with patch("app.api.v1.health.check_db_readiness", AsyncMock(return_value=False)):
        async with AsyncClient(
            transport=ASGITransport(app=app),
            base_url="http://test",
        ) as client:
            fail_resp = await client.get("/readyz")
    assert fail_resp.status_code == 503
    assert fail_resp.json()["status"] == "not_ready"
    assert fail_resp.json()["database"] == "unavailable"


@pytest.mark.asyncio
async def test_claims_repo_bulk_insert_and_replace_are_batched() -> None:
    """Multiple claim insertions run in a single unnest query."""
    conn = MagicMock()
    conn.execute = AsyncMock()
    claims = [(f"00000000-0000-0000-0000-00000000000{i}", "11111111-1111-1111-1111-111111111111") for i in range(10)]
    await claims_repo.bulk_insert_claims(
        conn,
        "22222222-2222-2222-2222-222222222222",
        claims,
        source="self",
    )
    assert conn.execute.await_count == 1
    assert "unnest" in conn.execute.await_args.args[0].lower()

    conn2 = MagicMock()
    conn2.fetch = AsyncMock(return_value=[])
    conn2.execute = AsyncMock()
    new_pids = [f"33333333-3333-3333-3333-33333333333{i}" for i in range(5)]
    await claims_repo.replace_item_claims_host(
        conn2,
        "22222222-2222-2222-2222-222222222222",
        "44444444-4444-4444-4444-444444444444",
        new_pids,
    )
    insert_calls = [
        call for call in conn2.execute.await_args_list
        if "insert into public.item_claims" in call.args[0].lower()
    ]
    assert len(insert_calls) == 1
    assert "unnest" in insert_calls[0].args[0].lower()


@pytest.mark.asyncio
async def test_settlements_repo_bulk_operations_are_batched() -> None:
    """bulk_create_settlements and replace_payout_profiles use single unnest queries."""
    conn = MagicMock()
    conn.execute = AsyncMock()
    final_amounts = {f"00000000-0000-0000-0000-00000000000{i}": 1000 for i in range(6)}
    await settlements_repo.bulk_create_settlements(
        conn,
        "22222222-2222-2222-2222-222222222222",
        final_amounts,
        auto_paid_participant_ids={"00000000-0000-0000-0000-000000000000"},
    )
    assert conn.execute.await_count == 1
    sql = conn.execute.await_args.args[0].lower()
    assert "unnest" in sql
    assert conn.execute.await_args.args[4][0] == "paid"
    assert conn.execute.await_args.args[4][1] == "unpaid"

    conn2 = MagicMock()
    conn2.execute = AsyncMock()
    conn2.fetch = AsyncMock(
        return_value=[
            {"id": f"id-{i}", "user_id": "u-1", "upi_id_encrypted": b"enc", "upi_id_bidx": f"b-{i}", "position": i, "is_active": True}
            for i in range(5)
        ],
    )
    entries = [(i, b"enc", f"b-{i}") for i in range(5)]
    res = await settlements_repo.replace_payout_profiles(conn2, "u-1", entries)
    assert len(res) == 5
    assert conn2.fetch.await_count == 1
    assert "unnest" in conn2.fetch.await_args.args[0].lower()


@pytest.mark.asyncio
async def test_sessions_repo_batched_items_reconcile_and_stops() -> None:
    """create_session_with_items, _reconcile_bill_items, and upsert_ride_details_with_stops batch writes."""
    conn = MagicMock()
    conn.fetchrow = AsyncMock(return_value={"id": "sess-1"})
    conn.execute = AsyncMock()
    conn.fetch = AsyncMock(
        return_value=[
            {"id": f"item-{i}", "session_id": "sess-1", "position": i, "name": f"Item {i}", "price_paise": 100, "item_kind": "standard"}
            for i in range(8)
        ],
    )
    items = [{"position": i, "name": f"Item {i}", "price_paise": 100} for i in range(8)]
    _, created_items = await sessions_repo.create_session_with_items(
        conn,
        host_id="u-host",
        title="Dinner",
        subtotal_paise=800,
        tax_paise=0,
        service_charge_paise=0,
        discount_paise=0,
        round_off_paise=0,
        total_paise=800,
        host_display_name="Alice",
        items=items,
    )
    assert len(created_items) == 8
    assert conn.fetch.await_count == 1
    assert "unnest" in conn.fetch.await_args.args[0].lower()

    # Pass 0 explicit ID preservation + batched UPDATE + batched INSERT
    existing_rows: list[dict[str, Any]] = [
        {"id": "uuid-a", "position": 0, "name": "Old Ticket", "price_paise": 1000, "item_kind": "ticket"},
        {"id": "uuid-b", "position": 1, "name": "Same Ticket", "price_paise": 2000, "item_kind": "ticket"},
    ]
    conn_rec = MagicMock()
    conn_rec.fetch = AsyncMock(return_value=existing_rows)
    conn_rec.execute = AsyncMock()
    incoming = [
        {"id": "uuid-a", "position": 0, "name": "Renamed Ticket", "price_paise": 1500, "item_kind": "ticket"},
        {"id": "uuid-b", "position": 1, "name": "Same Ticket", "price_paise": 2000, "item_kind": "ticket"},
        {"position": 2, "name": "Brand New A", "price_paise": 500, "item_kind": "ticket"},
        {"position": 3, "name": "Brand New B", "price_paise": 600, "item_kind": "ticket"},
    ]
    await sessions_repo._reconcile_bill_items(conn_rec, "sess-1", incoming)
    executed_sqls = [call.args[0].lower() for call in conn_rec.execute.await_args_list]
    assert not any("delete from public.bill_items" in sql for sql in executed_sqls)
    update_sqls = [sql for sql in executed_sqls if "update public.bill_items" in sql]
    insert_sqls = [sql for sql in executed_sqls if "insert into public.bill_items" in sql]
    assert len(update_sqls) == 1
    assert "unnest" in update_sqls[0]
    assert len(insert_sqls) == 1
    assert "unnest" in insert_sqls[0]

    # Ride stops batch insert
    conn_ride = MagicMock()
    conn_ride.fetchrow = AsyncMock(return_value={"session_id": "sess-ride"})
    conn_ride.execute = AsyncMock()
    conn_ride.fetch = AsyncMock(
        return_value=[{"id": f"stop-{i}", "stop_order": i} for i in range(5)],
    )
    ride_details = {
        "vehicle_type": "taxi",
        "distance_mode": "manual",
        "base_fare_paise": 50000,
        "fuel_paise": 0,
        "tolls_paise": 0,
        "other_charges_paise": 0,
        "stops": [
            {
                "stop_order": i,
                "label": f"Stop {i}",
                "distance_from_prev_meters": None if i == 0 else 1000 * i,
                "distance_source": None if i == 0 else "manual",
            }
            for i in range(5)
        ],
    }
    res_ride = await sessions_repo.upsert_ride_details_with_stops(conn_ride, "sess-ride", ride_details)
    assert len(res_ride["stops"]) == 5
    assert conn_ride.fetch.await_count == 1
    assert "unnest" in conn_ride.fetch.await_args.args[0].lower()


@pytest.mark.asyncio
async def test_db_pool_configures_server_timeouts() -> None:
    """init_db_pool sets statement_timeout, lock_timeout, and idle_in_transaction_session_timeout."""
    old_pool = database._pool
    database._pool = None
    fake_pool = MagicMock()
    try:
        with patch("app.core.database.asyncpg.create_pool", AsyncMock(return_value=fake_pool)) as mock_create:
            pool = await database.init_db_pool()
            assert pool is fake_pool
            assert mock_create.await_args is not None
            kwargs = mock_create.await_args.kwargs
            server_settings = kwargs["server_settings"]
            assert server_settings["statement_timeout"] == "15000"
            assert server_settings["lock_timeout"] == "5000"
            assert server_settings["idle_in_transaction_session_timeout"] == "30000"
    finally:
        database._pool = old_pool


def test_spliqo_api_migration_static_lint() -> None:
    """Migration uses per-command policies, append-only audit_log, and no hardcoded password."""
    sql_path = Path("supabase/migrations/20261225000003_spliqo_api_role_and_grants.sql")
    sql = sql_path.read_text(encoding="utf-8")
    sql_lines = [
        line for line in sql.splitlines() if not line.lstrip().startswith("--")
    ]
    executable_lower = "\n".join(sql_lines).lower()

    assert "for all" not in executable_lower
    assert "password" not in executable_lower
    assert "grant select, insert on table public.audit_log to spliqo_api;" in executable_lower
    audit_section = executable_lower.split("audit_log")[1].split(";")[0]
    assert "grant update" not in audit_section
    assert "grant delete" not in audit_section
    assert "nologin" in executable_lower
    assert "nosuperuser" in executable_lower
