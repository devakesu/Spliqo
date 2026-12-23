"""Service for invites, joining, leaving, and participant removal."""

import hashlib
import secrets
from datetime import UTC, datetime, timedelta
from typing import Any

from app.core.database import get_db_connection
from app.core.errors import ConflictError, ForbiddenError, NotFoundError
from app.repositories import audit_repo, invites_repo, sessions_repo
from app.schemas.participants import (
    CreateInviteResponse,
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


def _to_participant_response(row: dict[str, Any]) -> ParticipantResponse:
    completed_at = row.get("selection_completed_at")
    return ParticipantResponse(
        id=str(row["id"]),
        session_id=str(row["session_id"]),
        user_id=str(row["user_id"]),
        role=row["role"],
        display_name=row["display_name"],
        selection_completed_at=(
            completed_at.isoformat() if completed_at is not None else None
        ),
    )


async def create_invite(
    user_id: str,
    session_id: str,
    *,
    revoke_previous: bool = False,
) -> CreateInviteResponse:
    """Host action to generate a 256-bit cryptographic session invite token (Section 5.6)."""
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
            },
        )

        return CreateInviteResponse(
            invite_token=raw_token,
            session_id=session_id,
            expires_at=expires_at.isoformat(),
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

        return InvitePreviewResponse(
            session_title=str(session_row["title"]),
            session_status=status_value,
            already_joined=False,
        )


async def join_session(
    user_id: str,
    invite_token: str,
    display_name: str,
) -> ParticipantResponse:
    """Participant action to join an active session (or resume existing membership)."""
    token_hash = hashlib.sha256(invite_token.strip().encode("utf-8")).hexdigest()

    async with get_db_connection() as conn, conn.transaction():
        invite = await invites_repo.get_active_invite(conn, token_hash)
        if not invite:
            raise NotFoundError("Invite link is invalid, expired, or revoked.")

        session_id = str(invite["session_id"])

        # Global lock order: sessions -> session_participants (Section 8.7)
        session_row = await sessions_repo.lock_session_for_update(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        # Check existing membership first so re-scanning a QR resumes cleanly
        # even if the room already advanced to reviewing or finalized.
        existing = await sessions_repo.get_participant(conn, session_id, user_id)
        if existing:
            if session_row["status"] == "cancelled":
                raise ConflictError(
                    "This split was cancelled by the host.",
                    code="session_cancelled",
                )
            return _to_participant_response(existing)

        # New joiners are accepted strictly while session is active (Section 5.6).
        if session_row["status"] != "active":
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

        new_participant = await invites_repo.add_participant(
            conn=conn,
            session_id=session_id,
            user_id=user_id,
            display_name=display_name,
        )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="participant_joined",
            resource_type="session",
            resource_id=session_id,
            after_state={
                "participant_id": str(new_participant["id"]),
                "display_name": display_name,
            },
        )

        return _to_participant_response(new_participant)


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
            conn, session_id, participant_id,
        )
        deleted = await invites_repo.delete_participant(
            conn, session_id, participant_id,
        )
        if not deleted:
            raise NotFoundError("Participant not found.")

        next_status, auto_advanced = await _maybe_auto_advance_to_reviewing(
            conn, session_id,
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

        if session_row["status"] != "active":
            raise ConflictError(
                "Participants can only be removed while the split is active.",
                code="session_not_active",
            )

        target = await sessions_repo.get_participant_by_id(
            conn, session_id, target_participant_id,
        )
        if not target:
            raise NotFoundError("Participant not found.")

        if target["role"] == "host":
            raise ConflictError(
                "The host cannot be removed.",
                code="cannot_remove_host",
            )

        removed_claims = await invites_repo.count_participant_claims(
            conn, session_id, target_participant_id,
        )
        deleted = await invites_repo.delete_participant(
            conn, session_id, target_participant_id,
        )
        if not deleted:
            raise NotFoundError("Participant not found.")

        next_status, auto_advanced = await _maybe_auto_advance_to_reviewing(
            conn, session_id,
        )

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
