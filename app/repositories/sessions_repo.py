"""Repository for sessions and bill items using parameterized asyncpg queries."""

import json
from typing import Any

import asyncpg

_SESSION_COLUMNS = (
    "id, host_id, title, category, template_id, cycle_key, event_id, currency, "
    "subtotal_paise, tax_paise, service_charge_paise, discount_paise, "
    "round_off_paise, total_paise, bill_metadata, status, revision, "
    "expires_at, finalized_at, created_at, updated_at"
)
_ITEM_COLUMNS = "id, session_id, position, name, price_paise, item_kind"
_PARTICIPANT_COLUMNS = (
    "id, session_id, user_id, role, display_name, selection_completed_at, "
    "accepted_at, joined_at, phone_number_bidx"
)
_RIDE_DETAILS_COLUMNS = (
    "session_id, vehicle_type, distance_mode, base_fare_paise, "
    "fuel_paise, tolls_paise, other_charges_paise, created_at, updated_at"
)
_RIDE_STOP_COLUMNS = (
    "id, session_id, stop_order, label, latitude_e6, longitude_e6, "
    "distance_from_prev_meters, distance_source, created_at"
)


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
    event_id: str | None = None,
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Create a draft session, its bill items, and the host participant row atomically."""
    # 1. Insert session
    session_row = await conn.fetchrow(
        f"""
        INSERT INTO public.sessions (
          host_id, title, category, event_id, subtotal_paise, tax_paise, service_charge_paise,
          discount_paise, round_off_paise, total_paise, bill_metadata, status, expires_at
        ) VALUES (
          $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11::jsonb, 'draft', now() + interval '30 days'
        ) RETURNING {_SESSION_COLUMNS};
        """,  # noqa: S608
        host_id,
        title,
        category,
        event_id,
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

    # 3. Batch-insert bill items
    inserted_items: list[dict[str, Any]] = []
    if items:
        positions = [int(item.get("position", idx)) for idx, item in enumerate(items)]
        names = [str(item["name"]) for item in items]
        prices = [int(item["price_paise"]) for item in items]
        kinds = [str(item.get("item_kind", "standard")) for item in items]
        rows = await conn.fetch(
            f"""
            INSERT INTO public.bill_items (
              session_id, position, name, price_paise, item_kind
            )
            SELECT $1, x.position, x.name, x.price_paise, x.item_kind
            FROM unnest($2::int[], $3::text[], $4::bigint[], $5::text[])
              AS x(position, name, price_paise, item_kind)
            RETURNING {_ITEM_COLUMNS};
            """,  # noqa: S608
            session_row["id"],
            positions,
            names,
            prices,
            kinds,
        )
        inserted_items = [dict(r) for r in rows]

    return dict(session_row), inserted_items


def _match_by_id(
    item: dict[str, Any],
    existing_rows: list[dict[str, Any]],
    unmatched: list[int],
) -> int | None:
    raw_id = item.get("id")
    if raw_id is None:
        return None
    target_id = str(raw_id)
    for j in unmatched:
        row = existing_rows[j]
        if (
            str(row["id"]) == target_id
            and str(row.get("item_kind", "standard")) == item["item_kind"]
        ):
            return j
    return None


def _match_by_exact(
    item: dict[str, Any],
    existing_rows: list[dict[str, Any]],
    unmatched: list[int],
) -> int | None:
    key = (item["item_kind"], item["name"], item["price_paise"])
    fallback: int | None = None
    for j in unmatched:
        row = existing_rows[j]
        row_key = (
            str(row.get("item_kind", "standard")),
            str(row["name"]),
            int(row["price_paise"]),
        )
        if row_key != key:
            continue
        if int(row["position"]) == item["position"]:
            return j
        if fallback is None:
            fallback = j
    return fallback


def _match_by_safe_kind(
    item: dict[str, Any],
    existing_rows: list[dict[str, Any]],
    unmatched: list[int],
) -> int | None:
    kind = item["item_kind"]
    for j in unmatched:
        row = existing_rows[j]
        row_kind = str(row.get("item_kind", "standard"))
        if kind == "shared_fee" and row_kind == "shared_fee":
            return j
        if kind == "leg" and row_kind == "leg" and str(row["name"]) == item["name"]:
            return j
    return None


def _match_bill_items(
    existing_rows: list[dict[str, Any]],
    incoming_items: list[dict[str, Any]],
) -> tuple[dict[int, int], list[int]]:
    """Match incoming items to existing bill_items to preserve UUIDs safely.

    Pass 0: explicit incoming item `id` matching same `item_kind`.
    Pass 1: exact (item_kind, name, price_paise), preferring same position.
    Pass 2: safe kind-specific preservation ONLY — `shared_fee` (singleton per
    session) and `leg` with identical route name. Standard/ticket items are
    NEVER greedily reused across unrelated replacements.
    """
    unmatched = list(range(len(existing_rows)))
    matched: dict[int, int] = {}

    for matcher in (_match_by_id, _match_by_exact, _match_by_safe_kind):
        for i, item in enumerate(incoming_items):
            if i in matched:
                continue
            found = matcher(item, existing_rows, unmatched)
            if found is not None:
                matched[i] = found
                unmatched.remove(found)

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
        shift_ids = [old_row["id"] for old_row in pos_changes]
        shift_positions = [temp_base + offset for offset in range(len(pos_changes))]
        await conn.execute(
            """
            UPDATE public.bill_items AS b
            SET position = u.temp_pos
            FROM unnest($2::uuid[], $3::int[]) AS u(id, temp_pos)
            WHERE b.session_id = $1 AND b.id = u.id;
            """,
            session_id,
            shift_ids,
            shift_positions,
        )

    if changed_pairs:
        upd_ids = [old_row["id"] for old_row, _ in changed_pairs]
        upd_positions = [new_item["position"] for _, new_item in changed_pairs]
        upd_names = [new_item["name"] for _, new_item in changed_pairs]
        upd_prices = [new_item["price_paise"] for _, new_item in changed_pairs]
        upd_kinds = [new_item["item_kind"] for _, new_item in changed_pairs]
        await conn.execute(
            """
            UPDATE public.bill_items AS b
            SET position = u.position,
                name = u.name,
                price_paise = u.price_paise,
                item_kind = u.item_kind
            FROM unnest($2::uuid[], $3::int[], $4::text[], $5::bigint[], $6::text[])
              AS u(id, position, name, price_paise, item_kind)
            WHERE b.session_id = $1 AND b.id = u.id;
            """,
            session_id,
            upd_ids,
            upd_positions,
            upd_names,
            upd_prices,
            upd_kinds,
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
            "id": str(item["id"]) if item.get("id") is not None else None,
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

    # 3. Batch-insert only genuinely new items.
    new_items = [new_item for i, new_item in enumerate(incoming) if i not in matched]
    if new_items:
        await conn.execute(
            """
            INSERT INTO public.bill_items (
              session_id, position, name, price_paise, item_kind
            )
            SELECT $1, x.position, x.name, x.price_paise, x.item_kind
            FROM unnest($2::int[], $3::text[], $4::bigint[], $5::text[])
              AS x(position, name, price_paise, item_kind);
            """,
            session_id,
            [it["position"] for it in new_items],
            [it["name"] for it in new_items],
            [it["price_paise"] for it in new_items],
            [it["item_kind"] for it in new_items],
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
    update_query = f"""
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
        RETURNING {_SESSION_COLUMNS};
    """  # noqa: S608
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
        f"""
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
        RETURNING {_SESSION_COLUMNS};
        """,  # noqa: S608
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
        f"SELECT {_SESSION_COLUMNS} FROM public.sessions WHERE id = $1;",  # noqa: S608
        session_id,
    )
    return dict(row) if row else None


async def lock_session_for_update(
    conn: asyncpg.Connection,
    session_id: str,
) -> dict[str, Any] | None:
    """Acquire exclusive FOR UPDATE lock on session row (Section 8.7)."""
    row = await conn.fetchrow(
        f"SELECT {_SESSION_COLUMNS} FROM public.sessions WHERE id = $1 FOR UPDATE;",  # noqa: S608
        session_id,
    )
    return dict(row) if row else None


async def lock_session_for_share(
    conn: asyncpg.Connection,
    session_id: str,
) -> dict[str, Any] | None:
    """Acquire shared FOR SHARE lock on session row (Section 8.7)."""
    row = await conn.fetchrow(
        f"SELECT {_SESSION_COLUMNS} FROM public.sessions WHERE id = $1 FOR SHARE;",  # noqa: S608
        session_id,
    )
    return dict(row) if row else None


async def get_session_items(
    conn: asyncpg.Connection,
    session_id: str,
) -> list[dict[str, Any]]:
    """Fetch all bill items for a session ordered by position."""
    rows = await conn.fetch(
        f"SELECT {_ITEM_COLUMNS} FROM public.bill_items WHERE session_id = $1 ORDER BY position ASC;",  # noqa: S608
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
        f"""
        UPDATE public.sessions
        SET status = $2::public.session_status,
            finalized_at = CASE
                WHEN $2::public.session_status = 'finalized'::public.session_status THEN now()
                WHEN $2::public.session_status = 'reviewing'::public.session_status THEN NULL
                ELSE finalized_at
            END,
            revision = revision + 1,
            updated_at = now()
        WHERE id = $1
        RETURNING {_SESSION_COLUMNS};
        """,  # noqa: S608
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
        f"""
        SELECT {_PARTICIPANT_COLUMNS} FROM public.session_participants
        WHERE session_id = $1 AND user_id = $2;
        """,  # noqa: S608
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
        f"""
        SELECT {_PARTICIPANT_COLUMNS} FROM public.session_participants
        WHERE session_id = $1 AND id = $2;
        """,  # noqa: S608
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
        f"""
        SELECT {_PARTICIPANT_COLUMNS} FROM public.session_participants
        WHERE session_id = $1
        ORDER BY joined_at ASC;
        """,  # noqa: S608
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
        f"""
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
        RETURNING {_RIDE_DETAILS_COLUMNS};
        """,  # noqa: S608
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
    stops = ride_details["stops"]
    stop_rows: list[dict[str, Any]] = []
    if stops:
        orders = [int(stop["stop_order"]) for stop in stops]
        labels = [str(stop["label"]) for stop in stops]
        lats = [stop.get("latitude_e6") for stop in stops]
        lons = [stop.get("longitude_e6") for stop in stops]
        dists = [
            None
            if int(stop["stop_order"]) == 0
            else stop.get("distance_from_prev_meters")
            for stop in stops
        ]
        sources = [
            None if int(stop["stop_order"]) == 0 else stop.get("distance_source")
            for stop in stops
        ]
        inserted_rows = await conn.fetch(
            f"""
            INSERT INTO public.ride_stops (
              session_id, stop_order, label, latitude_e6, longitude_e6,
              distance_from_prev_meters, distance_source
            )
            SELECT $1, x.stop_order, x.label, x.latitude_e6, x.longitude_e6,
                   x.distance_from_prev_meters, x.distance_source
            FROM unnest($2::int[], $3::text[], $4::int[], $5::int[], $6::int[], $7::text[])
              AS x(stop_order, label, latitude_e6, longitude_e6,
                   distance_from_prev_meters, distance_source)
            RETURNING {_RIDE_STOP_COLUMNS};
            """,  # noqa: S608
            session_id,
            orders,
            labels,
            lats,
            lons,
            dists,
            sources,
        )
        stop_rows = [dict(r) for r in inserted_rows]

    result = dict(detail_row)
    result["stops"] = stop_rows
    return result


async def get_ride_details_with_stops(
    conn: asyncpg.Connection,
    session_id: str,
) -> dict[str, Any] | None:
    """Fetch ride_details and ordered ride_stops for a travel_ride session."""
    detail_row = await conn.fetchrow(
        f"SELECT {_RIDE_DETAILS_COLUMNS} FROM public.ride_details WHERE session_id = $1;",  # noqa: S608
        session_id,
    )
    if not detail_row:
        return None
    stop_rows = await conn.fetch(
        f"""
        SELECT {_RIDE_STOP_COLUMNS} FROM public.ride_stops
        WHERE session_id = $1
        ORDER BY stop_order ASC;
        """,  # noqa: S608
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


async def set_session_event_id(
    conn: asyncpg.Connection,
    session_id: str,
    event_id: str | None,
) -> dict[str, Any] | None:
    """Attach or detach a session from a multi-expense event container."""
    row = await conn.fetchrow(
        f"""
        UPDATE public.sessions
        SET event_id = $2,
            revision = revision + 1
        WHERE id = $1
        RETURNING {_SESSION_COLUMNS};
        """,  # noqa: S608
        session_id,
        event_id,
    )
    return dict(row) if row else None


async def list_session_payers(
    conn: asyncpg.Connection,
    session_id: str,
) -> list[dict[str, Any]]:
    rows = await conn.fetch(
        """
        SELECT id, session_id, participant_id, paid_paise
        FROM public.session_payers
        WHERE session_id = $1
        ORDER BY created_at ASC;
        """,
        session_id,
    )
    return [dict(r) for r in rows]


async def replace_session_payers(
    conn: asyncpg.Connection,
    session_id: str,
    payers: list[tuple[str, int]],
) -> list[dict[str, Any]]:
    await conn.execute(
        "DELETE FROM public.session_payers WHERE session_id = $1;",
        session_id,
    )
    if not payers:
        return []
    rows = await conn.fetch(
        """
        INSERT INTO public.session_payers (session_id, participant_id, paid_paise)
        SELECT $1, x.participant_id, x.paid_paise
        FROM unnest($2::uuid[], $3::bigint[]) AS x(participant_id, paid_paise)
        RETURNING id, session_id, participant_id, paid_paise;
        """,
        session_id,
        [p[0] for p in payers],
        [int(p[1]) for p in payers],
    )
    return [dict(r) for r in rows]


_SESSION_TRANSFER_COLUMNS = (
    "id, session_id, from_participant_id, to_participant_id, from_user_id, "
    "to_user_id, from_name, to_name, amount_paise, pay_status, "
    "marked_pending_at, confirmed_at, created_at, updated_at"
)


async def list_session_transfers(
    conn: asyncpg.Connection,
    session_id: str,
) -> list[dict[str, Any]]:
    rows = await conn.fetch(
        f"""
        SELECT {_SESSION_TRANSFER_COLUMNS}
        FROM public.session_transfers
        WHERE session_id = $1
        ORDER BY amount_paise DESC, from_name ASC, to_name ASC;
        """,  # noqa: S608
        session_id,
    )
    return [dict(r) for r in rows]


async def replace_session_transfers(
    conn: asyncpg.Connection,
    session_id: str,
    transfers: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    await conn.execute(
        "DELETE FROM public.session_transfers WHERE session_id = $1;",
        session_id,
    )
    if not transfers:
        return []
    rows = await conn.fetch(
        f"""
        INSERT INTO public.session_transfers (
          session_id, from_participant_id, to_participant_id, from_user_id,
          to_user_id, from_name, to_name, amount_paise, pay_status
        )
        SELECT $1, x.from_participant_id, x.to_participant_id, x.from_user_id,
               x.to_user_id, x.from_name, x.to_name, x.amount_paise, 'unpaid'::public.pay_status
        FROM unnest(
          $2::uuid[], $3::uuid[], $4::uuid[], $5::uuid[],
          $6::text[], $7::text[], $8::bigint[]
        ) AS x(
          from_participant_id, to_participant_id, from_user_id, to_user_id,
          from_name, to_name, amount_paise
        )
        RETURNING {_SESSION_TRANSFER_COLUMNS};
        """,  # noqa: S608
        session_id,
        [t["from_participant_id"] for t in transfers],
        [t["to_participant_id"] for t in transfers],
        [t["from_user_id"] for t in transfers],
        [t["to_user_id"] for t in transfers],
        [t["from_name"] for t in transfers],
        [t["to_name"] for t in transfers],
        [int(t["amount_paise"]) for t in transfers],
    )
    return [dict(r) for r in rows]


async def get_session_transfer(
    conn: asyncpg.Connection,
    session_id: str,
    transfer_id: str,
    *,
    for_update: bool = False,
) -> dict[str, Any] | None:
    suffix = " FOR UPDATE" if for_update else ""
    row = await conn.fetchrow(
        f"""
        SELECT {_SESSION_TRANSFER_COLUMNS}
        FROM public.session_transfers
        WHERE session_id = $1 AND id = $2{suffix};
        """,  # noqa: S608
        session_id,
        transfer_id,
    )
    return dict(row) if row else None


async def update_session_transfer_status(
    conn: asyncpg.Connection,
    transfer_id: str,
    *,
    expected_status: str,
    new_status: str,
) -> dict[str, Any] | None:
    row = await conn.fetchrow(
        f"""
        UPDATE public.session_transfers
        SET pay_status = $3::public.pay_status,
            marked_pending_at = CASE
              WHEN $3::public.pay_status = 'pending'::public.pay_status THEN now()
              WHEN $3::public.pay_status = 'unpaid'::public.pay_status THEN NULL
              ELSE marked_pending_at
            END,
            confirmed_at = CASE
              WHEN $3::public.pay_status = 'paid'::public.pay_status THEN now()
              ELSE NULL
            END
        WHERE id = $1 AND pay_status = $2::public.pay_status
        RETURNING {_SESSION_TRANSFER_COLUMNS};
        """,  # noqa: S608
        transfer_id,
        expected_status,
        new_status,
    )
    return dict(row) if row else None


async def count_non_unpaid_session_transfers(
    conn: asyncpg.Connection,
    session_id: str,
) -> int:
    val = await conn.fetchval(
        """
        SELECT count(*)::int
        FROM public.session_transfers
        WHERE session_id = $1 AND pay_status <> 'unpaid';
        """,
        session_id,
    )
    return int(val or 0)


async def delete_session_transfers(
    conn: asyncpg.Connection,
    session_id: str,
) -> None:
    await conn.execute(
        "DELETE FROM public.session_transfers WHERE session_id = $1;",
        session_id,
    )
