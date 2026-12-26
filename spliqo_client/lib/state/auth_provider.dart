import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/app_logger.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/validation/auth_validators.dart';
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:spliqo/data/repositories/auth_repository.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supa;

/// Identifies which email verification step the OTP flow is currently executing.
enum OtpFlowKind { signupEmail, loginEmail, passwordRecovery }

/// Captures context for an active Email OTP verification flow.
@immutable
class PendingOtpContext {
  const new({
    required this.kind,
    required this.email,
    this.displayName,
    this.pendingPhoneToSync,
    this.pendingUpiToSync,
  });

  final OtpFlowKind kind;
  final String email;
  final String? displayName;
  final String? pendingPhoneToSync;
  final String? pendingUpiToSync;
}

/// Authenticated user identity representation for Spliqo.
@immutable
class UserModel {
  const new({
    required this.id,
    required this.displayName,
    this.email,
    this.maskedPhone,
    this.emailVerified = false,
    this.hasPhoneNumber = false,
  });

  final String id;
  final String displayName;
  final String? email;
  final String? maskedPhone;
  final bool emailVerified;
  final bool hasPhoneNumber;

  UserModel copyWith({
    String? id,
    String? displayName,
    String? email,
    String? maskedPhone,
    bool? emailVerified,
    bool? hasPhoneNumber,
  }) {
    return UserModel(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      email: email ?? this.email,
      maskedPhone: maskedPhone ?? this.maskedPhone,
      emailVerified: emailVerified ?? this.emailVerified,
      hasPhoneNumber: hasPhoneNumber ?? this.hasPhoneNumber,
    );
  }
}

/// Authentication & user identity state.
@immutable
class AppAuthState {
  const new({
    this.user,
    this.authToken,
    this.isInitializing = false,
    this.isLoading = false,
    this.needsProfileCompletion = false,
    this.needsPasswordReset = false,
    this.errorMessage,
    this.deepLinkErrorMessage,
    this.pendingOtp,
  });

  final UserModel? user;
  final String? authToken;
  final bool isInitializing;
  final bool isLoading;
  final bool needsProfileCompletion;
  final bool needsPasswordReset;
  final String? errorMessage;
  final String? deepLinkErrorMessage;
  final PendingOtpContext? pendingOtp;

  bool get isAuthenticated =>
      user != null && authToken != null && authToken!.isNotEmpty;
  bool get hasDisplayName => user?.displayName.trim().isNotEmpty == true;

  AppAuthState copyWith({
    UserModel? user,
    String? authToken,
    bool? isInitializing,
    bool? isLoading,
    bool? needsProfileCompletion,
    bool? needsPasswordReset,
    String? errorMessage,
    String? deepLinkErrorMessage,
    PendingOtpContext? pendingOtp,
    bool clearUser = false,
    bool clearPendingOtp = false,
    bool clearError = false,
    bool clearDeepLinkError = false,
  }) {
    return AppAuthState(
      user: clearUser ? null : (user ?? this.user),
      authToken: clearUser ? null : (authToken ?? this.authToken),
      isInitializing: isInitializing ?? this.isInitializing,
      isLoading: isLoading ?? this.isLoading,
      needsProfileCompletion:
          !clearUser && (needsProfileCompletion ?? this.needsProfileCompletion),
      needsPasswordReset:
          !clearUser && (needsPasswordReset ?? this.needsPasswordReset),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      deepLinkErrorMessage: clearDeepLinkError
          ? null
          : (deepLinkErrorMessage ?? this.deepLinkErrorMessage),
      pendingOtp: clearPendingOtp ? null : (pendingOtp ?? this.pendingOtp),
    );
  }
}

/// Provider for [AuthRepository].
final Provider<AuthRepository> authRepositoryProvider =
    Provider<AuthRepository>((ref) {
      return AuthRepository(
        supabase: ref.watch(supabaseClientProvider),
        apiClient: ref.watch(apiClientProvider),
      );
    });

/// Listenable bridge allowing GoRouter to refresh redirects on auth state changes.
class AuthRouterRefreshNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

final Provider<AuthRouterRefreshNotifier> authRouterRefreshProvider =
    Provider<AuthRouterRefreshNotifier>((ref) {
      final notifier = AuthRouterRefreshNotifier();
      ref
        ..listen<AppAuthState>(authNotifierProvider, (prev, next) {
          final nextUserId = next.isAuthenticated ? next.user?.id : null;
          final prevUserId = prev?.isAuthenticated == true
              ? prev?.user?.id
              : null;
          if (nextUserId != prevUserId) {
            AppLogger.setUser(nextUserId);
          }
          if (prev?.isAuthenticated != next.isAuthenticated ||
              prev?.isInitializing != next.isInitializing ||
              prev?.needsProfileCompletion != next.needsProfileCompletion ||
              prev?.needsPasswordReset != next.needsPasswordReset) {
            notifier.notify();
          }
        })
        ..onDispose(notifier.dispose);
      return notifier;
    });

/// Strictly authenticated auth state notifier backed by Supabase Auth + KeyStore.
class AuthNotifier extends Notifier<AppAuthState> {
  Future<void>? _initFuture;
  StreamSubscription<supa.AuthState>? _authSubscription;
  String? _lastHandledDeepLink;

  SecureStorageService get _secureStorage =>
      ref.read(secureStorageServiceProvider);
  AuthRepository get _authRepository => ref.read(authRepositoryProvider);

  @override
  AppAuthState build() {
    unawaited(_authSubscription?.cancel());
    _authSubscription = _authRepository.onAuthStateChange.listen((event) {
      unawaited(_handleSupabaseAuthEvent(event));
    }, onError: _handleSupabaseAuthError);
    ref.onDispose(() {
      unawaited(_authSubscription?.cancel());
    });

    unawaited(initAuth());
    return const AppAuthState(isInitializing: true);
  }

  void _handleSupabaseAuthError(Object error, StackTrace stackTrace) {
    if (!ref.mounted) {
      return;
    }
    if (error is supa.AuthRetryableFetchException) {
      // Ignore transient offline token-refresh failures while already signed in.
      if (state.isAuthenticated) {
        return;
      }
      state = state.copyWith(
        isLoading: false,
        deepLinkErrorMessage: _authRepository.mapAuthException(error).message,
      );
      return;
    }

    if (error is supa.AuthException) {
      state = state.copyWith(
        isLoading: false,
        deepLinkErrorMessage: _authRepository.mapAuthException(error).message,
      );
      return;
    }

    AppLogger.recordError(error, stackTrace, context: 'auth_stream_error');
    state = state.copyWith(
      isLoading: false,
      deepLinkErrorMessage: 'Authentication failed. Please try again.',
    );
  }

  Future<void> handleAuthDeepLink(Uri uri) async {
    final uriKey = uri.toString();
    if (_lastHandledDeepLink == uriKey) {
      return;
    }
    _lastHandledDeepLink = uriKey;

    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearDeepLinkError: true,
    );
    try {
      await _authRepository.handleAuthDeepLink(uri);
      if (!ref.mounted) {
        return;
      }
      // Session events (signedIn / passwordRecovery) arrive via onAuthStateChange.
      if (state.isLoading) {
        state = state.copyWith(isLoading: false);
      }
    } on Failure catch (f) {
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(isLoading: false, deepLinkErrorMessage: f.message);
    } on Object catch (e, st) {
      if (!ref.mounted) {
        return;
      }
      AppLogger.recordError(e, st, context: 'auth_deep_link');
      state = state.copyWith(
        isLoading: false,
        deepLinkErrorMessage: 'Could not verify email link. Please try again.',
      );
    }
  }

  Future<void> _handleSupabaseAuthEvent(supa.AuthState authEvent) async {
    if (!ref.mounted) {
      return;
    }
    final session = authEvent.session;
    if (authEvent.event == supa.AuthChangeEvent.signedOut || session == null) {
      if (state.isAuthenticated) {
        await _secureStorage.clearAll();
        if (!ref.mounted) {
          return;
        }
        state = const AppAuthState();
      }
      return;
    }

    if (authEvent.event == supa.AuthChangeEvent.passwordRecovery) {
      await _applySupabaseSession(
        session,
        needsPasswordReset: true,
        pendingOtp: PendingOtpContext(
          kind: OtpFlowKind.passwordRecovery,
          email: session.user.email ?? '',
        ),
      );
      return;
    }

    if (authEvent.event == supa.AuthChangeEvent.signedIn ||
        authEvent.event == supa.AuthChangeEvent.tokenRefreshed ||
        authEvent.event == supa.AuthChangeEvent.userUpdated) {
      await _applySupabaseSession(session);
    }
  }

  Future<void> initAuth() {
    return _initFuture ??= _performInitAuth();
  }

  Future<void> _performInitAuth() async {
    try {
      final session = _authRepository.currentSession;
      if (session != null && !session.isExpired) {
        await _applySupabaseSession(session);
        return;
      }

      final savedUserId = await _secureStorage.getUserId();
      final savedToken = await _secureStorage.getAuthToken();
      final savedName = await _secureStorage.getUserDisplayName();
      if (savedUserId != null &&
          savedToken != null &&
          savedToken.isNotEmpty &&
          savedToken != 'dev-local-offline-token') {
        final alreadyConfirmed = await _secureStorage.isProfileSetupConfirmed(
          savedUserId,
        );
        final pendingUserId = await _secureStorage
            .getPendingProfileSetupUserId();
        if (!ref.mounted) {
          return;
        }
        state = AppAuthState(
          user: UserModel(id: savedUserId, displayName: savedName ?? ''),
          authToken: savedToken,
          needsProfileCompletion:
              !alreadyConfirmed && pendingUserId == savedUserId,
        );
        return;
      }

      if (savedToken == 'dev-local-offline-token') {
        await _secureStorage.clearAll();
      }

      if (!ref.mounted) {
        return;
      }
      state = const AppAuthState();
    } on Object catch (e, st) {
      if (!ref.mounted) {
        return;
      }
      AppLogger.recordError(e, st, context: 'auth_init');
      state = const AppAuthState(
        errorMessage: 'Could not restore your session. Please sign in again.',
      );
    }
  }

  Future<void> _applySupabaseSession(
    supa.Session session, {
    String? preferredDisplayName,
    String? phoneE164ToSync,
    String? upiIdToSync,
    bool? needsProfileCompletion,
    bool? needsPasswordReset,
    PendingOtpContext? pendingOtp,
  }) async {
    final supaUser = session.user;
    final savedName = await _secureStorage.getUserDisplayName();
    final meta = supaUser.userMetadata ?? const <String, dynamic>{};
    final metaName =
        (meta['display_name'] ?? meta['full_name'] ?? meta['name'] ?? '')
            .toString();

    final resolvedName = AuthValidators.normalizeDisplayName(
      preferredDisplayName ??
          (metaName.isNotEmpty ? metaName : (savedName ?? '')),
    );

    await _secureStorage.saveUserId(supaUser.id);
    await _secureStorage.saveAuthToken(session.accessToken);
    if (resolvedName.isNotEmpty) {
      await _secureStorage.saveUserDisplayName(resolvedName);
    }

    final alreadyConfirmed = await _secureStorage.isProfileSetupConfirmed(
      supaUser.id,
    );
    final pendingUserId = await _secureStorage.getPendingProfileSetupUserId();

    var effectiveNeedsCompletion = false;
    if (!alreadyConfirmed) {
      if (pendingUserId == supaUser.id) {
        effectiveNeedsCompletion = true;
      } else if (needsProfileCompletion == true) {
        effectiveNeedsCompletion = true;
        await _secureStorage.setPendingProfileSetupUserId(supaUser.id);
      }
    }

    if (!ref.mounted) {
      return;
    }
    state = state.copyWith(
      user: UserModel(
        id: supaUser.id,
        displayName: resolvedName.isNotEmpty ? resolvedName : 'Spliqo User',
        email: supaUser.email,
        maskedPhone: state.user?.maskedPhone,
        emailVerified: supaUser.emailConfirmedAt != null,
        hasPhoneNumber: state.user?.hasPhoneNumber ?? false,
      ),
      authToken: session.accessToken,
      isInitializing: false,
      isLoading: false,
      needsProfileCompletion: effectiveNeedsCompletion,
      needsPasswordReset: needsPasswordReset,
      pendingOtp: pendingOtp,
      clearError: true,
    );

    if (effectiveNeedsCompletion) {
      return;
    }

    // Authoritative profile resolution:
    // - If explicit displayName or phone was passed (signup/onboarding), sync to FastAPI.
    // - Otherwise fetch existing backend profile first so stale Supabase Auth
    //   user_metadata (e.g. from Google Sign-In) never overwrites a saved username.
    if (preferredDisplayName != null || phoneE164ToSync != null) {
      final profile = await _authRepository.syncUserProfile(
        displayName: resolvedName.isNotEmpty ? resolvedName : 'Spliqo User',
        phoneNumber: phoneE164ToSync,
      );
      if (!ref.mounted) {
        return;
      }
      if (profile != null && state.user != null) {
        final syncedName = AuthValidators.normalizeDisplayName(
          (profile['display_name'] as String?) ?? '',
        );
        if (syncedName.isNotEmpty) {
          await _secureStorage.saveUserDisplayName(syncedName);
          if (!ref.mounted) {
            return;
          }
        }
        state = state.copyWith(
          user: state.user!.copyWith(
            displayName: syncedName.isNotEmpty
                ? syncedName
                : state.user!.displayName,
            hasPhoneNumber:
                (profile['has_phone_number'] as bool?) ??
                state.user!.hasPhoneNumber,
            maskedPhone:
                (profile['masked_phone_number'] as String?) ??
                state.user!.maskedPhone,
          ),
        );
      }
    } else {
      final result = await _authRepository.fetchUserProfileDetailed();
      if (!ref.mounted) {
        return;
      }
      final existing = result.profile;
      if (existing != null && state.user != null) {
        final backendName = AuthValidators.normalizeDisplayName(
          (existing['display_name'] as String?) ?? '',
        );
        if (backendName.isNotEmpty) {
          await _secureStorage.saveUserDisplayName(backendName);
          if (!ref.mounted) {
            return;
          }
        }
        state = state.copyWith(
          user: state.user!.copyWith(
            displayName: backendName.isNotEmpty
                ? backendName
                : state.user!.displayName,
            hasPhoneNumber:
                (existing['has_phone_number'] as bool?) ??
                state.user!.hasPhoneNumber,
            maskedPhone:
                (existing['masked_phone_number'] as String?) ??
                state.user!.maskedPhone,
          ),
        );
      } else if (result.notFound && resolvedName.isNotEmpty) {
        final created = await _authRepository.syncUserProfile(
          displayName: resolvedName,
        );
        if (!ref.mounted) {
          return;
        }
        if (created != null && state.user != null) {
          final createdName = AuthValidators.normalizeDisplayName(
            (created['display_name'] as String?) ?? '',
          );
          if (createdName.isNotEmpty) {
            await _secureStorage.saveUserDisplayName(createdName);
            if (!ref.mounted) {
              return;
            }
          }
          state = state.copyWith(
            user: state.user!.copyWith(
              displayName: createdName.isNotEmpty
                  ? createdName
                  : state.user!.displayName,
              hasPhoneNumber:
                  (created['has_phone_number'] as bool?) ??
                  state.user!.hasPhoneNumber,
              maskedPhone:
                  (created['masked_phone_number'] as String?) ??
                  state.user!.maskedPhone,
            ),
          );
        }
      }
    }

    // Store optional payout UPI ID in KeyStore + Backend FLE
    if (upiIdToSync != null && upiIdToSync.trim().isNotEmpty) {
      final cleanUpi = upiIdToSync.trim();
      await _secureStorage.saveHostPayoutUpi(cleanUpi);
      await _authRepository.savePayoutUpi(upiId: cleanUpi);
    }
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
    }
  }

  void clearDeepLinkError() {
    if (state.deepLinkErrorMessage != null) {
      state = state.copyWith(clearDeepLinkError: true);
    }
  }

  /// Signs in with Email + Password.
  Future<bool> signInWithPassword({
    required String email,
    required String password,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final normalizedEmail = AuthValidators.normalizeEmail(email);
      final res = await _authRepository.signInWithPassword(
        email: normalizedEmail,
        password: password,
      );
      final session = res.session;
      if (session != null) {
        await _applySupabaseSession(session);
        return true;
      }

      state = state.copyWith(
        isLoading: false,
        pendingOtp: PendingOtpContext(
          kind: OtpFlowKind.signupEmail,
          email: normalizedEmail,
        ),
      );
      return false;
    } on Failure catch (f) {
      if (f.code == 'email_not_confirmed') {
        final normalizedEmail = AuthValidators.normalizeEmail(email);
        state = state.copyWith(
          isLoading: false,
          errorMessage: f.message,
          pendingOtp: PendingOtpContext(
            kind: OtpFlowKind.signupEmail,
            email: normalizedEmail,
          ),
        );
        return false;
      }
      state = state.copyWith(isLoading: false, errorMessage: f.message);
      return false;
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'auth_sign_in_email');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Sign in failed. Please try again.',
      );
      return false;
    }
  }

  /// Registers a new user with display_name, email, and password.
  /// Payment mobile & UPI are collected later after sign-up.
  Future<bool> signUpWithEmail({
    required String displayName,
    required String email,
    required String password,
    String? phone,
    String? upiId,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final cleanName = AuthValidators.normalizeDisplayName(displayName);
      final cleanEmail = AuthValidators.normalizeEmail(email);
      final cleanPhone = phone != null
          ? AuthValidators.normalizePhoneE164(phone)
          : '';
      final cleanUpi = upiId?.trim();

      final res = await _authRepository.signUpWithEmail(
        displayName: cleanName,
        email: cleanEmail,
        password: password,
      );

      final session = res.session;
      if (session != null) {
        await _applySupabaseSession(
          session,
          preferredDisplayName: cleanName,
          phoneE164ToSync: cleanPhone.isNotEmpty ? cleanPhone : null,
          upiIdToSync: (cleanUpi != null && cleanUpi.isNotEmpty)
              ? cleanUpi
              : null,
        );
        return true;
      }

      state = state.copyWith(
        isLoading: false,
        pendingOtp: PendingOtpContext(
          kind: OtpFlowKind.signupEmail,
          email: cleanEmail,
          displayName: cleanName,
          pendingPhoneToSync: cleanPhone.isNotEmpty ? cleanPhone : null,
          pendingUpiToSync: (cleanUpi != null && cleanUpi.isNotEmpty)
              ? cleanUpi
              : null,
        ),
      );
      return true;
    } on Failure catch (f) {
      state = state.copyWith(isLoading: false, errorMessage: f.message);
      return false;
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'auth_sign_up_email');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Registration failed. Please try again.',
      );
      return false;
    }
  }

  /// Sends a passwordless 6-digit Email OTP for login.
  Future<bool> sendEmailLoginOtp({required String email}) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final cleanEmail = AuthValidators.normalizeEmail(email);
      await _authRepository.sendEmailOtp(email: cleanEmail);
      state = state.copyWith(
        isLoading: false,
        pendingOtp: PendingOtpContext(
          kind: OtpFlowKind.loginEmail,
          email: cleanEmail,
        ),
      );
      return true;
    } on Failure catch (f) {
      state = state.copyWith(isLoading: false, errorMessage: f.message);
      return false;
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'auth_send_login_otp');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not send email code. Please try again.',
      );
      return false;
    }
  }

  /// Sends a password recovery Email OTP.
  Future<bool> sendPasswordResetOtp({required String email}) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final cleanEmail = AuthValidators.normalizeEmail(email);
      await _authRepository.sendPasswordResetOtp(email: cleanEmail);
      state = state.copyWith(
        isLoading: false,
        pendingOtp: PendingOtpContext(
          kind: OtpFlowKind.passwordRecovery,
          email: cleanEmail,
        ),
      );
      return true;
    } on Failure catch (f) {
      state = state.copyWith(isLoading: false, errorMessage: f.message);
      return false;
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'auth_send_reset_otp');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not send reset code. Please try again.',
      );
      return false;
    }
  }

  /// Verifies the active Email OTP token.
  /// Returns `'done'`, `'reset_password'`, or `null` on error.
  Future<String?> verifyPendingOtp({required String token}) async {
    final pending = state.pendingOtp;
    if (pending == null) {
      return null;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final otpType = switch (pending.kind) {
        OtpFlowKind.signupEmail => supa.OtpType.signup,
        OtpFlowKind.loginEmail => supa.OtpType.email,
        OtpFlowKind.passwordRecovery => supa.OtpType.recovery,
      };

      final res = await _authRepository.verifyOtp(
        type: otpType,
        token: token.trim(),
        email: pending.email,
      );

      final session = res.session ?? _authRepository.currentSession;
      if (session != null) {
        await _applySupabaseSession(
          session,
          preferredDisplayName: pending.displayName,
          phoneE164ToSync: pending.pendingPhoneToSync,
          upiIdToSync: pending.pendingUpiToSync,
        );
      }

      if (pending.kind == OtpFlowKind.passwordRecovery) {
        state = state.copyWith(isLoading: false);
        return 'reset_password';
      }

      state = state.copyWith(isLoading: false, clearPendingOtp: true);
      return 'done';
    } on Failure catch (f) {
      state = state.copyWith(isLoading: false, errorMessage: f.message);
      return null;
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'auth_verify_otp');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Verification failed. Please try again.',
      );
      return null;
    }
  }

  /// Resends the Email OTP for the active verification step.
  Future<bool> resendPendingOtp() async {
    final pending = state.pendingOtp;
    if (pending == null) {
      return false;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      switch (pending.kind) {
        case OtpFlowKind.signupEmail:
          await _authRepository.resendOtp(
            type: supa.OtpType.signup,
            email: pending.email,
          );
        case OtpFlowKind.loginEmail:
          await _authRepository.sendEmailOtp(email: pending.email);
        case OtpFlowKind.passwordRecovery:
          await _authRepository.sendPasswordResetOtp(email: pending.email);
      }
      state = state.copyWith(isLoading: false);
      return true;
    } on Failure catch (f) {
      state = state.copyWith(isLoading: false, errorMessage: f.message);
      return false;
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'auth_resend_otp');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not resend code. Please try again.',
      );
      return false;
    }
  }

  /// Updates the user's payment mobile number directly in Backend FLE DB (no SMS).
  Future<bool> savePaymentMobileNumber({required String phone}) async {
    final user = state.user;
    if (user == null) {
      return false;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final cleanPhone = AuthValidators.normalizePhoneE164(phone);
      final profile = await _authRepository.syncUserProfile(
        displayName: user.displayName.isNotEmpty
            ? user.displayName
            : 'Spliqo User',
        phoneNumber: cleanPhone,
      );
      if (profile != null) {
        state = state.copyWith(
          isLoading: false,
          user: user.copyWith(
            hasPhoneNumber: (profile['has_phone_number'] as bool?) ?? true,
            maskedPhone: profile['masked_phone_number'] as String?,
          ),
        );
      } else {
        state = state.copyWith(isLoading: false);
      }
      return true;
    } on Failure catch (f) {
      state = state.copyWith(isLoading: false, errorMessage: f.message);
      return false;
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'auth_save_mobile');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not save mobile number. Please try again.',
      );
      return false;
    }
  }

  /// Completes password reset after recovery OTP verification or deep link.
  Future<bool> completePasswordReset({required String newPassword}) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      await _authRepository.updatePassword(newPassword: newPassword);
      state = state.copyWith(
        isLoading: false,
        needsPasswordReset: false,
        clearPendingOtp: true,
      );
      return true;
    } on Failure catch (f) {
      state = state.copyWith(isLoading: false, errorMessage: f.message);
      return false;
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'auth_update_password');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not update password. Please try again.',
      );
      return false;
    }
  }

  /// Returns true when the Supabase user appears to have just been created.
  bool _isNewUser(supa.User user) {
    final createdAt = DateTime.tryParse(user.createdAt);
    final lastSignIn = user.lastSignInAt != null
        ? DateTime.tryParse(user.lastSignInAt!)
        : null;
    if (createdAt == null) {
      return false;
    }
    if (lastSignIn == null) {
      return true;
    }
    return lastSignIn.difference(createdAt).inSeconds.abs() <= 15;
  }

  /// Signs in (or registers) via native Google Sign-In.
  Future<bool> signInWithGoogle() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final res = await _authRepository.signInWithGoogle();
      final session = res.session;
      if (session == null) {
        state = state.copyWith(
          isLoading: false,
          errorMessage: 'Google sign-in did not establish a session.',
        );
        return false;
      }

      final isNew = _isNewUser(session.user);
      await _applySupabaseSession(session, needsProfileCompletion: isNew);
      return true;
    } on AuthCanceledException {
      state = state.copyWith(isLoading: false);
      return false;
    } on Failure catch (f) {
      state = state.copyWith(isLoading: false, errorMessage: f.message);
      return false;
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'auth_google_sign_in');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Google Sign-In failed. Please try again.',
      );
      return false;
    }
  }

  /// Completes new-user Google onboarding after the user confirms/edits their name.
  Future<bool> completeGoogleOnboarding(String displayName) async {
    final cleanName = AuthValidators.normalizeDisplayName(displayName);
    if (cleanName.isEmpty) {
      return false;
    }
    state = state.copyWith(isLoading: true, clearError: true);
    await updateDisplayName(cleanName);
    final userId = state.user?.id;
    if (userId != null && userId.isNotEmpty) {
      await _secureStorage.markProfileSetupConfirmed(userId);
    }
    await _secureStorage.clearPendingProfileSetup();
    state = state.copyWith(isLoading: false, needsProfileCompletion: false);
    return true;
  }

  /// Sets or updates the user's table display name and persists to KeyStore.
  Future<void> updateDisplayName(String displayName) async {
    final cleanName = AuthValidators.normalizeDisplayName(displayName);
    if (cleanName.isEmpty) {
      return;
    }

    if (state.user != null) {
      state = state.copyWith(
        user: state.user!.copyWith(displayName: cleanName),
      );
    }

    try {
      await _secureStorage.saveUserDisplayName(cleanName);
      if (state.user != null) {
        await _authRepository.syncUserProfile(displayName: cleanName);
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'auth_sync_display_name');
      state = state.copyWith(
        errorMessage: 'Could not sync display name. Please try again.',
      );
    }
  }

  /// Validates and persists the user's display name to the backend profile endpoint.
  Future<bool> saveDisplayName(String displayName) async {
    final validationError = AuthValidators.validateDisplayName(displayName);
    if (validationError != null) {
      state = state.copyWith(errorMessage: validationError);
      return false;
    }

    final cleanName = AuthValidators.normalizeDisplayName(displayName);
    state = state.copyWith(clearError: true);

    try {
      final profile = await _authRepository.syncUserProfile(
        displayName: cleanName,
      );
      if (profile == null) {
        state = state.copyWith(
          errorMessage: 'Could not save username. Please try again.',
        );
        return false;
      }

      await _secureStorage.saveUserDisplayName(cleanName);
      await _authRepository.updateAuthDisplayNameMetadata(cleanName);
      if (state.user != null) {
        state = state.copyWith(
          user: state.user!.copyWith(displayName: cleanName),
        );
      }
      return true;
    } on Failure catch (f) {
      state = state.copyWith(errorMessage: f.message);
      return false;
    } on Object {
      state = state.copyWith(
        errorMessage: 'Could not save username. Please try again.',
      );
      return false;
    }
  }

  /// Clears stored credentials and signs out of Supabase & Google.
  Future<void> signOut() async {
    try {
      await _authRepository.signOut();
    } on Object catch (_) {
      // Proceed with local wipe even if network sign-out fails.
    }
    try {
      await _secureStorage.clearAll();
    } on Object catch (_) {
      // Ignore secure storage wipe errors on sign-out.
    }
    _initFuture = null;
    state = const AppAuthState();
  }
}

/// Global provider for [AuthNotifier].
final NotifierProvider<AuthNotifier, AppAuthState> authNotifierProvider =
    NotifierProvider<AuthNotifier, AppAuthState>(AuthNotifier.new);
