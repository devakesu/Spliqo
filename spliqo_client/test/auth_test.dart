import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/validation/auth_validators.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/data/repositories/auth_repository.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'secure_storage_test.dart';

class FakeGoogleAuthClient implements GoogleAuthClient {
  ({String idToken, String? accessToken, String? displayName})? nextResult;
  Exception? nextError;
  bool signedOut = false;

  @override
  Future<({String idToken, String? accessToken, String? displayName})?>
  signIn() async {
    if (nextError != null) {
      throw nextError!;
    }
    return nextResult;
  }

  @override
  Future<void> signOut() async {
    signedOut = true;
  }
}

class FakeAuthRepository extends AuthRepository {
  new({
    required super.supabase,
    required super.apiClient,
    super.googleAuthClient,
  });

  bool googleCalled = false;
  bool signedOut = false;
  String? lastEmail;
  String? lastDisplayName;
  String? lastSyncedPhone;
  String? lastSavedUpi;
  String? storedBackendDisplayName;
  bool googleUserIsOld = false;
  OtpType? lastOtpType;
  String? lastOtpToken;

  @override
  Future<AuthResponse> signInWithPassword({
    required String email,
    required String password,
  }) async {
    lastEmail = email;
    return AuthResponse(
      session: _buildSession(userId: 'user-pw-1', email: email),
      user: _buildUser(userId: 'user-pw-1', email: email),
    );
  }

  @override
  Future<AuthResponse> signUpWithEmail({
    required String displayName,
    required String email,
    required String password,
  }) async {
    lastDisplayName = displayName;
    lastEmail = email;
    return AuthResponse(
      user: _buildUser(userId: 'user-new-1', email: email),
    );
  }

  @override
  Future<void> sendEmailOtp({
    required String email,
    bool shouldCreateUser = false,
  }) async {
    lastEmail = email;
  }

  @override
  Future<AuthResponse> verifyOtp({
    required OtpType type,
    required String token,
    required String email,
  }) async {
    lastOtpType = type;
    lastOtpToken = token;
    return AuthResponse(
      session: _buildSession(
        userId: 'user-new-1',
        email: email,
        emailConfirmed: true,
      ),
      user: _buildUser(
        userId: 'user-new-1',
        email: email,
        emailConfirmed: true,
      ),
    );
  }

  @override
  Future<AuthResponse> signInWithGoogle() async {
    googleCalled = true;
    return AuthResponse(
      session: _buildSession(
        userId: 'user-google-1',
        email: 'google@spliqo.app',
        displayName: 'Google Diner',
        emailConfirmed: true,
        isOldUser: googleUserIsOld,
      ),
      user: _buildUser(
        userId: 'user-google-1',
        email: 'google@spliqo.app',
        displayName: 'Google Diner',
        emailConfirmed: true,
        isOldUser: googleUserIsOld,
      ),
    );
  }

  @override
  Future<Map<String, dynamic>?> syncUserProfile({
    required String displayName,
    String? phoneNumber,
  }) async {
    lastSyncedPhone = phoneNumber;
    storedBackendDisplayName = displayName;
    return {
      'id': 'user-new-1',
      'display_name': displayName,
      'has_phone_number': phoneNumber != null,
      'masked_phone_number': phoneNumber != null ? '+91••••••3210' : null,
    };
  }

  @override
  Future<({Map<String, dynamic>? profile, bool notFound})>
  fetchUserProfileDetailed() async {
    if (storedBackendDisplayName == null) {
      return (profile: null, notFound: false);
    }
    return (
      profile: {
        'id': 'user-google-1',
        'display_name': storedBackendDisplayName,
        'has_phone_number': false,
        'masked_phone_number': null,
      },
      notFound: false,
    );
  }

  @override
  Future<void> savePayoutUpi({required String upiId}) async {
    lastSavedUpi = upiId;
  }

  @override
  Future<void> signOut() async {
    signedOut = true;
  }

  static User _buildUser({
    required String userId,
    required String email,
    String? displayName,
    bool emailConfirmed = false,
    bool isOldUser = false,
  }) {
    final createdAt = isOldUser
        ? '2025-01-01T00:00:00Z'
        : '2026-01-01T00:00:00Z';
    return User(
      id: userId,
      appMetadata: const {'provider': 'email'},
      userMetadata: displayName != null
          ? {'display_name': displayName}
          : const {},
      aud: 'authenticated',
      createdAt: createdAt,
      lastSignInAt: '2026-01-01T00:00:00Z',
      email: email,
      emailConfirmedAt: emailConfirmed ? '2026-01-01T00:00:00Z' : null,
    );
  }

  static Session _buildSession({
    required String userId,
    required String email,
    String? displayName,
    bool emailConfirmed = false,
    bool isOldUser = false,
  }) {
    return Session(
      accessToken: 'jwt-access-token-$userId',
      tokenType: 'bearer',
      user: _buildUser(
        userId: userId,
        email: email,
        displayName: displayName,
        emailConfirmed: emailConfirmed,
        isOldUser: isOldUser,
      ),
    );
  }
}

void main() {
  group('AuthValidators Tests', () {
    test(
      'enforces 8+ char mixed password requirements (upper, lower, digit)',
      () {
        expect(AuthValidators.validatePassword('Short1A'), isNotNull);
        expect(AuthValidators.validatePassword('alllowercase1'), isNotNull);
        expect(AuthValidators.validatePassword('ALLUPPERCASE1'), isNotNull);
        expect(AuthValidators.validatePassword('NoDigitsHere'), isNotNull);
        expect(AuthValidators.validatePassword('NoSymbols1'), isNull);
        expect(AuthValidators.validatePassword('Spliqo@2026!'), isNull);
      },
    );

    test('validates 10-digit Indian mobile numbers and UPI VPAs', () {
      expect(
        AuthValidators.normalizePhoneE164('98765 43210'),
        equals('+919876543210'),
      );
      expect(AuthValidators.validatePhone('+919876543210'), isNull);
      expect(AuthValidators.validatePhone('+911234567890'), isNotNull);
      expect(AuthValidators.validatePhone('12345'), isNotNull);

      expect(AuthValidators.validateUpiId('priya@okaxis'), isNull);
      expect(AuthValidators.validateUpiId('invalid-upi'), isNotNull);
      expect(AuthValidators.validateUpiId(''), isNull);
    });
  });

  group('AuthNotifier & Identity State Tests', () {
    late FakeFlutterSecureStorage fakeStorage;
    late SecureStorageService secureStorageService;
    late FakeAuthRepository fakeRepo;

    setUp(() {
      fakeStorage = FakeFlutterSecureStorage();
      secureStorageService = SecureStorageService(storage: fakeStorage);
      fakeRepo = FakeAuthRepository(
        supabase: SupabaseClient('https://placeholder.supabase.co', 'key'),
        apiClient: ApiClient(),
      );
    });

    test(
      'remains unauthenticated on cold start when no session exists',
      () async {
        final container = ProviderContainer(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(
              secureStorageService,
            ),
            authRepositoryProvider.overrideWithValue(fakeRepo),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(authNotifierProvider.notifier);
        await notifier.initAuth();

        final authState = container.read(authNotifierProvider);
        expect(authState.isAuthenticated, isFalse);
        expect(authState.user, isNull);
      },
    );

    test('purges legacy dev-local-offline-token on init', () async {
      await secureStorageService.saveUserId('legacy-id');
      await secureStorageService.saveAuthToken('dev-local-offline-token');

      final container = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(secureStorageService),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(authNotifierProvider.notifier);
      await notifier.initAuth();

      final authState = container.read(authNotifierProvider);
      expect(authState.isAuthenticated, isFalse);
      expect(await secureStorageService.getAuthToken(), isNull);
    });

    test('handles signup -> email OTP -> FLE encrypted mobile & UPI sync without SMS', () async {
      final container = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(secureStorageService),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(authNotifierProvider.notifier);
      await notifier.initAuth();

      final started = await notifier.signUpWithEmail(
        displayName: 'Priya',
        email: 'priya@spliqo.app',
        password: 'Spliqo@2026!',
        phone: '+919876543210',
        upiId: 'priya@okaxis',
      );
      expect(started, isTrue);

      var state = container.read(authNotifierProvider);
      expect(state.pendingOtp?.kind, equals(OtpFlowKind.signupEmail));
      expect(state.pendingOtp?.pendingPhoneToSync, equals('+919876543210'));
      expect(state.pendingOtp?.pendingUpiToSync, equals('priya@okaxis'));

      // Verify Email OTP -> syncs mobile & UPI to encrypted backend DB
      final outcome = await notifier.verifyPendingOtp(token: '123456');
      expect(outcome, equals('done'));
      expect(fakeRepo.lastOtpType, equals(OtpType.signup));
      expect(fakeRepo.lastSyncedPhone, equals('+919876543210'));
      expect(fakeRepo.lastSavedUpi, equals('priya@okaxis'));
      expect(
        await secureStorageService.getHostPayoutUpi(),
        equals('priya@okaxis'),
      );

      state = container.read(authNotifierProvider);
      expect(state.isAuthenticated, isTrue);
      expect(state.user?.displayName, equals('Priya'));
      expect(state.user?.hasPhoneNumber, isTrue);
      expect(state.user?.maskedPhone, equals('+91••••••3210'));
    });

    test('signs in with Google and clears state on signOut', () async {
      final container = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(secureStorageService),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(authNotifierProvider.notifier);
      await notifier.initAuth();

      final ok = await notifier.signInWithGoogle();
      expect(ok, isTrue);
      expect(fakeRepo.googleCalled, isTrue);

      var state = container.read(authNotifierProvider);
      expect(state.isAuthenticated, isTrue);
      expect(state.user?.displayName, equals('Google Diner'));
      expect(state.needsProfileCompletion, isTrue);

      final completed = await notifier.completeGoogleOnboarding('Priya');
      expect(completed, isTrue);
      state = container.read(authNotifierProvider);
      expect(state.needsProfileCompletion, isFalse);
      expect(state.user?.displayName, equals('Priya'));

      await notifier.signOut();
      state = container.read(authNotifierProvider);
      expect(state.isAuthenticated, isFalse);
      expect(state.user, isNull);
      expect(fakeRepo.signedOut, isTrue);
      expect(await secureStorageService.getAuthToken(), isNull);
    });

    test('reopens name confirmation on app restart if exited before confirming, with no false positives after confirming', () async {
      // 1. New Google user signs in and exits before confirming name.
      final container1 = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(secureStorageService),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container1.dispose);

      final notifier1 = container1.read(authNotifierProvider.notifier);
      await notifier1.initAuth();
      await notifier1.signInWithGoogle();
      expect(
        container1.read(authNotifierProvider).needsProfileCompletion,
        isTrue,
      );

      // 2. App restarts (new ProviderContainer reading persisted secure storage).
      final container2 = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(secureStorageService),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container2.dispose);

      final notifier2 = container2.read(authNotifierProvider.notifier);
      await notifier2.initAuth();
      expect(
        container2.read(authNotifierProvider).needsProfileCompletion,
        isTrue,
      );

      // 3. User confirms their name.
      await notifier2.completeGoogleOnboarding('Priya');
      expect(
        container2.read(authNotifierProvider).needsProfileCompletion,
        isFalse,
      );

      // 4. App restarts again -> must NOT re-prompt (no false positive).
      final container3 = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(secureStorageService),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container3.dispose);

      final notifier3 = container3.read(authNotifierProvider.notifier);
      await notifier3.initAuth();
      expect(
        container3.read(authNotifierProvider).needsProfileCompletion,
        isFalse,
      );
    });

    test('reopens name confirmation on app restart if exited before confirming, with no false positives after confirming', () async {
      // 1. New Google user signs in and exits before confirming name.
      final container1 = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(secureStorageService),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container1.dispose);

      final notifier1 = container1.read(authNotifierProvider.notifier);
      await notifier1.initAuth();
      await notifier1.signInWithGoogle();
      expect(
        container1.read(authNotifierProvider).needsProfileCompletion,
        isTrue,
      );

      // 2. App restarts (new ProviderContainer reading persisted secure storage).
      final container2 = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(secureStorageService),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container2.dispose);

      final notifier2 = container2.read(authNotifierProvider.notifier);
      await notifier2.initAuth();
      expect(
        container2.read(authNotifierProvider).needsProfileCompletion,
        isTrue,
      );

      // 3. User confirms their name.
      await notifier2.completeGoogleOnboarding('Priya');
      expect(
        container2.read(authNotifierProvider).needsProfileCompletion,
        isFalse,
      );

      // 4. App restarts again -> must NOT re-prompt (no false positive).
      final container3 = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(secureStorageService),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container3.dispose);

      final notifier3 = container3.read(authNotifierProvider.notifier);
      await notifier3.initAuth();
      expect(
        container3.read(authNotifierProvider).needsProfileCompletion,
        isFalse,
      );
    });
    test(
      'preserves updated backend username across signOut and Google re-login',
      () async {
        final container = ProviderContainer(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(
              secureStorageService,
            ),
            authRepositoryProvider.overrideWithValue(fakeRepo),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(authNotifierProvider.notifier);
        await notifier.initAuth();

        // 1. Initial Google sign-in + onboarding
        await notifier.signInWithGoogle();
        await notifier.completeGoogleOnboarding('Priya Custom');
        expect(
          container.read(authNotifierProvider).user?.displayName,
          equals('Priya Custom'),
        );

        // 2. Sign out and re-sign-in as existing Google user (userMetadata still has 'Google Diner')
        await notifier.signOut();
        fakeRepo.googleUserIsOld = true;
        final reloginOk = await notifier.signInWithGoogle();
        expect(reloginOk, isTrue);

        // Must preserve 'Priya Custom' from backend profile, NOT revert to 'Google Diner'
        final state = container.read(authNotifierProvider);
        expect(state.user?.displayName, equals('Priya Custom'));
        expect(
          await secureStorageService.getUserDisplayName(),
          equals('Priya Custom'),
        );
      },
    );
  });
}
