import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/validation/auth_validators.dart';
import 'package:spliqo/domain/models/payout_profile.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:uuid/uuid.dart';

/// State for loading and saving the user's payout phone number and multi-UPI IDs.
@immutable
class PayoutProfileState {
  const new({
    this.profile,
    this.isLoading = false,
    this.isSaving = false,
    this.errorMessage,
  });

  final PayoutProfileModel? profile;
  final bool isLoading;
  final bool isSaving;
  final String? errorMessage;

  PayoutProfileState copyWith({
    PayoutProfileModel? profile,
    bool? isLoading,
    bool? isSaving,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PayoutProfileState(
      profile: profile ?? this.profile,
      isLoading: isLoading ?? this.isLoading,
      isSaving: isSaving ?? this.isSaving,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages fetching and saving the user's payout profile via FastAPI Backend.
class PayoutProfileNotifier extends Notifier<PayoutProfileState> {
  static const Uuid _uuid = Uuid();
  int _requestEpoch = 0;

  @override
  PayoutProfileState build() {
    // SECURITY: Key decrypted payout profile (phone + UPI IDs) to the
    // authenticated user ID so sign-out or account switches wipe RAM state.
    ref.watch(authNotifierProvider.select((s) => s.user?.id));
    _requestEpoch++;
    return const PayoutProfileState();
  }

  /// Loads the authenticated user's saved payout profile from the backend.
  Future<PayoutProfileModel?> loadProfile() async {
    final epoch = _requestEpoch;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final repo = ref.read(paymentRepositoryProvider);
      final profile = await repo.getPayoutProfile();
      if (epoch != _requestEpoch) {
        return null;
      }
      state = state.copyWith(profile: profile, isLoading: false);
      return profile;
    } on Failure catch (f) {
      if (epoch != _requestEpoch) {
        return null;
      }
      state = state.copyWith(isLoading: false, errorMessage: f.message);
      return null;
    } on Object {
      if (epoch != _requestEpoch) {
        return null;
      }
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not load payout details.',
      );
      return null;
    }
  }

  /// Persists the user's 10-digit UPI mobile number and 1..5 UPI IDs securely.
  Future<PayoutProfileModel?> saveProfile({
    required String phoneNumber,
    required List<String> upiIds,
  }) async {
    if (state.isSaving) {
      return null;
    }
    final epoch = _requestEpoch;
    state = state.copyWith(isSaving: true, clearError: true);
    try {
      final repo = ref.read(paymentRepositoryProvider);
      final normalizedPhone = AuthValidators.normalizePhoneE164(phoneNumber);
      final normalizedUpis = upiIds
          .map((id) => id.trim().toLowerCase())
          .toList(growable: false);
      final updated = await repo.savePayoutProfile(
        phoneNumber: normalizedPhone,
        upiIds: normalizedUpis,
        idempotencyKey: _uuid.v4(),
      );
      if (epoch != _requestEpoch) {
        return null;
      }
      state = state.copyWith(profile: updated, isSaving: false);
      return updated;
    } on Failure catch (f) {
      if (epoch != _requestEpoch) {
        return null;
      }
      state = state.copyWith(isSaving: false, errorMessage: f.message);
      return null;
    } on Object {
      if (epoch != _requestEpoch) {
        return null;
      }
      state = state.copyWith(
        isSaving: false,
        errorMessage: 'Could not save payout details.',
      );
      return null;
    }
  }
}

final NotifierProvider<PayoutProfileNotifier, PayoutProfileState>
payoutProfileProvider =
    NotifierProvider<PayoutProfileNotifier, PayoutProfileState>(
      PayoutProfileNotifier.new,
    );

/// Coordinates unsaved-changes exit prompts across tab switches and back navigation.
class ProfileUnsavedGuard extends ChangeNotifier {
  bool _hasUnsavedChanges = false;
  Future<bool> Function()? confirmLeaveCallback;

  bool get hasUnsavedChanges => _hasUnsavedChanges;

  void updateDirty({required bool isDirty}) {
    if (_hasUnsavedChanges != isDirty) {
      _hasUnsavedChanges = isDirty;
      notifyListeners();
    }
  }

  void detachGuard(Future<bool> Function() callback) {
    if (confirmLeaveCallback == callback) {
      confirmLeaveCallback = null;
    }
  }

  Future<bool> confirmLeave() async {
    if (!_hasUnsavedChanges) {
      return true;
    }
    final callback = confirmLeaveCallback;
    if (callback == null) {
      return true;
    }
    return await callback();
  }
}

final Provider<ProfileUnsavedGuard> profileUnsavedGuardProvider =
    Provider<ProfileUnsavedGuard>((ref) {
      final guard = ProfileUnsavedGuard();
      ref.onDispose(guard.dispose);
      return guard;
    });
