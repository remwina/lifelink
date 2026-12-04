import 'dart:async';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifelink/models/booking.dart';
import 'package:lifelink/models/blood_supply.dart';
import 'package:lifelink/models/donation_center.dart';
import 'package:lifelink/models/notification_item.dart';
import 'package:lifelink/models/user_profile.dart';
import 'package:lifelink/providers/app_provider.dart';
import 'package:lifelink/services/firestore_service.dart';

class RecoverableService extends FirestoreService {
  bool failCenters = true;
  bool pendingProfile = false;
  bool pendingSlots = false;
  int writes = 0;
  RecoverableService() : super(firestore: FakeFirebaseFirestore());
  static const center = DonationCenter(
    id: 'center',
    name: 'Center',
    address: 'Manila',
    hours: 'Open',
    distanceKm: 1,
    slotStatus: SlotStatus.open,
    lat: 14.5,
    lng: 120.9,
  );
  @override
  Stream<UserProfile?> userProfileStream(String uid) => pendingProfile
      ? const Stream.empty()
      : Stream.value(
          UserProfile(
            uid: uid,
            name: 'Donor',
            email: 'donor@example.com',
            bloodType: 'O+',
          ),
        );
  @override
  Future<List<DonationHistory>> getDonationHistory(String uid) async => [];
  @override
  Stream<List<DonationCenter>> centersStream() => failCenters
      ? Stream.error(StateError('Offline'))
      : Stream.value([center]);
  @override
  Stream<List<NotificationItem>> notificationsStream(String uid) =>
      Stream.value([]);
  @override
  Stream<List<BloodSupplyEntry>> bloodSupplyStream() => Stream.value([]);
  @override
  Stream<List<Appointment>> appointmentsStream(String uid) => Stream.value([]);
  @override
  Stream<List<TimeSlot>> slotsStream(String centerId) =>
      pendingSlots ? const Stream.empty() : Stream.value([]);
  @override
  Future<String> createAppointment(Appointment appointment) async {
    writes++;
    return 'booking';
  }
}

void main() {
  testWidgets(
    'failed center loading is visible and retry recovers booking readiness',
    (tester) async {
      final service = RecoverableService();
      final provider = AppProvider(service: service)..startSession('donor');
      addTearDown(provider.dispose);
      await tester.pump();
      expect(provider.centersError, contains('could not be loaded'));
      expect(provider.bookingDataReady, isFalse);
      service.failCenters = false;
      provider.retrySession();
      await tester.pump();
      expect(provider.sessionError, isNull);
      expect(provider.centers, hasLength(1));
      expect(provider.bookingDataReady, isTrue);
    },
  );

  testWidgets(
    'missing profiles and silent slot streams time out instead of spinning forever',
    (tester) async {
      final service = RecoverableService()
        ..failCenters = false
        ..pendingProfile = true
        ..pendingSlots = true;
      final provider = AppProvider(
        service: service,
        loadTimeout: const Duration(seconds: 1),
      )..startSession('donor');
      addTearDown(provider.dispose);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(provider.user, isNull);
      expect(provider.userLoading, isFalse);
      expect(provider.slotsLoading, isFalse);
      expect(provider.sessionError, contains('profile'));
      expect(provider.slotsError, contains('Available times'));
      service.pendingProfile = false;
      service.pendingSlots = false;
      provider.retrySession();
      await tester.pump();
      expect(provider.sessionError, isNull);
      expect(provider.slotsError, isNull);
    },
  );

  testWidgets('sign-out cancels pending timeouts and clears errors', (
    tester,
  ) async {
    final service = RecoverableService()..pendingProfile = true;
    final provider = AppProvider(
      service: service,
      loadTimeout: const Duration(seconds: 1),
    )..startSession('donor');
    addTearDown(provider.dispose);
    await tester.pump();
    provider.clearSession();
    await tester.pump(const Duration(seconds: 2));
    expect(provider.sessionError, isNull);
    expect(provider.user, isNull);
    expect(provider.centers, isEmpty);
  });
}
