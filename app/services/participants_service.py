"""Service for invites, joining, leaving, and participant removal."""

import hashlib
import secrets
from datetime import UTC, datetime, timedelta
from typing import Any

from app.core.config import settings
from app.core.database import get_db_connection
from app.core.errors import ConflictError, ForbiddenError, NotFoundError
from app.core.security.fle import compute_blind_index
from app.repositories import (
    audit_repo,
    claims_repo,
    invites_repo,
    sessions_repo,
    users_repo,
)
from app.schemas.participants import (
    CreateInviteRequest,
    CreateInviteResponse,
    CreatePlaceholderParticipantItem,
    CreatePlaceholdersResponse,
    InvitePreviewResponse,
    LeaveSessionResponse,
    ParticipantResponse,
    RemoveParticipantResponse,
    RevokeInvitesResponse,
)

_MAX_PARTICIPANTS_PER_SESSION = 30


def _compute_invite_expiry(session_row: dict[str, Any]) -> datetime:
    """Cap invite expiry at 7 days or the parent session's expires_at, whichever is earlier."""
    default_expiry = datetime.now(UTC) + timedelta(days=7)
    session_expires = session_row.get("expires_at")
    if isinstance(session_expires, datetime):
        if session_expires.tzinfo is None:
            session_expires = session_expires.replace(tzinfo=UTC)
        return min(default_expiry, session_expires)
    return default_expiry


async def _maybe_auto_advance_to_reviewing(
    conn: Any,
    session_id: str,
) -> tuple[str, bool]:
    """Auto-advance active->reviewing only when >= 2 participants remain and all completed."""
    total, incomplete = await invites_repo.count_participants_progress(conn, session_id)
    if total > 1 and incomplete == 0:
        await sessions_repo.update_session_status(conn, session_id, "reviewing")
        return "reviewing", True
    return "active", False


def _to_participant_response(
    row: dict[str, Any],
    *,
    session_category: str = "food",
) -> ParticipantResponse:
    completed_at = row.get("selection_completed_at")
    accepted_at = row.get("accepted_at")
    raw_user_id = row.get("user_id")
    return ParticipantResponse(
        id=str(row["id"]),
        session_id=str(row["session_id"]),
        user_id=None if raw_user_id is None else str(raw_user_id),
        role=row["role"],
        display_name=row["display_name"],
        selection_completed_at=(
            completed_at.isoformat() if completed_at is not None else None
        ),
        accepted_at=(accepted_at.isoformat() if accepted_at is not None else None),
        is_placeholder=raw_user_id is None,
        session_category=session_category,
    )


async def _validate_invite_targets(
    conn: Any,
    session_id: str,
    session_category: str,
    target_item_id: str | None,
    target_participant_id: str | None,
) -> None:
    if (target_item_id is not None or target_participant_id is not None) and (
        session_category == "food"
    ):
        raise ConflictError(
            "Slot-specific invites are only supported for travel sessions.",
            code="invalid_category_operation",
        )
    if target_item_id is not None:
        items = await sessions_repo.get_session_items(conn, session_id)
        target_item = next(
            (i for i in items if str(i["id"]) == target_item_id),
            None,
        )
        if target_item is None:
            raise NotFoundError("Target ticket item not found in this session.")
        if str(target_item.get("item_kind")) == "shared_fee":
            raise ConflictError(
                "Cannot create a slot invite for a shared fee item.",
                code="invalid_item_kind",
            )
    if target_participant_id is not None:
        target_p = await sessions_repo.get_participant_by_id(
            conn,
            session_id,
            target_participant_id,
        )
        if not target_p:
            raise NotFoundError("Target participant not found in this session.")
        if target_p["role"] == "host":
            raise ConflictError("Cannot create a slot invite for the host.")


async def create_invite(
    user_id: str,
    session_id: str,
    *,
    revoke_previous: bool = False,
    request_data: CreateInviteRequest | None = None,
) -> CreateInviteResponse:
    """Host action to generate a 256-bit cryptographic session or slot invite token."""
    target_item_id = (
        str(request_data.target_item_id)
        if request_data and request_data.target_item_id is not None
        else None
    )
    target_participant_id = (
        str(request_data.target_participant_id)
        if request_data and request_data.target_participant_id is not None
        else None
    )
    max_uses = request_data.max_uses if request_data else None
    if max_uses is None and (target_item_id or target_participant_id):
        max_uses = 1

    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can generate invite links.")

        if session_row["status"] not in ("draft", "active"):
            raise ConflictError(
                f"Cannot generate invites for session in '{session_row['status']}' status.",
            )

        await _validate_invite_targets(
            conn,
            session_id,
            str(session_row.get("category") or "food"),
            target_item_id,
            target_participant_id,
        )

        if revoke_previous:
            revoked_count = await invites_repo.revoke_active_invites(conn, session_id)
            await audit_repo.record_audit_event(
                conn=conn,
                actor_id=user_id,
                action="invite_revoked",
                resource_type="session",
                resource_id=session_id,
                after_state={"revoked_count": revoked_count, "reason": "rotated"},
            )

        # SECURITY: 256-bit cryptographic token; only SHA-256 hash is persisted.
        raw_token = secrets.token_urlsafe(32)
        token_hash = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()
        expires_at = _compute_invite_expiry(session_row)

        await invites_repo.create_invite(
            conn=conn,
            session_id=session_id,
            token_hash=token_hash,
            created_by=user_id,
            expires_at=expires_at,
            target_item_id=target_item_id,
            target_participant_id=target_participant_id,
            max_uses=max_uses,
        )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="invite_created",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "token_hash": token_hash,
                "expires_at": expires_at.isoformat(),
                "revoked_previous": revoke_previous,
                "is_slot_invite": bool(target_item_id or target_participant_id),
            },
        )

        return CreateInviteResponse(
            invite_token=raw_token,
            session_id=session_id,
            expires_at=expires_at.isoformat(),
            target_item_id=target_item_id,
            target_participant_id=target_participant_id,
        )


async def _resolve_contact_participant(
    conn: Any,
    session_id: str,
    entry: CreatePlaceholderParticipantItem,
    current_count: int,
) -> tuple[dict[str, Any], bool, bool, int]:
    """Match contact phone against Spliqo users or existing placeholders via blind index.

    Returns (participant_row, matched_spliqo, was_existing, updated_participant_count).
    """
    phone_bidx = compute_blind_index(
        plaintext=entry.phone_number,
        key=settings.fle_blind_index_key,
    )
    matched_user = await users_repo.get_user_by_phone_bidx(conn, phone_bidx)
    if matched_user is not None:
        matched_user_id = str(matched_user["id"])
        existing = await sessions_repo.get_participant(
            conn,
            session_id,
            matched_user_id,
        )
        if existing is not None:
            return existing, True, True, current_count
        if current_count >= _MAX_PARTICIPANTS_PER_SESSION:
            raise ConflictError(
                f"Participant limit ({_MAX_PARTICIPANTS_PER_SESSION}) reached for this split.",
                code="participant_cap_reached",
            )
        row = await invites_repo.add_participant(
            conn=conn,
            session_id=session_id,
            user_id=matched_user_id,
            display_name=str(matched_user.get("display_name") or entry.display_name),
            accepted=False,
        )
        return row, True, False, current_count + 1

    # Deduplicate non-Spliqo contacts already saved as placeholders in this session.
    existing_placeholder = await invites_repo.get_placeholder_by_phone_bidx(
        conn,
        session_id,
        phone_bidx,
    )
    if existing_placeholder is not None:
        return existing_placeholder, False, True, current_count

    if current_count >= _MAX_PARTICIPANTS_PER_SESSION:
        raise ConflictError(
            f"Participant limit ({_MAX_PARTICIPANTS_PER_SESSION}) reached for this split.",
            code="participant_cap_reached",
        )
    row = await invites_repo.add_placeholder_participant(
        conn=conn,
        session_id=session_id,
        display_name=entry.display_name,
        phone_number_bidx=phone_bidx,
    )
    return row, False, False, current_count + 1


async def _assign_default_full_ride_claims(
    conn: Any,
    session_id: str,
    participant_id: str,
    *,
    source: str,
) -> None:
    """Attach default Full Ride claims across all leg items when participant has 0 claims."""
    items = await sessions_repo.get_session_items(conn, session_id)
    leg_ids = [str(i["id"]) for i in items if str(i.get("item_kind")) == "leg"]
    if not leg_ids:
        return
    claims_by_item = await claims_repo.get_claims_by_session(conn, session_id)
    has_existing = any(participant_id in pids for pids in claims_by_item.values())
    if has_existing:
        return
    await claims_repo.bulk_insert_claims(
        conn,
        session_id,
        [(leg_id, participant_id) for leg_id in leg_ids],
        source=source,
    )


async def _apply_default_ride_claims_for_contact(
    conn: Any,
    session_id: str,
    session_category: str,
    session_status: str,
    row: dict[str, Any],
    *,
    matched: bool,
    was_existing: bool,
) -> None:
    if session_category != "travel_ride" or was_existing:
        return
    if not matched:
        # C4: Unlinked placeholders are created with selection_completed_at = now(),
        # so assign default Full Ride legs as host_assigned without skipping them.
        await _assign_default_full_ride_claims(
            conn,
            session_id,
            str(row["id"]),
            source="host_assigned",
        )
        return
    # C4: Matched Spliqo users only receive 'self' claims once the session is active
    # (draft-added Spliqo users are seeded by activate_session to satisfy trg_guard_item_claim).
    if session_status != "active" or row.get("selection_completed_at") is not None:
        return
    await _assign_default_full_ride_claims(
        conn,
        session_id,
        str(row["id"]),
        source="self",
    )


async def _resolve_contact_batch(
    conn: Any,
    session_id: str,
    items: list[CreatePlaceholderParticipantItem],
    current_count: int,
    *,
    session_category: str = "food",
    session_status: str = "active",
) -> tuple[list[dict[str, Any]], int, int, int]:
    """Resolve a batch of contact entries, deduplicating within batch and session."""
    results: list[dict[str, Any]] = []
    seen_participant_ids: set[str] = set()
    seen_phone_bidx: set[str] = set()
    matched_count = 0
    placeholder_count = 0
    skipped_duplicate_count = 0

    for entry in items:
        phone_bidx = compute_blind_index(
            plaintext=entry.phone_number,
            key=settings.fle_blind_index_key,
        )
        if phone_bidx in seen_phone_bidx:
            skipped_duplicate_count += 1
            continue
        seen_phone_bidx.add(phone_bidx)

        row, matched, was_existing, current_count = await _resolve_contact_participant(
            conn,
            session_id,
            entry,
            current_count,
        )
        await _apply_default_ride_claims_for_contact(
            conn,
            session_id,
            session_category,
            session_status,
            row,
            matched=matched,
            was_existing=was_existing,
        )
        pid = str(row["id"])
        if pid not in seen_participant_ids:
            seen_participant_ids.add(pid)
            results.append(row)
        if was_existing:
            skipped_duplicate_count += 1
        elif matched:
            matched_count += 1
        else:
            placeholder_count += 1

    return results, matched_count, placeholder_count, skipped_duplicate_count


async def create_placeholders(
    user_id: str,
    session_id: str,
    items: list[CreatePlaceholderParticipantItem],
) -> CreatePlaceholdersResponse:
    """Host action to add contacts: links existing Spliqo users or saves blind-indexed placeholders."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")
        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can add participants.")
        if session_row["status"] not in ("draft", "active"):
            raise ConflictError(
                f"Cannot add participants in '{session_row['status']}' state.",
            )

        session_category = str(session_row.get("category") or "food")
        session_status = str(session_row["status"])
        current_count = await invites_repo.count_participants(conn, session_id)
        (
            results,
            matched_count,
            placeholder_count,
            skipped_duplicate_count,
        ) = await _resolve_contact_batch(
            conn,
            session_id,
            items,
            current_count,
            session_category=session_category,
            session_status=session_status,
        )

        # SECURITY: Audit counts only; never log phone numbers or blind indexes.
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="placeholder_participants_added",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "added_count": matched_count + placeholder_count,
                "matched_spliqo_count": matched_count,
                "placeholder_count": placeholder_count,
                "duplicate_skipped_count": skipped_duplicate_count,
            },
        )

        return CreatePlaceholdersResponse(
            session_id=session_id,
            participants=[
                _to_participant_response(r, session_category=session_category)
                for r in results
            ],
        )


async def revoke_invites(
    user_id: str,
    session_id: str,
) -> RevokeInvitesResponse:
    """Host action to revoke all active invite tokens for a session."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can revoke invite links.")

        revoked_count = await invites_repo.revoke_active_invites(conn, session_id)

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="invite_revoked",
            resource_type="session",
            resource_id=session_id,
            after_state={"revoked_count": revoked_count, "reason": "manual"},
        )

        return RevokeInvitesResponse(
            session_id=session_id,
            revoked_count=revoked_count,
        )


async def _load_slot_preview_details(
    conn: Any,
    session_id: str,
    invite: dict[str, Any],
) -> tuple[str | None, int | None, str | None]:
    """Load optional slot item and placeholder name metadata for invite preview."""
    slot_item_name: str | None = None
    slot_item_price_paise: int | None = None
    if invite.get("target_item_id") is not None:
        items = await sessions_repo.get_session_items(conn, session_id)
        match_item = next(
            (i for i in items if str(i["id"]) == str(invite["target_item_id"])),
            None,
        )
        if match_item:
            slot_item_name = str(match_item["name"])
            slot_item_price_paise = int(match_item["price_paise"])

    slot_participant_name: str | None = None
    if invite.get("target_participant_id") is not None:
        tp = await sessions_repo.get_participant_by_id(
            conn,
            session_id,
            str(invite["target_participant_id"]),
        )
        if tp:
            slot_participant_name = str(tp["display_name"])
    return slot_item_name, slot_item_price_paise, slot_participant_name


def _ensure_invite_slot_available(invite: dict[str, Any]) -> None:
    max_uses = invite.get("max_uses")
    use_count = int(invite.get("use_count") or 0)
    if max_uses is not None and use_count >= int(max_uses):
        raise ConflictError(
            "This ticket invite slot has already been claimed.",
            code="invite_slot_taken",
        )


async def preview_invite(
    user_id: str,
    invite_token: str,
) -> InvitePreviewResponse:
    """Validate an invite token without joining and return the session name."""
    # SECURITY: Only SHA-256 hash is queried; raw token is never persisted or logged.
    token_hash = hashlib.sha256(invite_token.strip().encode("utf-8")).hexdigest()

    async with get_db_connection() as conn:
        invite = await invites_repo.get_active_invite(conn, token_hash)
        if not invite:
            raise NotFoundError("Invite link is invalid, expired, or revoked.")

        session_id = str(invite["session_id"])
        session_row = await sessions_repo.get_session_by_id(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        status_value = str(session_row["status"])
        existing = await sessions_repo.get_participant(conn, session_id, user_id)
        if existing:
            if status_value == "cancelled":
                raise ConflictError(
                    "This split was cancelled by the host.",
                    code="session_cancelled",
                )
            return InvitePreviewResponse(
                session_title=str(session_row["title"]),
                session_status=status_value,
                already_joined=True,
                session_category=str(session_row.get("category") or "food"),
            )

        if status_value != "active":
            raise ConflictError(
                "This split is no longer accepting new participants.",
                code="session_not_active",
            )

        current_count = await invites_repo.count_participants(conn, session_id)
        if current_count >= _MAX_PARTICIPANTS_PER_SESSION:
            raise ConflictError(
                f"Participant limit ({_MAX_PARTICIPANTS_PER_SESSION}) reached for this split.",
                code="participant_cap_reached",
            )

        _ensure_invite_slot_available(invite)
        (
            slot_item_name,
            slot_item_price_paise,
            slot_participant_name,
        ) = await _load_slot_preview_details(conn, session_id, invite)

        return InvitePreviewResponse(
            session_title=str(session_row["title"]),
            session_status=status_value,
            already_joined=False,
            session_category=str(session_row.get("category") or "food"),
            slot_item_name=slot_item_name,
            slot_item_price_paise=slot_item_price_paise,
            slot_participant_name=slot_participant_name,
        )


async def _merge_existing_into_slot(
    conn: Any,
    session_id: str,
    existing: dict[str, Any],
    target_participant_id: str,
) -> dict[str, Any]:
    if existing.get("role") == "host":
        raise ConflictError(
            "The host cannot claim a participant invite slot.",
            code="host_cannot_claim_slot",
        )
    if existing.get("selection_completed_at") is not None:
        raise ConflictError(
            "Your selection is already locked for this split.",
            code="selection_already_completed",
        )
    target = await sessions_repo.get_participant_by_id(
        conn,
        session_id,
        target_participant_id,
    )
    if not target or target.get("user_id") is not None:
        raise ConflictError(
            "This invite slot has already been claimed.",
            code="invite_slot_taken",
        )
    await invites_repo.transfer_participant_claims(
        conn,
        session_id,
        target_participant_id,
        str(existing["id"]),
    )
    await invites_repo.delete_participant(conn, session_id, target_participant_id)
    return existing


async def _resolve_slot_participant(
    conn: Any,
    session_id: str,
    user_id: str,
    display_name: str,
    existing: dict[str, Any] | None,
    target_participant_id: str | None,
) -> dict[str, Any]:
    """Attach caller to target placeholder (or create/reuse participant row)."""
    if target_participant_id is not None:
        if existing is None:
            upgraded = await invites_repo.claim_placeholder_participant(
                conn,
                session_id,
                target_participant_id,
                user_id,
                display_name,
            )
            if upgraded is None:
                raise ConflictError(
                    "This invite slot has already been claimed.",
                    code="invite_slot_taken",
                )
            return upgraded
        if str(existing["id"]) != target_participant_id:
            return await _merge_existing_into_slot(
                conn,
                session_id,
                existing,
                target_participant_id,
            )

    if existing is not None:
        return existing

    current_count = await invites_repo.count_participants(conn, session_id)
    if current_count >= _MAX_PARTICIPANTS_PER_SESSION:
        raise ConflictError(
            f"Participant limit ({_MAX_PARTICIPANTS_PER_SESSION}) reached for this split.",
            code="participant_cap_reached",
        )
    return await invites_repo.add_participant(
        conn=conn,
        session_id=session_id,
        user_id=user_id,
        display_name=display_name,
    )


async def _attach_slot_item_claim(
    conn: Any,
    session_id: str,
    participant_id: str,
    target_item_id: str | None,
) -> None:
    if target_item_id is None:
        return
    items = await sessions_repo.get_session_items(conn, session_id)
    if any(str(i["id"]) == target_item_id for i in items):
        # SECURITY: Slot-specific invite links represent an explicit host
        # assignment, so participants cannot release them via self-unclaim.
        await claims_repo.insert_single_claim(
            conn,
            session_id,
            target_item_id,
            participant_id,
            source="host_assigned",
        )


async def _maybe_resync_transit_fees(
    conn: Any,
    session_row: dict[str, Any],
    session_id: str,
) -> None:
    if str(session_row.get("category") or "food") in (
        "travel_transit",
        "other_ticket",
    ):
        from app.services import sessions_service

        await sessions_service.sync_shared_fee_claims(conn, session_id)


async def _attach_join_claims(
    conn: Any,
    session_id: str,
    session_category: str,
    participant: dict[str, Any],
    target_item_id: str | None,
) -> None:
    participant_id = str(participant["id"])
    await _attach_slot_item_claim(
        conn=conn,
        session_id=session_id,
        participant_id=participant_id,
        target_item_id=target_item_id,
    )
    if (
        session_category in ("travel_transit", "other_ticket")
        and target_item_id is not None
    ):
        from app.services import sessions_service

        await sessions_service.sync_shared_fee_claims(conn, session_id)
    if (
        session_category == "travel_ride"
        and participant.get("selection_completed_at") is None
    ):
        await _assign_default_full_ride_claims(
            conn,
            session_id,
            participant_id,
            source="self",
        )


async def join_session(
    user_id: str,
    invite_token: str,
    display_name: str,
) -> ParticipantResponse:
    """Participant action to join an active session or claim a ticket slot invite."""
    token_hash = hashlib.sha256(invite_token.strip().encode("utf-8")).hexdigest()

    async with get_db_connection() as conn, conn.transaction():
        invite_lookup = await invites_repo.get_active_invite(conn, token_hash)
        if not invite_lookup:
            raise NotFoundError("Invite link is invalid, expired, or revoked.")

        session_id = str(invite_lookup["session_id"])

        # Global lock order: sessions -> session_invites -> session_participants (Section 8.7)
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        invite = await invites_repo.lock_active_invite(conn, token_hash)
        if not invite:
            raise NotFoundError("Invite link is invalid, expired, or revoked.")

        max_uses = invite.get("max_uses")
        use_count = int(invite.get("use_count") or 0)
        if max_uses is not None and use_count >= int(max_uses):
            raise ConflictError(
                "This ticket invite slot has already been claimed.",
                code="invite_slot_taken",
            )

        existing = await sessions_repo.get_participant(conn, session_id, user_id)
        target_item_id = (
            None
            if invite.get("target_item_id") is None
            else str(invite["target_item_id"])
        )
        target_participant_id = (
            None
            if invite.get("target_participant_id") is None
            else str(invite["target_participant_id"])
        )

        # Resume existing membership cleanly for generic links even after active.
        session_category = str(session_row.get("category") or "food")
        if existing and not target_item_id and not target_participant_id:
            if session_row["status"] == "cancelled":
                raise ConflictError(
                    "This split was cancelled by the host.",
                    code="session_cancelled",
                )
            return _to_participant_response(
                existing,
                session_category=session_category,
            )

        if session_row["status"] != "active":
            raise ConflictError(
                "This split is no longer accepting new participants.",
                code="session_not_active",
            )

        participant = await _resolve_slot_participant(
            conn=conn,
            session_id=session_id,
            user_id=user_id,
            display_name=display_name,
            existing=existing,
            target_participant_id=target_participant_id,
        )
        await _attach_join_claims(
            conn=conn,
            session_id=session_id,
            session_category=session_category,
            participant=participant,
            target_item_id=target_item_id,
        )
        await invites_repo.increment_invite_use_count(conn, str(invite["id"]))

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="participant_joined",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "participant_id": str(participant["id"]),
                "display_name": display_name,
                "is_slot_invite": bool(target_item_id or target_participant_id),
            },
        )

        return _to_participant_response(
            participant,
            session_category=session_category,
        )


async def accept_invitation(
    user_id: str,
    session_id: str,
) -> ParticipantResponse:
    """Participant action to confirm and accept a host-added split invitation."""
    async with get_db_connection() as conn, conn.transaction():
        # Global lock order: sessions -> session_participants (Section 8.7)
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        participant = await sessions_repo.get_participant(conn, session_id, user_id)
        if not participant:
            raise NotFoundError("Session not found.")

        if session_row["status"] == "cancelled":
            raise ConflictError(
                "This split was cancelled by the host.",
                code="session_cancelled",
            )

        already_accepted = participant.get("accepted_at") is not None
        updated = await invites_repo.accept_participant_invitation(
            conn,
            session_id,
            user_id,
        )
        if not updated:
            raise NotFoundError("Participant not found.")

        if not already_accepted:
            await audit_repo.record_audit_event(
                conn=conn,
                actor_id=user_id,
                action="participant_accepted",
                resource_type="session",
                resource_id=session_id,
                after_state={"participant_id": str(updated["id"])},
            )

        return _to_participant_response(
            updated,
            session_category=str(session_row.get("category") or "food"),
        )


async def leave_session(
    user_id: str,
    session_id: str,
) -> LeaveSessionResponse:
    """Non-host participant action to leave an active session and release their claims."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        participant = await sessions_repo.get_participant(conn, session_id, user_id)
        if not participant:
            raise NotFoundError("Session not found.")

        if participant["role"] == "host":
            raise ConflictError(
                "The host cannot leave an active split. Cancel the split instead.",
                code="host_cannot_leave",
            )

        if session_row["status"] != "active":
            raise ConflictError(
                "You can only leave while the split is active.",
                code="session_not_active",
            )

        participant_id = str(participant["id"])
        removed_claims = await invites_repo.count_participant_claims(
            conn,
            session_id,
            participant_id,
        )
        deleted = await invites_repo.delete_participant(
            conn,
            session_id,
            participant_id,
        )
        if not deleted:
            raise NotFoundError("Participant not found.")

        await _maybe_resync_transit_fees(conn, session_row, session_id)

        next_status, auto_advanced = await _maybe_auto_advance_to_reviewing(
            conn,
            session_id,
        )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="participant_left",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "participant_id": participant_id,
                "removed_claims_count": removed_claims,
                "auto_advanced_to_reviewing": auto_advanced,
            },
        )

        return LeaveSessionResponse(
            session_id=session_id,
            status="left",
            session_status=next_status,
            removed_claims_count=removed_claims,
        )


async def remove_participant(
    user_id: str,
    session_id: str,
    target_participant_id: str,
) -> RemoveParticipantResponse:
    """Host action to remove a non-host participant during an active session."""
    async with get_db_connection() as conn, conn.transaction():
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can remove participants.")

        if session_row["status"] not in ("draft", "active"):
            raise ConflictError(
                "Participants can only be removed while the split is draft or active.",
                code="session_not_active",
            )

        target = await sessions_repo.get_participant_by_id(
            conn,
            session_id,
            target_participant_id,
        )
        if not target:
            raise NotFoundError("Participant not found.")

        if target["role"] == "host":
            raise ConflictError(
                "The host cannot be removed.",
                code="cannot_remove_host",
            )

        removed_claims = await invites_repo.count_participant_claims(
            conn,
            session_id,
            target_participant_id,
        )
        deleted = await invites_repo.delete_participant(
            conn,
            session_id,
            target_participant_id,
        )
        if not deleted:
            raise NotFoundError("Participant not found.")

        await _maybe_resync_transit_fees(conn, session_row, session_id)

        if session_row["status"] == "active":
            next_status, auto_advanced = await _maybe_auto_advance_to_reviewing(
                conn,
                session_id,
            )
        else:
            next_status, auto_advanced = str(session_row["status"]), False

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="participant_removed",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "removed_participant_id": target_participant_id,
                "removed_claims_count": removed_claims,
                "auto_advanced_to_reviewing": auto_advanced,
            },
        )

        return RemoveParticipantResponse(
            session_id=session_id,
            removed_participant_id=target_participant_id,
            session_status=next_status,
            removed_claims_count=removed_claims,
        )
