# LifeLink

A blood donation companion prototype for Metro Manila, built by Jaika Remina Madrid with Flutter and Firebase.

LifeLink demonstrates donor registration, appointment booking, donation history, blood supply dashboards, maps, and administration. It is a portfolio prototype using example centers and inventory. It has no hospital integration or patient matching service.

## Features

- Firebase email/password authentication and password reset.
- Provider state management with real-time Cloud Firestore streams.
- A four-step booking flow: published slot, screening, review, and confirmation.
- Transactional reservations: one donor per published slot and one upcoming appointment per donor.
- Cancellation releases the slot and the donor's booking lock atomically.
- Administrator completion updates totals, history, challenges, and badges in a single transaction. Repeating completion does not count a donation twice.
- Blood supply and center administration protected by an `admin` Firebase Auth custom claim.
- OpenStreetMap center map with search and availability filters.
- Donation history, achievements, donor QR display, and example community rankings.
- Light and dark themes, bundled fonts, help, About, and feedback saved to Firestore.
- Visible loading failures with retry controls; booking is blocked while critical donor data is unavailable.
- Optional Android/iOS local reminders 24 hours before an appointment, enabled through Settings with notification permission. Android uses inexact scheduling.

## Run the portfolio demo

Prerequisites: Flutter 3.44.2 / Dart 3.12.2 or a compatible newer SDK.

The generated Firebase configuration is intentionally ignored by Git. Copy the example configuration before compiling a fresh checkout, including demo builds:

```powershell
if (!(Test-Path lib/firebase_options.dart)) {
  Copy-Item lib/firebase_options.example.dart lib/firebase_options.dart
}
flutter pub get
flutter run -d chrome --dart-define=DEMO_MODE=true
```

Demo mode does not connect to Firebase. It uses an example donor, centers, supply, and notifications. Bookings and cancellations work in memory and reset when the app restarts. Feedback is explicitly not sent, and device reminders are unavailable in demo mode.

To preview the administrator interface separately:

```powershell
flutter run -d chrome --dart-define=DEMO_MODE=true --dart-define=DEMO_ADMIN=true
```

`DEMO_ADMIN` has no effect on production Firebase authorization.

To build the Android donor demo with your Android SDK configured:

```powershell
flutter build apk --debug --dart-define=DEMO_MODE=true
```

The APK is written to `build/app/outputs/flutter-apk/app-debug.apk`. Android builds use a 2 GB Gradle heap and two workers to fit development machines with 8 GB of RAM. This is a debug demo build; operating-system notification delivery still needs a real device check.

## Test real sign-in locally without a cloud account

The local Auth and Firestore emulators exercise the persisted workflow without changing your Firebase project. After installing the test dependencies with `npm.cmd ci` in `tools/firestore-tests`, start them from the repository root:

```powershell
node tools/firestore-tests/node_modules/firebase-tools/lib/bin/firebase.js emulators:start --project demo-lifelink --only auth,firestore
```

In another terminal, create the local administrator and run the app:

```powershell
node tools/firestore-tests/seed-emulator.mjs
flutter run -d chrome --dart-define=USE_FIREBASE_EMULATORS=true
```

Sign in with `local-admin@example.com` / `LocalDemo123!`, publish the example schedule, then sign out and register a donor. These credentials work only in the local emulator. For the Android emulator the app uses `10.0.2.2`; physical devices need a reachable development host passed through `--dart-define=FIREBASE_EMULATOR_HOST=YOUR_DEV_HOST`. Keep local emulators on a trusted development network.

## Configure Firebase

1. Install the project-local Firebase tools with `npm.cmd ci` in `tools/firestore-tests`, then sign in from the repository root:

```powershell
node tools/firestore-tests/node_modules/firebase-tools/lib/bin/firebase.js login
```

Use the FlutterFire CLI (`flutterfire configure`) when configuring a new Firebase project. It replaces the example configuration with your own project settings. The project-local Firebase command avoids depending on a global Windows Firebase launcher.
2. Enable Email/Password in Firebase Authentication and create a Firestore database with restricted access.
3. For an existing database, complete the booking audit and reconciliation described below before deploying: these rules intentionally block new bookings from unmigrated profiles. Review `firestore.rules`, then deploy the checked-in rules and indexes to your selected project:

```powershell
node tools/firestore-tests/node_modules/firebase-tools/lib/bin/firebase.js deploy --only firestore --project YOUR_PROJECT_ID
```

4. Create an administrator account. In a trusted environment with Application Default Credentials for your project, preview and grant the role using the checked-in helper:

```powershell
node tools/firestore-tests/admin.mjs grant-admin --project YOUR_PROJECT_ID --email YOUR_EXISTING_LOGIN_EMAIL
node tools/firestore-tests/admin.mjs grant-admin --project YOUR_PROJECT_ID --email YOUR_EXISTING_LOGIN_EMAIL --apply
```

The first command only previews the exact account; the second preserves its other claims and adds `admin: true`. The helper never creates a production account. Firebase CLI sign-in and Admin SDK Application Default Credentials are separate credentials. Do not put a service-account key in this repository or share it in chat. Sign out of the app and back in after changing the claim.
5. Sign in as the administrator. Use **Publish example data and six-day schedule** in the app bar to create example centers, inventory, and dated slots. Existing slots and reservations are preserved. Reopen tabs to refresh after setup.
6. Run `flutter run` and register a donor to exercise the real Firestore flow.

Example data is only a demonstration schedule. Publish actual center-approved schedules and data through a trusted administrative process for any real integration. Administrators can manage slot documents in the Firebase console; donor clients cannot publish schedules or inventory.

See Firebase's [custom claims guide](https://firebase.google.com/docs/auth/admin/custom-claims) for assigning administrator roles.

### Security and existing data

- An email address alone never grants administrator access.
- Donors can create only a profile with zero donation progress. They cannot edit donation totals, badges, or history.
- Donor cancellations can change only status and cancellation time and must release the reserved slot.
- Screening, slot ownership, center details, timestamps, eligibility timestamps when present, and booking locks are validated by Firestore rules.
- Feedback submissions are write-only for donors and readable by administrators in Firestore.
- Legacy appointments without a slot reference can still be cancelled or completed. Existing accounts are blocked from making new reservations until reconciled. New registrations receive booking schema version 1 automatically.
- Audit old accounts with `node tools/firestore-tests/admin.mjs audit --project YOUR_PROJECT_ID`. Preview reconciliation with `migrate-bookings` using the same project flag; add `--apply` only after reviewing the report. The tool preserves a single upcoming appointment, establishes its donor lock, and clears stale locks for donors with no upcoming appointment. It reports duplicate bookings or inconsistent slot reservations and keeps those accounts blocked until an administrator resolves them. It never automatically cancels appointments, reassigns slots, or changes donation totals.
- The checked-in rules are the source of truth. Editing them locally does not change deployed Firebase permissions.

## Architecture

```text
lib/
  main.dart                 Firebase initialization and auth/role routing
  shell.dart                Navigation and alert overlay
  core/                     Themes, transitions, theme extensions
  models/                   Typed donor, booking, center and notification models
  providers/                Auth/session and application state
  services/                 Firestore transactions, auth, optional reminders
  screens/                  Donor flows, support, maps and admin dashboard
  widgets/                  Reusable UI
```

| Technology | Purpose |
| --- | --- |
| Flutter / Dart | Cross-platform UI |
| Provider | State management |
| Firebase Auth | Authentication and trusted admin claim |
| Cloud Firestore | Persistent data and real-time streams |
| flutter_map / latlong2 | OpenStreetMap display |
| flutter_local_notifications / timezone | Optional mobile reminders |
| package_info_plus | Version and build metadata |
| Google Fonts | Typography |

Dependency constraints live in `pubspec.yaml`; reproducible versions live in `pubspec.lock`.

### Firestore collections

| Path | Purpose |
| --- | --- |
| `users/{uid}` | Profile, preferences, booking migration version, admin-managed progress and eligibility |
| `users/{uid}/donationHistory/{appointmentId}` | One record per completed donation |
| `users/{uid}/bookingState/current` | One active booking lock per donor |
| `appointments/{id}` | Owner, center, UTC appointment timestamp, screening answers and status |
| `slots/{id}` | Published center/date/time availability and opaque reservation id |
| `centers/{id}` | Admin-managed center metadata |
| `bloodSupply/{type}` | Admin-managed example inventory |
| `notifications/{uid}/items/{id}` | In-app notifications |
| `feedback/{id}` | Submitted feedback; administrators read it in Firestore |

All center schedules use **Asia/Manila (UTC+8)**, independently of the device time zone. Appointment timestamps include the year; formatted labels are for display only. Each published slot currently accommodates one donor.

## Validation

```powershell
flutter analyze
flutter test --concurrency=1
```

Tests cover reservation conflicts, donor locks, cancellation, repeat completion, screening, eligibility, feedback persistence, date boundaries, stable reminder identifiers, demo booking behavior, and startup without Firebase.

Security rules and actual donor/admin sign-in workflows are tested against the local Auth and Firestore emulators rather than the production project. Node 22 and Java 17 are required by the pinned test tooling:

```powershell
Set-Location tools/firestore-tests
npm.cmd ci
npm.cmd test
```

Narrow-screen widget tests also cover donor, booking, support and admin screens in both themes at enlarged text size. Notification tests verify Android method calls and sign-out cleanup; they do not prove operating-system delivery.

The emulator suite uses only `demo-lifelink`. It checks unauthorized writes, admin claims, atomic bookings, ownership, cancellation, feedback privacy, competing transactions, legacy migration plans, and the full authenticated donor/admin lifecycle.

## Known limitations

- Center distances are stored reference distances, not GPS-derived distances from the current user. The map filter labels this explicitly.
- Inventory percentages, community rankings, and impact counts are example/prototype data, not measured clinical outcomes.
- The screening questionnaire and eligibility interval are prototype rules; final donor screening belongs to donation center staff.
- Reminders require a real Android/iOS device, OS permission, and a booking more than 24 hours ahead. Delivery depends on OS notification and battery settings. Web and desktop do not schedule reminders in this implementation.
- Firebase appointment changes on another device update reminders when this app reconnects; this is not a server push notification service.
- The donor QR is a display feature; there is no integrated center check-in backend.
- Android release builds still require your own signing configuration before distribution.

## Portfolio presentation

Suggested description:

> LifeLink is a Flutter and Firebase blood donation companion prototype. I built donor booking, real-time dashboards, maps, donation history, and an administrator interface using Provider and Cloud Firestore. The booking workflow uses transactions and security rules to protect reservations and donor records.

Before publishing the case study, capture light/dark screenshots of the dashboard, map, booking flow, profile, and admin panel; record a short booking-to-cancellation demonstration; and explain your role, architecture decisions, tradeoffs, and remaining limitations. Do not describe example inventory or estimated impact as real operational outcomes.
