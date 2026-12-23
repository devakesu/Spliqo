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


async def bulk_insert_host_claims(
    conn: asyncpg.Connection,
    session_id: str,
    claims: list[tuple[str, str]],  # (item_id, participant_id)
) -> None:
    """Insert host-assigned claims during reviewing resolution."""
    if not claims:
        return
    for item_id, participant_id in claims:
        await conn.execute(
            """
            INSERT INTO public.item_claims (
              session_id, item_id, participant_id, source
            ) VALUES ($1, $2, $3, 'host_assigned')
            ON CONFLICT (item_id, participant_id) DO NOTHING;
            """,
            session_id,
            item_id,
            participant_id,
        )


async def replace_item_claims_host(
    conn: asyncpg.Connection,
    session_id: str,
    item_id: str,
    participant_ids: list[str],
) -> None:
    """Replace all claims on one session-scoped item with host_assigned claims."""
    await conn.execute(
        """
        DELETE FROM public.item_claims
        WHERE session_id = $1 AND item_id = $2;
        """,
        session_id,
        item_id,
    )
    seen: set[str] = set()
    for pid in participant_ids:
        if pid in seen:
            continue
        seen.add(pid)
        await conn.execute(
            """
            INSERT INTO public.item_claims (
              session_id, item_id, participant_id, source
            ) VALUES ($1, $2, $3, 'host_assigned')
            ON CONFLICT (item_id, participant_id) DO NOTHING;
            """,
            session_id,
            item_id,
            pid,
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
