"""Repository for sessions and bill items using parameterized asyncpg queries."""

import json
from typing import Any

import asyncpg


async def create_session_with_items(
    conn: asyncpg.Connection,
    host_id: str,
    title: str,
    subtotal_paise: int,
    tax_paise: int,
    service_charge_paise: int,
    discount_paise: int,
    round_off_paise: int,
    total_paise: int,
    host_display_name: str,
    items: list[dict[str, Any]],
    bill_metadata: dict[str, str] | None = None,
    category: str = "food",
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Create a draft session, its bill items, and the host participant row atomically."""
    # 1. Insert session
    session_row = await conn.fetchrow(
        """
        INSERT INTO public.sessions (
          host_id, title, category, subtotal_paise, tax_paise, service_charge_paise,
          discount_paise, round_off_paise, total_paise, bill_metadata, status, expires_at
        ) VALUES (
          $1, $2, $3, $4, $5, $6, $7, $8, $9, $10::jsonb, 'draft', now() + interval '30 days'
        ) RETURNING *;
        """,
        host_id,
        title,
        category,
        subtotal_paise,
        tax_paise,
        service_charge_paise,
        discount_paise,
        round_off_paise,
        total_paise,
        json.dumps(bill_metadata or {}),
    )
    if not session_row:
        raise RuntimeError("Failed to insert session row.")

    # 2. Insert host as participant (host is always accepted)
    await conn.execute(
        """
        INSERT INTO public.session_participants (
          session_id, user_id, role, display_name, accepted_at
        ) VALUES ($1, $2, 'host', $3, now());
        """,
        session_row["id"],
        host_id,
        host_display_name,
    )

    # 3. Insert bill items
    inserted_items: list[dict[str, Any]] = []
    for idx, item in enumerate(items):
        item_row = await conn.fetchrow(
            """
            INSERT INTO public.bill_items (
              session_id, position, name, price_paise, item_kind
            ) VALUES ($1, $2, $3, $4, $5)
            RETURNING *;
            """,
            session_row["id"],
            item.get("position", idx),
            item["name"],
            item["price_paise"],
            item.get("item_kind", "standard"),
        )
        if item_row:
            inserted_items.append(dict(item_row))

    return dict(session_row), inserted_items


def _match_bill_items(
    existing_rows: list[dict[str, Any]],
    incoming_items: list[dict[str, Any]],
) -> tuple[dict[int, int], list[int]]:
    """Match incoming items to existing bill_items to preserve UUIDs and claims.

    Pass 1 pairs exact (item_kind, name, price_paise) matches (preferring same
    position). Pass 2 pairs remaining items of the same item_kind for in-place
    updates. Returns (incoming_idx -> existing_idx, unmatched_existing_indices).
    """
    unmatched = list(range(len(existing_rows)))
    matched: dict[int, int] = {}

    for i, item in enumerate(incoming_items):
        key = (item["item_kind"], item["name"], item["price_paise"])
        same_pos = [
            j
            for j in unmatched
            if (
                str(existing_rows[j].get("item_kind", "standard")),
                str(existing_rows[j]["name"]),
                int(existing_rows[j]["price_paise"]),
            )
            == key
            and int(existing_rows[j]["position"]) == item["position"]
        ]
        exact = same_pos or [
            j
            for j in unmatched
            if (
                str(existing_rows[j].get("item_kind", "standard")),
                str(existing_rows[j]["name"]),
                int(existing_rows[j]["price_paise"]),
            )
            == key
        ]
        if exact:
            j = exact[0]
            matched[i] = j
            unmatched.remove(j)

    for i, item in enumerate(incoming_items):
        if i in matched:
            continue
        same_kind = [
            j
            for j in unmatched
            if str(existing_rows[j].get("item_kind", "standard")) == item["item_kind"]
        ]
        if same_kind:
            j = same_kind[0]
            matched[i] = j
            unmatched.remove(j)

    return matched, unmatched


async def _apply_bill_item_updates(
    conn: asyncpg.Connection,
    session_id: str,
    existing_rows: list[dict[str, Any]],
    incoming: list[dict[str, Any]],
    matched: dict[int, int],
) -> None:
    """Update changed matched bill_items in place without unique-position collisions."""
    changed_pairs: list[tuple[dict[str, Any], dict[str, Any]]] = []
    pos_changes: list[dict[str, Any]] = []
    for i, j in matched.items():
        old_row = existing_rows[j]
        new_item = incoming[i]
        is_changed = (
            int(old_row["position"]) != new_item["position"]
            or str(old_row["name"]) != new_item["name"]
            or int(old_row["price_paise"]) != new_item["price_paise"]
            or str(old_row.get("item_kind", "standard")) != new_item["item_kind"]
        )
        if not is_changed:
            continue
        changed_pairs.append((old_row, new_item))
        if int(old_row["position"]) != new_item["position"]:
            pos_changes.append(old_row)

    if pos_changes:
        max_existing = max((int(r["position"]) for r in existing_rows), default=0)
        max_incoming = max((it["position"] for it in incoming), default=0)
        temp_base = max_existing + max_incoming + 100
        for offset, old_row in enumerate(pos_changes):
            await conn.execute(
                "UPDATE public.bill_items SET position = $3 WHERE session_id = $1 AND id = $2;",
                session_id,
                old_row["id"],
                temp_base + offset,
            )

    for old_row, new_item in changed_pairs:
        await conn.execute(
            """
            UPDATE public.bill_items
            SET position = $3, name = $4, price_paise = $5, item_kind = $6
            WHERE session_id = $1 AND id = $2;
            """,
            session_id,
            old_row["id"],
            new_item["position"],
            new_item["name"],
            new_item["price_paise"],
            new_item["item_kind"],
        )


async def _reconcile_bill_items(
    conn: asyncpg.Connection,
    session_id: str,
    raw_items: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    """Reconcile bill_items in place so unchanged tickets keep UUIDs and claims."""
    existing_rows = await get_session_items(conn, session_id)
    incoming = [
        {
            "position": int(item.get("position", idx)),
            "name": str(item["name"]),
            "price_paise": int(item["price_paise"]),
            "item_kind": str(item.get("item_kind", "standard")),
        }
        for idx, item in enumerate(raw_items)
    ]
    matched, unmatched_existing = _match_bill_items(existing_rows, incoming)

    # 1. Delete only genuinely removed items first (frees their unique positions).
    if unmatched_existing:
        delete_ids = [existing_rows[j]["id"] for j in unmatched_existing]
        await conn.execute(
            "DELETE FROM public.bill_items WHERE session_id = $1 AND id = ANY($2::uuid[]);",
            session_id,
            delete_ids,
        )

    # 2. Update changed matched rows in place.
    await _apply_bill_item_updates(conn, session_id, existing_rows, incoming, matched)

    # 3. Insert only genuinely new items.
    for i, new_item in enumerate(incoming):
        if i in matched:
            continue
        await conn.execute(
            """
            INSERT INTO public.bill_items (
              session_id, position, name, price_paise, item_kind
            ) VALUES ($1, $2, $3, $4, $5);
            """,
            session_id,
            new_item["position"],
            new_item["name"],
            new_item["price_paise"],
            new_item["item_kind"],
        )

    return await get_session_items(conn, session_id)


async def update_draft_session_with_items(
    conn: asyncpg.Connection,
    session_id: str,
    title: str | None,
    subtotal_paise: int,
    tax_paise: int,
    service_charge_paise: int,
    discount_paise: int,
    round_off_paise: int,
    total_paise: int,
    items: list[dict[str, Any]],
    bill_metadata: dict[str, str] | None = None,
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Update draft session adjustments and reconcile line items preserving IDs & claims."""
    update_query = """
        UPDATE public.sessions
        SET title = COALESCE($2, title),
            subtotal_paise = $3,
            tax_paise = $4,
            service_charge_paise = $5,
            discount_paise = $6,
            round_off_paise = $7,
            total_paise = $8,
            bill_metadata = COALESCE($9::jsonb, bill_metadata),
            revision = revision + 1,
            updated_at = now()
        WHERE id = $1
        RETURNING *;
    """
    row = await conn.fetchrow(
        update_query,
        session_id,
        title,
        subtotal_paise,
        tax_paise,
        service_charge_paise,
        discount_paise,
        round_off_paise,
        total_paise,
        json.dumps(bill_metadata) if bill_metadata is not None else None,
    )
    if not row:
        raise ValueError(f"Session {session_id} not found.")

    reconciled_items = await _reconcile_bill_items(conn, session_id, items)
    return dict(row), reconciled_items


async def patch_draft_session(
    conn: asyncpg.Connection,
    session_id: str,
    *,
    title: str | None,
    subtotal_paise: int,
    tax_paise: int,
    service_charge_paise: int,
    discount_paise: int,
    round_off_paise: int,
    total_paise: int,
    bill_metadata: dict[str, str] | None,
    items: list[dict[str, Any]] | None,
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Partially update a draft session, replacing bill_items only when provided."""
    row = await conn.fetchrow(
        """
        UPDATE public.sessions
        SET title = COALESCE($2, title),
            subtotal_paise = $3,
            tax_paise = $4,
            service_charge_paise = $5,
            discount_paise = $6,
            round_off_paise = $7,
            total_paise = $8,
            bill_metadata = COALESCE($9::jsonb, bill_metadata),
            revision = revision + 1,
            updated_at = now()
        WHERE id = $1
        RETURNING *;
        """,
        session_id,
        title,
        subtotal_paise,
        tax_paise,
        service_charge_paise,
        discount_paise,
        round_off_paise,
        total_paise,
        json.dumps(bill_metadata) if bill_metadata is not None else None,
    )
    if not row:
        raise ValueError(f"Session {session_id} not found.")

    if items is None:
        existing_items = await get_session_items(conn, session_id)
        return dict(row), existing_items

    reconciled_items = await _reconcile_bill_items(conn, session_id, items)
    return dict(row), reconciled_items


async def get_session_by_id(
    conn: asyncpg.Connection,
    session_id: str,
) -> dict[str, Any] | None:
    """Fetch session row by UUID."""
    row = await conn.fetchrow(
        "SELECT * FROM public.sessions WHERE id = $1;",
        session_id,
    )
    return dict(row) if row else None


async def lock_session_for_update(
    conn: asyncpg.Connection,
    session_id: str,
) -> dict[str, Any] | None:
    """Acquire exclusive FOR UPDATE lock on session row (Section 8.7)."""
    row = await conn.fetchrow(
        "SELECT * FROM public.sessions WHERE id = $1 FOR UPDATE;",
        session_id,
    )
    return dict(row) if row else None


async def get_session_items(
    conn: asyncpg.Connection,
    session_id: str,
) -> list[dict[str, Any]]:
    """Fetch all bill items for a session ordered by position."""
    rows = await conn.fetch(
        "SELECT * FROM public.bill_items WHERE session_id = $1 ORDER BY position ASC;",
        session_id,
    )
    return [dict(r) for r in rows]


async def update_session_status(
    conn: asyncpg.Connection,
    session_id: str,
    new_status: str,
) -> dict[str, Any]:
    """Update session status and increment revision atomically (Section 8.7)."""
    row = await conn.fetchrow(
        """
        UPDATE public.sessions
        SET status = $2,
            revision = revision + 1,
            updated_at = now()
        WHERE id = $1
        RETURNING *;
        """,
        session_id,
        new_status,
    )
    if not row:
        raise RuntimeError("Failed to update session status.")
    return dict(row)


async def get_participant(
    conn: asyncpg.Connection,
    session_id: str,
    user_id: str,
) -> dict[str, Any] | None:
    """Fetch participant row for a specific user within a session."""
    row = await conn.fetchrow(
        """
        SELECT * FROM public.session_participants
        WHERE session_id = $1 AND user_id = $2;
        """,
        session_id,
        user_id,
    )
    return dict(row) if row else None


async def get_participant_by_id(
    conn: asyncpg.Connection,
    session_id: str,
    participant_id: str,
) -> dict[str, Any] | None:
    """Fetch participant row scoped strictly to session_id (prevents cross-session IDOR)."""
    row = await conn.fetchrow(
        """
        SELECT * FROM public.session_participants
        WHERE session_id = $1 AND id = $2;
        """,
        session_id,
        participant_id,
    )
    return dict(row) if row else None


async def list_participants(
    conn: asyncpg.Connection,
    session_id: str,
) -> list[dict[str, Any]]:
    """List all participants in a session."""
    rows = await conn.fetch(
        """
        SELECT * FROM public.session_participants
        WHERE session_id = $1
        ORDER BY joined_at ASC;
        """,
        session_id,
    )
    return [dict(r) for r in rows]


async def upsert_ride_details_with_stops(
    conn: asyncpg.Connection,
    session_id: str,
    ride_details: dict[str, Any],
) -> dict[str, Any]:
    """Upsert public.ride_details and replace ordered public.ride_stops atomically."""
    detail_row = await conn.fetchrow(
        """
        INSERT INTO public.ride_details (
          session_id, vehicle_type, distance_mode,
          base_fare_paise, fuel_paise, tolls_paise, other_charges_paise
        ) VALUES ($1, $2, $3, $4, $5, $6, $7)
        ON CONFLICT (session_id) DO UPDATE SET
          vehicle_type = EXCLUDED.vehicle_type,
          distance_mode = EXCLUDED.distance_mode,
          base_fare_paise = EXCLUDED.base_fare_paise,
          fuel_paise = EXCLUDED.fuel_paise,
          tolls_paise = EXCLUDED.tolls_paise,
          other_charges_paise = EXCLUDED.other_charges_paise,
          updated_at = now()
        RETURNING *;
        """,
        session_id,
        ride_details["vehicle_type"],
        ride_details["distance_mode"],
        int(ride_details["base_fare_paise"]),
        int(ride_details["fuel_paise"]),
        int(ride_details["tolls_paise"]),
        int(ride_details["other_charges_paise"]),
    )
    if not detail_row:
        raise RuntimeError("Failed to persist ride_details.")

    await conn.execute(
        "DELETE FROM public.ride_stops WHERE session_id = $1;",
        session_id,
    )
    stop_rows: list[dict[str, Any]] = []
    for stop in ride_details["stops"]:
        order = int(stop["stop_order"])
        inserted = await conn.fetchrow(
            """
            INSERT INTO public.ride_stops (
              session_id, stop_order, label, latitude_e6, longitude_e6,
              distance_from_prev_meters, distance_source
            ) VALUES ($1, $2, $3, $4, $5, $6, $7)
            RETURNING *;
            """,
            session_id,
            order,
            stop["label"],
            stop.get("latitude_e6"),
            stop.get("longitude_e6"),
            None if order == 0 else stop.get("distance_from_prev_meters"),
            None if order == 0 else stop.get("distance_source"),
        )
        if inserted:
            stop_rows.append(dict(inserted))

    result = dict(detail_row)
    result["stops"] = stop_rows
    return result


async def get_ride_details_with_stops(
    conn: asyncpg.Connection,
    session_id: str,
) -> dict[str, Any] | None:
    """Fetch ride_details and ordered ride_stops for a travel_ride session."""
    detail_row = await conn.fetchrow(
        "SELECT * FROM public.ride_details WHERE session_id = $1;",
        session_id,
    )
    if not detail_row:
        return None
    stop_rows = await conn.fetch(
        """
        SELECT * FROM public.ride_stops
        WHERE session_id = $1
        ORDER BY stop_order ASC;
        """,
        session_id,
    )
    result = dict(detail_row)
    result["stops"] = [dict(r) for r in stop_rows]
    return result


async def delete_session(
    conn: asyncpg.Connection,
    session_id: str,
) -> bool:
    """Delete a draft or active session (cascades items, participants, claims, invites)."""
    deleted_id = await conn.fetchval(
        """
        DELETE FROM public.sessions
        WHERE id = $1 AND status IN ('draft', 'active')
        RETURNING id;
        """,
        session_id,
    )
    return deleted_id is not None
