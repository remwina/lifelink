import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../models/user_profile.dart';
import '../services/auth_service.dart';
import '../services/firestore_service.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

/// Manages authentication state and the current user session.
class AuthProvider extends ChangeNotifier {
  final bool demoMode;
  late final AuthService _auth;
  late final FirestoreService _db;

  AuthStatus _status = AuthStatus.unknown;
  AuthStatus get status => _status;

  User? _firebaseUser;
  User? get firebaseUser => _firebaseUser;
  String? get currentUid =>
      _firebaseUser?.uid ?? (demoMode ? 'demo-donor' : null);

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  String? _currentEmail;
  String? get currentEmail => _currentEmail;

  StreamSubscription<User?>? _authSubscription;
  int _authGeneration = 0;
  bool _disposed = false;
  bool _isAdmin = false;
  bool get isAdmin => _isAdmin;

  bool _registrationInProgress = false;
  bool _isLoading = false;
  bool get isLoading => _isLoading;

  AuthProvider({
    this.demoMode = false,
    AuthService? authService,
    FirestoreService? firestoreService,
  }) {
    if (!demoMode) {
      _auth = authService ?? AuthService();
      _db = firestoreService ?? FirestoreService();
    }
    if (demoMode) {
      _status = AuthStatus.authenticated;
      _isAdmin = const bool.fromEnvironment('DEMO_ADMIN');
      return;
    }
    _authSubscription = _auth.idTokenChanges.listen(_onAuthChanged);
  }

  Future<void> _onAuthChanged(User? user) async {
    if (_disposed) return;
    final generation = ++_authGeneration;
    _firebaseUser = user;
    if (_registrationInProgress) return;
    _isAdmin = false;
    _status = AuthStatus.unknown;
    notifyListeners();
    try {
      final token = await user?.getIdTokenResult();
      if (_disposed || _registrationInProgress || generation != _authGeneration) {
        return;
      }
      _isAdmin = token?.claims?['admin'] == true;
      _status = user == null
          ? AuthStatus.unauthenticated
          : AuthStatus.authenticated;
    } catch (_) {
      if (_disposed || _registrationInProgress || generation != _authGeneration) {
        return;
      }
      _status = AuthStatus.unauthenticated;
      _errorMessage = 'Could not verify your session. Please sign in again.';
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _authGeneration++;
    _authSubscription?.cancel();
    super.dispose();
  }

  // ── Sign in ────────────────────────────────────────────────────────────────

  Future<bool> signIn({required String email, required String password}) async {
    if (demoMode) {
      _currentEmail = email.trim();
      _status = AuthStatus.authenticated;
      _errorMessage = null;
      notifyListeners();
      return true;
    }
    _setLoading(true);
    try {
      await _auth.signIn(email: email, password: password);
      _errorMessage = null;
      return true;
    } on FirebaseAuthException catch (e) {
      _errorMessage = AuthService.friendlyError(e);
      return false;
    } finally {
      _setLoading(false);
    }
  }

  // ── Register ───────────────────────────────────────────────────────────────

  Future<bool> register({
    required String email,
    required String password,
    required String name,
    required String bloodType,
  }) async {
    if (demoMode) {
      _currentEmail = email.trim();
      _status = AuthStatus.authenticated;
      _errorMessage = null;
      notifyListeners();
      return true;
    }
    if (_isLoading) return false;
    _registrationInProgress = true;
    _authGeneration++;
    _status = AuthStatus.unknown;
    _setLoading(true);
    User? createdUser;
    bool profileCreated = false;
    try {
      final credential = await _auth.register(
        email: email,
        password: password,
        name: name,
      );
      createdUser = credential.user!;
      await _db.createUserProfile(
        UserProfile.newUser(
          uid: createdUser.uid,
          name: name.trim(),
          email: createdUser.email ?? email.trim(),
          bloodType: bloodType,
        ),
      );
      profileCreated = true;
      // A display-name update must not undo an otherwise successful registration.
      try {
        await createdUser.updateDisplayName(name.trim());
      } catch (_) {}
      _errorMessage = null;
      _registrationInProgress = false;
      await _onAuthChanged(createdUser);
      return _status == AuthStatus.authenticated;
    } on FirebaseAuthException catch (e) {
      _errorMessage = AuthService.friendlyError(e);
      return false;
    } catch (_) {
      _errorMessage =
          'Could not finish account setup. Please check your connection and try again.';
      return false;
    } finally {
      if (!profileCreated) {
        if (createdUser != null) {
          try {
            await createdUser.delete();
          } catch (_) {
            _errorMessage =
                'Your account was created, but profile setup failed. Contact support before signing in.';
          }
        }
        try {
          await _auth.signOut();
        } catch (_) {}
        _firebaseUser = null;
        _isAdmin = false;
        _status = AuthStatus.unauthenticated;
      }
      _registrationInProgress = false;
      if (!_disposed) _setLoading(false);
    }
  }

  // ── Sign out ───────────────────────────────────────────────────────────────

  Future<void> signOut() async {
    if (demoMode) {
      _currentEmail = null;
      _status = AuthStatus.unauthenticated;
      notifyListeners();
      return;
    }
    await _auth.signOut();
  }

  // ── Forgot password ────────────────────────────────────────────────────────

  Future<bool> sendPasswordReset(String email) async {
    if (demoMode) {
      _errorMessage = 'Password reset is unavailable in demo mode.';
      notifyListeners();
      return false;
    }
    _setLoading(true);
    try {
      await _auth.sendPasswordReset(email);
      _errorMessage = null;
      return true;
    } on FirebaseAuthException catch (e) {
      _errorMessage = AuthService.friendlyError(e);
      return false;
    } finally {
      _setLoading(false);
    }
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  void _setLoading(bool v) {
    _isLoading = v;
    if (!_disposed) notifyListeners();
  }
}
