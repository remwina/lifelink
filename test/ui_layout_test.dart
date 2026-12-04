import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:lifelink/services/auth_service.dart';
import 'package:lifelink/services/firestore_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:lifelink/core/theme.dart';
import 'package:lifelink/providers/app_provider.dart';
import 'package:lifelink/providers/auth_provider.dart' as ap;
import 'package:lifelink/screens/auth/login_screen.dart';
import 'package:lifelink/screens/auth/register_screen.dart';
import 'package:lifelink/screens/booking/steps/step_slot_picker.dart';
import 'package:lifelink/screens/booking/steps/step_screener.dart';
import 'package:lifelink/screens/booking/steps/step_review.dart';
import 'package:lifelink/screens/booking/steps/step_confirmed.dart';
import 'package:lifelink/screens/help/about_screen.dart';
import 'package:lifelink/screens/help/feedback_screen.dart';
import 'package:lifelink/screens/home/home_screen.dart';
import 'package:lifelink/screens/profile/profile_screen.dart';
import 'package:lifelink/screens/admin/admin_screen.dart';
import 'package:lifelink/widgets/app_status_banner.dart';

class UiTokenAuth extends MockFirebaseAuth {
  @override
  Stream<User?> idTokenChanges() => authStateChanges();
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  PackageInfo.setMockInitialValues(
    appName: 'LifeLink',
    packageName: 'com.lifelink.app',
    version: '1.0.0',
    buildNumber: '1',
    buildSignature: '',
  );
  final screens = <String, Widget>{
    'login': const LoginScreen(),
    'registration': const RegisterScreen(),
    'slot picker': const SlotPickerStep(),
    'screener': const ScreenerStep(),
    'review': const ReviewStep(),
    'confirmation': const ConfirmedStep(),
    'about': const AboutScreen(),
    'feedback': const FeedbackScreen(),
    'dashboard': const HomeScreen(),
    'profile': const ProfileScreen(),
    'admin': const AdminScreen(demoMode: true),
  };
  for (final dark in [false, true]) {
    for (final entry in screens.entries) {
      testWidgets(
        '${entry.key} fits a narrow phone in ${dark ? 'dark' : 'light'} mode',
        (tester) async {
          final originalErrorHandler = FlutterError.onError;
          FlutterError.onError = (details) {
            debugPrint(details.toString());
            originalErrorHandler?.call(details);
          };
          addTearDown(() => FlutterError.onError = originalErrorHandler);
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final provider = AppProvider(demoMode: true)
            ..startSession('demo-donor');
          final auth = ap.AuthProvider(demoMode: true);
          addTearDown(provider.dispose);
          addTearDown(auth.dispose);
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider.value(value: provider),
                ChangeNotifierProvider.value(value: auth),
              ],
              child: MaterialApp(
                theme: buildAppTheme(isDark: dark),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: const TextScaler.linear(1.3)),
                  child: child!,
                ),
                home: entry.value,
              ),
            ),
          );
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
  testWidgets('connection error banner fits enlarged text and provides retry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var retried = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppStatusBanner(
            message:
                'Your donor profile could not be loaded. Check your connection and retry.',
            onRetry: () => retried = true,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Retry'));
    expect(retried, isTrue);
    expect(tester.takeException(), isNull);
  });
  testWidgets('successful registration closes the sign-up route', (
    tester,
  ) async {
    final auth = ap.AuthProvider(
      authService: AuthService(auth: UiTokenAuth()),
      firestoreService: FirestoreService(firestore: FakeFirebaseFirestore()),
    );
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: auth,
        child: MaterialApp(
          theme: buildAppTheme(isDark: false),
          initialRoute: '/register',
          routes: {
            '/': (_) => const Scaffold(body: Text('Root route')),
            '/register': (_) => const RegisterScreen(),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Test Donor');
    await tester.enterText(fields.at(1), 'donor@example.com');
    await tester.enterText(fields.at(2), 'password123');
    await tester.enterText(fields.at(3), 'password123');
    await tester.ensureVisible(find.text('Create Account'));
    await tester.tap(find.text('Create Account'));
    await tester.pumpAndSettle();
    expect(find.text('Root route'), findsOneWidget);
    expect(find.byType(RegisterScreen), findsNothing);
  });
}
