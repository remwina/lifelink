import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'core/theme.dart';
import 'firebase_options.dart';
import 'providers/app_provider.dart';
import 'providers/auth_provider.dart' as ap;
import 'services/reminder_service.dart';
import 'screens/admin/admin_screen.dart';
import 'screens/auth/login_screen.dart';
import 'shell.dart';

// Set to true to run without Firebase (demo mode with hardcoded data).
// To enable demo mode: flutter run --dart-define=DEMO_MODE=true
const bool demoMode = bool.fromEnvironment('DEMO_MODE', defaultValue: false);
const bool useFirebaseEmulators = bool.fromEnvironment(
  'USE_FIREBASE_EMULATORS',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );
  try {
    await ReminderService.initialize();
  } catch (error) {
    debugPrint('Notifications unavailable: $error');
  }

  bool firebaseReady = false;
  if (!demoMode) {
    try {
      debugPrint('Attempting Firebase initialization...');
      debugPrint(
        'Backend: ${useFirebaseEmulators ? 'local emulators' : 'configured Firebase project'}',
      );

      await Firebase.initializeApp(
        options: useFirebaseEmulators
            ? const FirebaseOptions(
                apiKey: 'demo-api-key',
                appId: '1:123456789:web:123456789',
                messagingSenderId: '123456789',
                projectId: 'demo-lifelink',
                authDomain: 'demo-lifelink.firebaseapp.com',
              )
            : DefaultFirebaseOptions.currentPlatform,
      );
      if (useFirebaseEmulators) {
        final defaultHost =
            !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? '10.0.2.2'
            : '127.0.0.1';
        const configuredHost = String.fromEnvironment('FIREBASE_EMULATOR_HOST');
        final host = configuredHost.isEmpty ? defaultHost : configuredHost;
        await FirebaseAuth.instance.useAuthEmulator(host, 9099);
        FirebaseFirestore.instance.settings = const Settings(
          persistenceEnabled: false,
        );
        FirebaseFirestore.instance.useFirestoreEmulator(host, 8080);
      }
      firebaseReady = true;
      debugPrint('✅ Firebase initialized successfully');
      // Shared example data is published explicitly from the admin panel.
    } catch (e, stackTrace) {
      debugPrint('❌ Firebase initialization failed: $e');
      debugPrint('Stack trace: $stackTrace');
      firebaseReady = false;
    }
  } else {
    debugPrint('Running in DEMO MODE (Firebase disabled)');
  }

  debugPrint('firebaseReady: $firebaseReady, demoMode: $demoMode');

  runApp(LifeLinkApp(firebaseReady: firebaseReady, demoMode: demoMode));
}

class LifeLinkApp extends StatelessWidget {
  final bool firebaseReady;
  final bool demoMode;
  const LifeLinkApp({
    super.key,
    required this.firebaseReady,
    required this.demoMode,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => ap.AuthProvider(demoMode: demoMode || !firebaseReady),
        ),
        ChangeNotifierProvider(
          create: (_) => AppProvider(demoMode: demoMode || !firebaseReady),
        ),
      ],
      child: _ThemedApp(firebaseReady: firebaseReady, demoMode: demoMode),
    );
  }
}

class _ThemedApp extends StatelessWidget {
  final bool firebaseReady;
  final bool demoMode;

  const _ThemedApp({required this.firebaseReady, required this.demoMode});

  @override
  Widget build(BuildContext context) {
    final isDarkMode = context.select((AppProvider p) => p.isDarkMode);

    return MaterialApp(
      title: 'LifeLink',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(isDark: false),
      darkTheme: buildAppTheme(isDark: true),
      themeMode: isDarkMode ? ThemeMode.dark : ThemeMode.light,
      home: demoMode || firebaseReady
          ? const _AuthGate()
          : const _SetupBanner(),
    );
  }
}

// ── Auth gate ─────────────────────────────────────────────────────────────────
// Fix #1 & #14: Use a StatefulWidget with a flag so startSession and
// clearSession are only ever called once per auth-state transition,
// not on every rebuild.
class _AuthGate extends StatefulWidget {
  const _AuthGate();

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  String? _activeUid; // uid whose session is currently running
  bool _activeAdmin = false;

  @override
  Widget build(BuildContext context) {
    // Watch both providers so we rebuild on auth changes
    final authProvider = context.watch<ap.AuthProvider>();
    final appProvider = context.read<AppProvider>();

    switch (authProvider.status) {
      case ap.AuthStatus.unknown:
        return Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          body: const Center(
            child: CircularProgressIndicator(color: AppColors.primary),
          ),
        );

      case ap.AuthStatus.authenticated:
        final uid = authProvider.currentUid;
        final isAdmin = authProvider.isAdmin;

        // Only start a new session when the uid actually changes
        if (uid != null && (uid != _activeUid || isAdmin != _activeAdmin)) {
          _activeUid = uid;
          _activeAdmin = isAdmin;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _activeUid != uid || _activeAdmin != isAdmin) {
              return;
            }
            appProvider.clearSession();
            if (!isAdmin) appProvider.startSession(uid);
          });
        }
        return isAdmin ? AdminScreen(demoMode: demoMode) : const AppShell();

      case ap.AuthStatus.unauthenticated:
        // Only clear once when transitioning away from a session
        if (_activeUid != null) {
          _activeUid = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _activeUid == null) appProvider.clearSession();
          });
        }
        return const LoginScreen();
    }
  }
}

// ── Setup banner ──────────────────────────────────────────────────────────────
class _SetupBanner extends StatelessWidget {
  const _SetupBanner();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  color: AppColors.warning,
                  size: 56,
                ),
                const SizedBox(height: 20),
                Text(
                  'Firebase initialization failed',
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  'Check the debug console for error details.\n\n'
                  'To run without Firebase (demo mode):\n'
                  'flutter run --dart-define=DEMO_MODE=true\n\n'
                  'Or to reconfigure Firebase:\n'
                  'dart pub global activate flutterfire_cli\n'
                  'flutterfire configure',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? AppColors.textSecondaryDark
                        : AppColors.textSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
