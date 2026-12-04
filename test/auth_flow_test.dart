import 'dart:async';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifelink/models/user_profile.dart';
import 'package:lifelink/providers/auth_provider.dart' as ap;
import 'package:lifelink/services/auth_service.dart';
import 'package:lifelink/services/firestore_service.dart';

class TokenMockAuth extends MockFirebaseAuth {
  TokenMockAuth({super.signedIn, super.mockUser});
  @override
  Stream<User?> idTokenChanges() => authStateChanges();
}

class DelayedProfileService extends FirestoreService {
  final gate = Completer<void>();
  DelayedProfileService() : super(firestore: FakeFirebaseFirestore());
  @override
  Future<void> createUserProfile(UserProfile profile) async {
    await gate.future;
    await super.createUserProfile(profile);
  }
}

void main() {
  test('registration stays gated until the donor profile is saved', () async {
    final auth = TokenMockAuth();
    final db = DelayedProfileService();
    final provider = ap.AuthProvider(
      authService: AuthService(auth: auth),
      firestoreService: db,
    );
    addTearDown(provider.dispose);
    await Future<void>.delayed(Duration.zero);
    final registration = provider.register(
      email: 'donor@example.com',
      password: 'password123',
      name: 'Donor',
      bloodType: 'O+',
    );
    await Future<void>.delayed(Duration.zero);
    expect(provider.status, ap.AuthStatus.unknown);
    expect(provider.isLoading, isTrue);
    db.gate.complete();
    expect(await registration, isTrue);
    expect(provider.status, ap.AuthStatus.authenticated);
    expect(provider.isLoading, isFalse);
  });

  test(
    'profile creation failure does not expose an incomplete donor session',
    () async {
      final auth = TokenMockAuth();
      final db = DelayedProfileService();
      final provider = ap.AuthProvider(
        authService: AuthService(auth: auth),
        firestoreService: db,
      );
      addTearDown(provider.dispose);
      await Future<void>.delayed(Duration.zero);
      final registration = provider.register(
        email: 'donor@example.com',
        password: 'password123',
        name: 'Donor',
        bloodType: 'O+',
      );
      await Future<void>.delayed(Duration.zero);
      db.gate.completeError(StateError('Connection interrupted'));
      expect(await registration, isFalse);
      expect(provider.status, ap.AuthStatus.unauthenticated);
      expect(provider.currentUid, isNull);
      expect(auth.currentUser, isNull);
      expect(provider.errorMessage, contains('account setup'));
    },
  );

  test(
    'admin routing trusts custom claims rather than an email address',
    () async {
      for (final isAdmin in [false, true]) {
        final user = MockUser(
          email: 'admin@lifelink.app',
          customClaim: {'admin': isAdmin},
        );
        final provider = ap.AuthProvider(
          authService: AuthService(
            auth: TokenMockAuth(signedIn: true, mockUser: user),
          ),
          firestoreService: FirestoreService(
            firestore: FakeFirebaseFirestore(),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(provider.isAdmin, isAdmin);
        provider.dispose();
      }
    },
  );

  test('invalid credentials have an actionable sign-in message', () {
    expect(
      AuthService.friendlyError(
        FirebaseAuthException(code: 'invalid-credential'),
      ),
      'Email or password is incorrect.',
    );
  });
}
