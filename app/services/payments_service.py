"""Service for payout hand-off details, settlement tracking, and UPI VPA encryption."""

from typing import Any, Literal

from app.core.config import settings
from app.core.database import get_db_connection
from app.core.errors import ConflictError, ForbiddenError, NotFoundError
from app.core.security.fle import compute_blind_index, get_envelope_encryptor
from app.repositories import (
    audit_repo,
    idempotency_repo,
    sessions_repo,
    settlements_repo,
    users_repo,
)
from app.schemas.payments import (
    PaymentIntentResponse,
    PayoutProfileResponse,
    PayoutProfileUpsertRequest,
    SettlementResponse,
)
from app.services.users_service import mask_phone_number

_MARK_PENDING_PREFS = frozenset({"pay_to_host", "pay_restaurant"})


def build_payment_reference(session_id: str) -> str:
    """Build deterministic short payment reference code matching Flutter client."""
    cleaned = session_id.replace("-", "").upper()
    return f"SPL-{cleaned[:6]}"


def _format_indian_upi_phone(phone_e164: str) -> str:
    """Strip +91 prefix for direct 10-digit pasting into UPI apps."""
    cleaned = phone_e164.strip()
    if cleaned.startswith("+91") and len(cleaned) == 13:
        return cleaned[3:]
    return cleaned


def mask_upi_id(upi_id: str) -> str:
    """Return a privacy-safe masked UPI VPA (e.g. pr••••@okaxis) for audit logs."""
    if "@" not in upi_id:
        return "••••"
    local, handle = upi_id.split("@", 1)
    if len(local) <= 2:
        masked_local = "••"
    else:
        masked_local = f"{local[:2]}{'•' * min(6, len(local) - 2)}"
    return f"{masked_local}@{handle}"


def _validate_settlement_for_intent(settlement: dict[str, Any] | None) -> int:
    """Validate settlement row is eligible for host payout detail retrieval."""
    if not settlement:
        raise NotFoundError("Settlement record not found.")
    if settlement["pay_status"] != "unpaid":
        raise ConflictError(
            f"Cannot fetch payout details for payment in '{settlement['pay_status']}' status.",
        )
    if settlement["pay_preference"] != "pay_to_host":
        raise ConflictError(
            "Host payout details are only available when 'pay_to_host' is selected.",
        )
    amount = settlement["final_amount_paise"]
    if amount is None or amount <= 0:
        raise ConflictError("No payable balance due.")
    return int(amount)


def _format_amount_paise(amount_paise: int) -> str:
    """MONEY: Format integer paise as exact two-decimal INR string without floats."""
    return f"{amount_paise // 100}.{amount_paise % 100:02d}"


def _determine_new_pay_status(action: str, current_status: str) -> str:
    """Determine new payment status based on host confirmation action."""
    if action == "confirm_paid":
        if current_status not in ("pending", "unpaid"):
            raise ConflictError(f"Cannot mark paid from '{current_status}'.")
        return "paid"
    if action == "reject_unpaid":
        if current_status != "pending":
            raise ConflictError("Only pending payments can be rejected back to unpaid.")
        return "unpaid"
    raise ConflictError("Invalid confirmation action.")


async def get_my_payout_profile(user_id: str) -> PayoutProfileResponse:
    """Retrieve the authenticated user's decrypted payout phone and UPI IDs."""
    encryptor = get_envelope_encryptor()
    aad = user_id.encode("utf-8")

    async with get_db_connection() as conn:
        user_row = await users_repo.get_user_profile(conn, user_id)
        upi_rows = await settlements_repo.list_active_payout_profiles(conn, user_id)

    phone_number: str | None = None
    masked_phone: str | None = None
    if user_row and user_row.get("phone_number_encrypted"):
        phone_number = await encryptor.decrypt(
            payload=bytes(user_row["phone_number_encrypted"]),
            associated_data=aad,
        )
        masked_phone = mask_phone_number(phone_number)

    upi_ids: list[str] = []
    for row in upi_rows:
        decrypted_vpa = await encryptor.decrypt(
            payload=bytes(row["upi_id_encrypted"]),
            associated_data=aad,
        )
        upi_ids.append(decrypted_vpa)

    return PayoutProfileResponse(
        phone_number=phone_number,
        masked_phone_number=masked_phone,
        upi_ids=upi_ids,
    )


async def save_payout_profile(
    user_id: str,
    data: PayoutProfileUpsertRequest,
    ip_address: str | None = None,
    trace_id: str | None = None,
) -> PayoutProfileResponse:
    """Atomically encrypt & persist UPI mobile number + 1..5 UPI IDs with audit trail."""
    encryptor = get_envelope_encryptor()
    aad = user_id.encode("utf-8")

    # SECURITY: FLE-encrypt Confidential phone number and every VPA bound to user_id AAD.
    phone_encrypted = await encryptor.encrypt(
        plaintext=data.phone_number,
        associated_data=aad,
    )
    phone_bidx = compute_blind_index(
        plaintext=data.phone_number,
        key=settings.fle_blind_index_key,
    )

    encrypted_entries: list[tuple[int, bytes, str]] = []
    for position, vpa in enumerate(data.upi_ids):
        upi_encrypted = await encryptor.encrypt(
            plaintext=vpa,
            associated_data=aad,
        )
        upi_bidx = compute_blind_index(
            plaintext=vpa,
            key=settings.fle_blind_index_key,
        )
        encrypted_entries.append((position, upi_encrypted, upi_bidx))

    async with get_db_connection() as conn, conn.transaction():
        prev_user = await users_repo.get_user_profile(conn, user_id)
        prev_upis = await settlements_repo.list_active_payout_profiles(conn, user_id)

        prev_masked_phone: str | None = None
        if prev_user and prev_user.get("phone_number_encrypted"):
            prev_phone = await encryptor.decrypt(
                payload=bytes(prev_user["phone_number_encrypted"]),
                associated_data=aad,
            )
            prev_masked_phone = mask_phone_number(prev_phone)

        prev_masked_upis: list[str] = []
        for row in prev_upis:
            prev_vpa = await encryptor.decrypt(
                payload=bytes(row["upi_id_encrypted"]),
                associated_data=aad,
            )
            prev_masked_upis.append(mask_upi_id(prev_vpa))

        await users_repo.upsert_user_phone(
            conn=conn,
            user_id=user_id,
            phone_encrypted=phone_encrypted,
            phone_bidx=phone_bidx,
        )
        # SECURITY: Do NOT auto-link placeholders on unverified payout phone edits.
        # Until verified phone-on-signup exists, placeholders are claimed only via
        # signed invite links.
        await settlements_repo.replace_payout_profiles(
            conn=conn,
            user_id=user_id,
            entries=encrypted_entries,
        )

        new_masked_phone = mask_phone_number(data.phone_number)
        new_masked_upis = [mask_upi_id(vpa) for vpa in data.upi_ids]

        # SECURITY: Audit log records masked identifiers only (Section 8.8 & 18.5).
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="payout_profile_updated",
            resource_type="payout_profile",
            resource_id=user_id,
            before_state={
                "masked_phone_number": prev_masked_phone,
                "masked_upi_ids": prev_masked_upis,
            },
            after_state={
                "masked_phone_number": new_masked_phone,
                "masked_upi_ids": new_masked_upis,
            },
            ip_address=ip_address,
            trace_id=trace_id,
        )

    return PayoutProfileResponse(
        phone_number=data.phone_number,
        masked_phone_number=mask_phone_number(data.phone_number),
        upi_ids=list(data.upi_ids),
    )


async def get_payment_intent(
    user_id: str,
    session_id: str,
) -> PaymentIntentResponse:
    """Return host's decrypted payout UPI IDs & mobile number (Section 11.2).

    NPCI blocks unverified P2P upi://pay deep links, so Flutter copies the
    selected identifier and launches the UPI app's home screen.
    """
    async with get_db_connection() as conn:
        session_row = await sessions_repo.get_session_by_id(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if session_row["status"] != "finalized":
            raise ConflictError(
                "Payment details are only available for finalized sessions.",
            )

        participant = await sessions_repo.get_participant(conn, session_id, user_id)
        if not participant:
            raise NotFoundError("Session not found.")

        if participant["role"] == "host":
            raise ConflictError(
                "Host already paid the restaurant; no payment details needed.",
            )

        participant_id = str(participant["id"])
        settlement = await settlements_repo.get_settlement(conn, participant_id)
        final_amount_paise = _validate_settlement_for_intent(settlement)

        # Fetch and decrypt the single payout method chosen for this session.
        # SECURITY: Bound to session_id:host_id AAD and never exposed outside this response.
        host_id = str(session_row["host_id"])
        session_method = await settlements_repo.get_session_payout_method(
            conn, session_id,
        )
        payout_method_type: Literal["upi_id", "upi_phone"] | None = None
        payout_method_value: str | None = None
        if session_method and session_method.get("value_encrypted"):
            encryptor = get_envelope_encryptor()
            decrypted_value = await encryptor.decrypt(
                payload=bytes(session_method["value_encrypted"]),
                associated_data=f"{session_id}:{host_id}".encode(),
            )
            method_type = str(session_method["method_type"])
            if method_type == "upi_phone":
                payout_method_type = "upi_phone"
                payout_method_value = _format_indian_upi_phone(decrypted_value)
            elif method_type == "upi_id":
                payout_method_type = "upi_id"
                payout_method_value = decrypted_value

        participants = await sessions_repo.list_participants(conn, session_id)
        host_participant = next((p for p in participants if p["role"] == "host"), None)
        host_name = (
            str(host_participant["display_name"]) if host_participant else "Host"
        )

        return PaymentIntentResponse(
            payout_method_type=payout_method_type,
            payout_method_value=payout_method_value,
            amount_paise=final_amount_paise,
            formatted_amount=_format_amount_paise(final_amount_paise),
            payee_name=host_name,
            reference_code=build_payment_reference(session_id),
        )


async def update_payment_preference(
    user_id: str,
    session_id: str,
    preference: str,
) -> SettlementResponse:
    """Participant updates their payment preference (pay_to_host, pay_restaurant, pay_later)."""
    async with get_db_connection() as conn, conn.transaction():
        # Global lock order: sessions -> participant_settlements (Section 8.7)
        session_row = await sessions_repo.lock_session_for_share(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if session_row["status"] != "finalized":
            raise ConflictError(
                "Payment preference can only be chosen after finalization.",
            )

        participant = await sessions_repo.get_participant(conn, session_id, user_id)
        if not participant:
            raise NotFoundError("Session not found.")

        participant_id = str(participant["id"])
        settlement = await settlements_repo.get_settlement_for_update(
            conn,
            participant_id,
        )
        if not settlement:
            raise NotFoundError("Settlement record not found.")

        if settlement["pay_status"] in ("pending", "paid"):
            raise ConflictError(
                f"Cannot change preference once payment is '{settlement['pay_status']}'.",
            )

        updated = await settlements_repo.update_pay_preference(
            conn, participant_id, preference,
        )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="payment_preference_updated",
            resource_type="settlement",
            resource_id=participant_id,
            after_state={"pay_preference": preference},
        )

        return SettlementResponse(
            participant_id=str(updated["participant_id"]),
            session_id=str(updated["session_id"]),
            final_amount_paise=updated["final_amount_paise"],
            pay_preference=updated["pay_preference"],
            pay_status=updated["pay_status"],
        )


async def _load_settlement_for_mark_pending(
    conn: Any,
    user_id: str,
    session_id: str,
) -> tuple[str, dict[str, Any]]:
    # Global lock order: sessions -> participant_settlements (Section 8.7)
    session_row = await sessions_repo.lock_session_for_share(conn, session_id)
    if not session_row:
        raise NotFoundError("Session not found.")
    if session_row["status"] != "finalized":
        raise ConflictError(
            "Payments can only be marked pending for finalized sessions.",
        )
    participant = await sessions_repo.get_participant(conn, session_id, user_id)
    if not participant:
        raise NotFoundError("Session not found.")
    participant_id = str(participant["id"])
    settlement = await settlements_repo.get_settlement_for_update(conn, participant_id)
    if not settlement:
        raise NotFoundError("Settlement record not found.")
    if settlement["pay_preference"] not in _MARK_PENDING_PREFS:
        raise ConflictError(
            "Choose 'pay_to_host' or 'pay_restaurant' before marking payment pending.",
        )
    if settlement["pay_status"] != "unpaid":
        raise ConflictError(f"Payment is already '{settlement['pay_status']}'.")
    return participant_id, settlement


async def mark_payment_pending(
    user_id: str,
    session_id: str,
    *,
    idempotency_key: str | None = None,
) -> SettlementResponse:
    """Participant marks: 'I have paid' (transitions unpaid -> pending)."""
    key = idempotency_repo.validate_idempotency_key(idempotency_key)
    endpoint = f"POST:/v1/sessions/{session_id}/payment-pending"
    req_hash = idempotency_repo.compute_request_hash({"session_id": session_id})

    async with get_db_connection() as conn, conn.transaction():
        if key is not None:
            replay = await idempotency_repo.get_idempotency_record(
                conn,
                user_id,
                key,
                endpoint,
            )
            if replay is not None:
                idempotency_repo.ensure_idempotency_hash_match(replay, req_hash)
                return SettlementResponse.model_validate(replay["response_body"])

        participant_id, settlement = await _load_settlement_for_mark_pending(
            conn,
            user_id,
            session_id,
        )
        updated = await settlements_repo.update_pay_status(
            conn, participant_id, "pending",
        )
        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action="payment_marked_pending",
            resource_type="settlement",
            resource_id=participant_id,
            after_state={
                "pay_preference": settlement["pay_preference"],
                "pay_status": "pending",
            },
        )
        response = SettlementResponse(
            participant_id=str(updated["participant_id"]),
            session_id=str(updated["session_id"]),
            final_amount_paise=updated["final_amount_paise"],
            pay_preference=updated["pay_preference"],
            pay_status=updated["pay_status"],
        )
        if key is not None:
            await idempotency_repo.save_idempotency_record(
                conn,
                actor_id=user_id,
                idempotency_key=key,
                endpoint=endpoint,
                request_hash=req_hash,
                status_code=200,
                response_body=response.model_dump(),
            )
        return response


async def confirm_payment(
    user_id: str,
    session_id: str,
    target_participant_id: str,
    action: str,
    *,
    idempotency_key: str | None = None,
) -> SettlementResponse:
    """Host action to confirm or reject receipt of funds (Section 3.6)."""
    key = idempotency_repo.validate_idempotency_key(idempotency_key)
    endpoint = f"POST:/v1/sessions/{session_id}/payment-confirm"
    req_hash = idempotency_repo.compute_request_hash(
        {
            "session_id": session_id,
            "target_participant_id": target_participant_id,
            "action": action,
        },
    )

    async with get_db_connection() as conn, conn.transaction():
        if key is not None:
            replay = await idempotency_repo.get_idempotency_record(
                conn,
                user_id,
                key,
                endpoint,
            )
            if replay is not None:
                idempotency_repo.ensure_idempotency_hash_match(replay, req_hash)
                return SettlementResponse.model_validate(replay["response_body"])

        # Global lock order: sessions -> participant_settlements (Section 8.7)
        session_row = await sessions_repo.lock_session_for_share(conn, session_id)
        if not session_row:
            raise NotFoundError("Session not found.")

        if str(session_row["host_id"]) != user_id:
            raise ForbiddenError("Only the host can confirm or reject payments.")

        if session_row["status"] != "finalized":
            raise ConflictError(
                "Payments can only be confirmed or rejected for finalized sessions.",
            )

        settlement = await settlements_repo.get_settlement_for_update(
            conn,
            target_participant_id,
        )
        # SECURITY: Prevent cross-session IDOR on target_participant_id.
        if not settlement or str(settlement["session_id"]) != session_id:
            raise NotFoundError("Settlement record not found.")

        new_status = _determine_new_pay_status(
            action=action,
            current_status=settlement["pay_status"],
        )

        updated = await settlements_repo.update_pay_status(
            conn, target_participant_id, new_status,
        )

        await audit_repo.record_audit_event(
            conn=conn,
            actor_id=user_id,
            action=f"payment_{action}",
            resource_type="settlement",
            resource_id=target_participant_id,
            before_state=settlement,
            after_state=updated,
        )

        response = SettlementResponse(
            participant_id=str(updated["participant_id"]),
            session_id=str(updated["session_id"]),
            final_amount_paise=updated["final_amount_paise"],
            pay_preference=updated["pay_preference"],
            pay_status=updated["pay_status"],
        )
        if key is not None:
            await idempotency_repo.save_idempotency_record(
                conn,
                actor_id=user_id,
                idempotency_key=key,
                endpoint=endpoint,
                request_hash=req_hash,
                status_code=200,
                response_body=response.model_dump(),
            )
        return response
