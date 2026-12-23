"""Pydantic schemas for participants and invites."""

import re
from typing import Any

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.schemas.sessions import normalize_clean_text

_CONTROL_CHARS_RE = re.compile(r"[\x00-\x1f\x7f]")


def _validate_invite_token_value(v: str) -> str:
    cleaned = v.strip()
    if _CONTROL_CHARS_RE.search(cleaned):
        raise ValueError("Invite token must not contain control characters.")
    if len(cleaned) < 16 or len(cleaned) > 128:
        raise ValueError("Invite token length is invalid.")
    return cleaned


class CreateInviteRequest(BaseModel):
    """Optional request body for minting a new session invite token."""

    model_config = ConfigDict(extra="forbid")

    revoke_previous: bool = False


class CreateInviteResponse(BaseModel):
    """Response DTO containing a newly generated session invite token."""

    invite_token: str
    session_id: str
    expires_at: str

    @field_validator("session_id", mode="before")
    @classmethod
    def stringify_uuid(cls, v: Any) -> str:
        return str(v)


class RevokeInvitesResponse(BaseModel):
    """Response DTO returned after revoking active invite tokens."""

    session_id: str
    revoked_count: int


class InvitePreviewRequest(BaseModel):
    """Request payload to validate an invite token and preview the session name."""

    model_config = ConfigDict(extra="forbid")

    invite_token: str = Field(..., min_length=16, max_length=128)

    @field_validator("invite_token")
    @classmethod
    def validate_invite_token(cls, v: str) -> str:
        return _validate_invite_token_value(v)


class InvitePreviewResponse(BaseModel):
    """Minimal session preview returned for a valid, joinable invite token."""

    session_title: str
    session_status: str
    already_joined: bool


class JoinSessionRequest(BaseModel):
    """Request payload to join a session using a 256-bit invite token."""

    model_config = ConfigDict(extra="forbid")

    invite_token: str = Field(..., min_length=16, max_length=128)
    display_name: str = Field(..., min_length=1, max_length=40)

    @field_validator("invite_token")
    @classmethod
    def validate_invite_token(cls, v: str) -> str:
        return _validate_invite_token_value(v)

    @field_validator("display_name")
    @classmethod
    def clean_display_name(cls, v: str) -> str:
        return normalize_clean_text(v)


class ParticipantResponse(BaseModel):
    """Response DTO for session participant."""

    id: str
    session_id: str
    user_id: str
    role: str
    display_name: str
    selection_completed_at: str | None

    @field_validator("id", "session_id", "user_id", mode="before")
    @classmethod
    def stringify_uuid(cls, v: Any) -> str:
        return str(v)


class LeaveSessionResponse(BaseModel):
    """Response DTO when a non-host participant leaves an active session."""

    session_id: str
    status: str
    session_status: str
    removed_claims_count: int


class RemoveParticipantResponse(BaseModel):
    """Response DTO when the host removes a participant from an active session."""

    session_id: str
    removed_participant_id: str
    session_status: str
    removed_claims_count: int
