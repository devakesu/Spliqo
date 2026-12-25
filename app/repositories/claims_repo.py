"""Repository for item claims."""

from collections import defaultdict

import asyncpg


async def get_claims_by_session(
    conn: asyncpg.Connection,
    session_id: str,
) -> dict[str, list[str]]:
    """Retrieve all claims in a session mapped by item_id to list of participant_ids."""
    rows = await conn.fetch(
        """
        SELECT item_id, participant_id
        FROM public.item_claims
        WHERE session_id = $1;
        """,
        session_id,
    )
    result: dict[str, list[str]] = defaultdict(list)
    for r in rows:
        result[str(r["item_id"])].append(str(r["participant_id"]))
    return dict(result)


async def bulk_insert_claims(
    conn: asyncpg.Connection,
    session_id: str,
    claims: list[tuple[str, str]],  # (item_id, participant_id)
    *,
    source: str = "self",
) -> None:
    """Batch-insert idempotent claims scoped to session_id using a single unnest query."""
    deduped = list(dict.fromkeys(claims))
    if not deduped:
        return
    item_ids = [pair[0] for pair in deduped]
    participant_ids = [pair[1] for pair in deduped]
    await conn.execute(
        """
        INSERT INTO public.item_claims (
          session_id, item_id, participant_id, source
        )
        SELECT $1, x.item_id, x.participant_id, $4::public.claim_source
        FROM unnest($2::uuid[], $3::uuid[]) AS x(item_id, participant_id)
        ON CONFLICT (item_id, participant_id) DO NOTHING;
        """,
        session_id,
        item_ids,
        participant_ids,
        source,
    )


async def bulk_insert_host_claims(
    conn: asyncpg.Connection,
    session_id: str,
    claims: list[tuple[str, str]],  # (item_id, participant_id)
) -> None:
    """Insert host-assigned claims during reviewing resolution."""
    await bulk_insert_claims(conn, session_id, claims, source="host_assigned")


async def replace_item_claims_host(
    conn: asyncpg.Connection,
    session_id: str,
    item_id: str,
    participant_ids: list[str],
) -> None:
    """Reconcile claims on one item, preserving existing 'self' claim sources."""
    target_ids = list(dict.fromkeys(participant_ids))
    target_set = set(target_ids)

    existing_rows = await conn.fetch(
        """
        SELECT participant_id
        FROM public.item_claims
        WHERE session_id = $1 AND item_id = $2;
        """,
        session_id,
        item_id,
    )
    existing_ids = {str(r["participant_id"]) for r in existing_rows}

    removed_ids = [pid for pid in existing_ids if pid not in target_set]
    if removed_ids:
        # SECURITY: authenticated has zero UPDATE grant on item_claims; only the
        # authorized Backend host-assignment path promotes removed 'self' rows
        # before deleting them so trg_guard_item_claim() allows replacing locked
        # claims (e.g. reviewing state or participant pressed Confirm Ticket).
        await conn.execute(
            """
            UPDATE public.item_claims
            SET source = 'host_assigned'
            WHERE session_id = $1
              AND item_id = $2
              AND source = 'self'
              AND participant_id = ANY($3::uuid[]);
            """,
            session_id,
            item_id,
            removed_ids,
        )
        await conn.execute(
            """
            DELETE FROM public.item_claims
            WHERE session_id = $1
              AND item_id = $2
              AND participant_id = ANY($3::uuid[]);
            """,
            session_id,
            item_id,
            removed_ids,
        )

    new_pids = [pid for pid in target_ids if pid not in existing_ids]
    if new_pids:
        await conn.execute(
            """
            INSERT INTO public.item_claims (
              session_id, item_id, participant_id, source
            )
            SELECT $1, $2, pid, 'host_assigned'
            FROM unnest($3::uuid[]) AS pid
            ON CONFLICT (item_id, participant_id) DO NOTHING;
            """,
            session_id,
            item_id,
            new_pids,
        )


async def insert_single_claim(
    conn: asyncpg.Connection,
    session_id: str,
    item_id: str,
    participant_id: str,
    source: str = "self",
) -> None:
    """Insert a single idempotent claim scoped to session_id."""
    await conn.execute(
        """
        INSERT INTO public.item_claims (
          session_id, item_id, participant_id, source
        ) VALUES ($1, $2, $3, $4::public.claim_source)
        ON CONFLICT (item_id, participant_id) DO NOTHING;
        """,
        session_id,
        item_id,
        participant_id,
        source,
    )


async def promote_participant_claims_to_host(
    conn: asyncpg.Connection,
    session_id: str,
    participant_ids: list[str],
) -> None:
    """Promote existing 'self' claims for the given participants to 'host_assigned'."""
    target_ids = list(dict.fromkeys(participant_ids))
    if not target_ids:
        return
    # SECURITY: Only the authorized Backend host-assignment path promotes
    # 'self' claims to 'host_assigned' so explicit host selections lock the
    # participant's route on their device.
    await conn.execute(
        """
        UPDATE public.item_claims
        SET source = 'host_assigned'
        WHERE session_id = $1
          AND source = 'self'
          AND participant_id = ANY($2::uuid[]);
        """,
        session_id,
        target_ids,
    )
