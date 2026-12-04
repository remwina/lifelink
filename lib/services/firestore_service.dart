import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/blood_supply.dart';
import '../models/booking.dart';
import '../models/donation_center.dart';
import '../models/notification_item.dart';
import '../models/user_profile.dart';

/// Central data-access layer for Firestore.
///
/// Firestore schema:
///   users/{uid}
///     ├── (fields: name, email, bloodType, donationsTotal, …)
///     └── donationHistory/{docId}   — sub-collection
///
///   appointments/{docId}            — global collection filtered by userId
///
///   notifications/{uid}/items/{docId}  — per-user sub-collection
///
///   centers/{docId}                 — donation centers (admin-managed)
///
///   bloodSupply/{type}              — blood supply levels (admin-managed)
class FirestoreService {
  final FirebaseFirestore _db;

  FirestoreService({FirebaseFirestore? firestore})
    : _db = firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _slots =>
      _db.collection('slots');

  DocumentReference<Map<String, dynamic>> _bookingLock(String uid) =>
      _users.doc(uid).collection('bookingState').doc('current');

  Stream<List<TimeSlot>> slotsStream(String centerId) => _slots
      .where('centerId', isEqualTo: centerId)
      .snapshots()
      .map(
        (snapshot) => snapshot.docs.map((doc) {
          final data = doc.data();
          return TimeSlot(
            id: doc.id,
            time: data['time'] as String,
            scheduledAt: (data['scheduledAt'] as Timestamp).toDate(),
            available: data['enabled'] == true && data['appointmentId'] == null,
          );
        }).toList()..sort((a, b) => a.scheduledAt!.compareTo(b.scheduledAt!)),
      );

  Future<void> submitFeedback({
    required String uid,
    required String category,
    required String subject,
    required String message,
  }) async {
    await _db.collection('feedback').add({
      'userId': uid,
      'category': category,
      'subject': subject.trim(),
      'message': message.trim(),
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  // ── Collection refs (also exposed for admin screen) ───────────────────────

  CollectionReference<Map<String, dynamic>> get _users =>
      _db.collection('users');

  CollectionReference<Map<String, dynamic>> get centersCollection =>
      _db.collection('centers');

  CollectionReference<Map<String, dynamic>> get bloodSupplyCollection =>
      _db.collection('bloodSupply');

  CollectionReference<Map<String, dynamic>> get _centers => centersCollection;

  CollectionReference<Map<String, dynamic>> get _bloodSupply =>
      bloodSupplyCollection;

  CollectionReference<Map<String, dynamic>> get _appointments =>
      _db.collection('appointments');

  CollectionReference<Map<String, dynamic>> _notificationsFor(String uid) =>
      _db.collection('notifications').doc(uid).collection('items');

  CollectionReference<Map<String, dynamic>> _historyFor(String uid) =>
      _users.doc(uid).collection('donationHistory');

  // ── User profile ───────────────────────────────────────────────────────────

  /// Creates the Firestore document for a brand-new user and seeds their data.
  Future<void> createUserProfile(UserProfile profile) async {
    final batch = _db.batch();

    final initialProfile = profile.toFirestore()
      ..remove('challenges')
      ..remove('badges');
    // Initial progress is derived from zero stats; clients cannot award themselves badges.
    batch.set(_users.doc(profile.uid), {
      ...initialProfile,
      'createdAt': FieldValue.serverTimestamp(),
      'bookingSchemaVersion': 1,
    });

    // Seed notifications
    for (final n in seedNotifications) {
      batch.set(_notificationsFor(profile.uid).doc(), n);
    }

    await batch.commit();
  }

  /// Fetches a user profile + donation history in a single call.
  Future<UserProfile?> getUserProfile(String uid) async {
    final docSnap = await _users.doc(uid).get();
    if (!docSnap.exists) return null;

    final profile = UserProfile.fromFirestore(docSnap);
    final history = await getDonationHistory(uid);
    return profile.copyWith(history: history);
  }

  /// Real-time stream of the user document (without history sub-collection).
  Stream<UserProfile?> userProfileStream(String uid) {
    return _users.doc(uid).snapshots().map((snap) {
      if (!snap.exists) return null;
      return UserProfile.fromFirestore(snap);
    });
  }

  /// Updates only the specified fields on the user document.
  Future<void> updateUserProfile(
    String uid,
    Map<String, dynamic> fields,
  ) async {
    await _users.doc(uid).update({
      ...fields,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  // ── Donation history ───────────────────────────────────────────────────────

  Future<List<DonationHistory>> getDonationHistory(String uid) async {
    // Order by the server timestamp field, falling back gracefully
    final snap = await _historyFor(
      uid,
    ).orderBy('donatedAt', descending: true).limit(20).get();
    return snap.docs.map(DonationHistory.fromFirestore).toList();
  }

  Future<void> addDonationHistory(String uid, DonationHistory entry) async {
    await _historyFor(uid).add(entry.toFirestore());
  }

  // ── Appointments ───────────────────────────────────────────────────────────

  /// Reserve one published center slot and one active appointment per donor.
  Future<String> createAppointment(Appointment appointment) async {
    final ref = _appointments.doc();
    final slotRef = _slots.doc(appointment.slotId);
    final lockRef = _bookingLock(appointment.userId);
    await _db.runTransaction((tx) async {
      final slot = await tx.get(slotRef);
      final lock = await tx.get(lockRef);
      final user = await tx.get(_users.doc(appointment.userId));
      final center = await tx.get(_centers.doc(appointment.centerId));
      if (lock.exists) {
        throw StateError('You already have an upcoming appointment.');
      }
      final data = slot.data();
      if (data == null ||
          data['enabled'] != true ||
          data['appointmentId'] != null ||
          data['centerId'] != appointment.centerId ||
          appointment.scheduledAt == null ||
          !(data['scheduledAt'] as Timestamp).toDate().isAtSameMomentAs(
            appointment.scheduledAt!,
          ) ||
          !appointment.scheduledAt!.isAfter(DateTime.now())) {
        throw StateError(
          'This slot is no longer available. Please choose another.',
        );
      }
      if (user.data()?['bookingSchemaVersion'] != 1) {
        throw StateError(
          'Your account needs a booking update. Please contact an administrator.',
        );
      }
      final nextEligible = user.data()?['nextEligibleAt'] as Timestamp?;
      if (nextEligible != null &&
          appointment.scheduledAt!.isBefore(nextEligible.toDate())) {
        throw StateError(
          'Please choose a date after your next eligibility date.',
        );
      }
      if (!user.exists ||
          !center.exists ||
          center.data()!['slotStatus'] == 'full') {
        throw StateError('This donation center is not accepting bookings.');
      }
      if (!screenerQuestions.every(
        (q) => appointment.questionnaire[q.id] == true,
      )) {
        throw StateError(
          'Please complete the screening questions before booking.',
        );
      }
      tx.set(ref, appointment.toFirestore());
      tx.update(slotRef, {'appointmentId': ref.id});
      tx.set(lockRef, {'appointmentId': ref.id});
    });
    return ref.id;
  }

  Future<void> cancelAppointment(String appointmentId) async {
    final ref = _appointments.doc(appointmentId);
    await _db.runTransaction((tx) async {
      final snapshot = await tx.get(ref);
      if (!snapshot.exists) throw StateError('Appointment not found.');
      final appointment = Appointment.fromFirestore(snapshot);
      if (appointment.status == AppointmentStatus.cancelled) return;
      if (appointment.status != AppointmentStatus.upcoming) {
        throw StateError('Only upcoming appointments can be cancelled.');
      }
      final lockRef = _bookingLock(appointment.userId);
      final lock = await tx.get(lockRef);
      final slotRef = appointment.slotId.isEmpty
          ? null
          : _slots.doc(appointment.slotId);
      final slot = slotRef == null ? null : await tx.get(slotRef);
      tx.update(ref, {
        'status': 'cancelled',
        'cancelledAt': FieldValue.serverTimestamp(),
      });
      if (lock.data()?['appointmentId'] == appointmentId) tx.delete(lockRef);
      if (slot?.data()?['appointmentId'] == appointmentId) {
        tx.update(slotRef!, {'appointmentId': null});
      }
    });
  }

  /// Marks an appointment as completed and atomically updates the donor's
  /// stats: donationsTotal++, livesHelped += 3, bloodGivenL += 0.45,
  /// streakCount++, nextEligibleDate (56 days from now), and adds a
  /// donationHistory entry.
  Future<void> completeAppointment(Appointment appointment) async {
    const double volumeL = 0.45;
    const int livesPerDonation = 3;
    const int eligibilityDays = 56;

    final now = DateTime.now();
    final eligible = now.add(const Duration(days: eligibilityDays));
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final eligibleStr =
        '${months[eligible.month - 1]} ${eligible.day}, ${eligible.year}';

    final appointmentRef = _appointments.doc(appointment.id);
    await _db.runTransaction((tx) async {
      // Read fresh persisted state on every retry. A repeated completion is a no-op.
      final snapshot = await tx.get(appointmentRef);
      if (!snapshot.exists) throw StateError('Appointment not found.');
      final current = Appointment.fromFirestore(snapshot);
      if (current.status == AppointmentStatus.completed) return;
      if (current.status != AppointmentStatus.upcoming) {
        throw StateError('Only upcoming appointments can be completed.');
      }
      if (current.scheduledAt != null && current.scheduledAt!.isAfter(now)) {
        throw StateError('This appointment has not started yet.');
      }
      final userRef = _users.doc(current.userId);
      final user = await tx.get(userRef);
      final lockRef = _bookingLock(current.userId);
      final lock = await tx.get(lockRef);
      if (!user.exists) throw StateError('Donor profile not found.');
      final data = user.data()!;
      final donationsTotal = (data['donationsTotal'] as num? ?? 0).toInt() + 1;
      final livesHelped =
          (data['livesHelped'] as num? ?? 0).toInt() + livesPerDonation;
      final streakCount = (data['streakCount'] as num? ?? 0).toInt() + 1;
      tx.update(appointmentRef, {
        'status': 'completed',
        'completedAt': FieldValue.serverTimestamp(),
      });
      tx.update(userRef, {
        'donationsTotal': donationsTotal,
        'livesHelped': livesHelped,
        'bloodGivenL': (data['bloodGivenL'] as num? ?? 0).toDouble() + volumeL,
        'streakCount': streakCount,
        'nextEligibleDate': eligibleStr,
        'daysUntilEligible': eligibilityDays,
        'nextEligibleAt': Timestamp.fromDate(eligible),
        'updatedAt': FieldValue.serverTimestamp(),
        ..._milestones(donationsTotal, livesHelped, streakCount),
      });
      tx.set(_historyFor(current.userId).doc(current.id), {
        'center': current.centerName,
        'type': 'Whole Blood',
        'volumeL': volumeL,
        'date': current.date,
        'donatedAt': FieldValue.serverTimestamp(),
      });
      if (lock.data()?['appointmentId'] == current.id) tx.delete(lockRef);
    });
  }

  Map<String, dynamic> _milestones(
    int donationsTotal,
    int livesHelped,
    int streakCount,
  ) {
    // Update challenges
    final challenges = [
      {
        'title': 'First Drop',
        'description': 'Complete your first donation',
        'current': donationsTotal.clamp(0, 1),
        'target': 1,
        'reward': '🩸 First Drop Badge',
        'completed': donationsTotal >= 1,
      },
      {
        'title': 'Frequent Donor',
        'description': 'Complete 5 donations',
        'current': donationsTotal.clamp(0, 5),
        'target': 5,
        'reward': '🏆 Gold Badge',
        'completed': donationsTotal >= 5,
      },
      {
        'title': 'Community Hero',
        'description': 'Help 50 lives through donations',
        'current': livesHelped.clamp(0, 50),
        'target': 50,
        'reward': '🌟 Hero Badge',
        'completed': livesHelped >= 50,
      },
    ];

    // Update badges
    final badges = [
      {'emoji': '🩸', 'label': 'First Drop', 'earned': donationsTotal >= 1},
      {'emoji': '🔥', 'label': '4-Streak', 'earned': streakCount >= 4},
      {'emoji': '⭐', 'label': '10 Donations', 'earned': donationsTotal >= 10},
      {'emoji': '🏆', 'label': 'Life Saver', 'earned': livesHelped >= 15},
      {'emoji': '🌟', 'label': 'Hero', 'earned': livesHelped >= 50},
      {'emoji': '💎', 'label': 'Elite', 'earned': donationsTotal >= 25},
    ];

    return {'challenges': challenges, 'badges': badges};
  }

  /// Real-time stream of upcoming appointments for a user.
  Stream<List<Appointment>> appointmentsStream(String uid) {
    return _appointments
        .where('userId', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map(Appointment.fromFirestore).toList());
  }

  // ── Notifications ──────────────────────────────────────────────────────────

  Stream<List<NotificationItem>> notificationsStream(String uid) {
    return _notificationsFor(uid)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map(NotificationItem.fromFirestore).toList());
  }

  Future<List<NotificationItem>> getNotifications(String uid) async {
    final snap = await _notificationsFor(
      uid,
    ).orderBy('createdAt', descending: true).get();
    return snap.docs.map(NotificationItem.fromFirestore).toList();
  }

  Future<void> markNotificationRead(String uid, String notificationId) async {
    await _notificationsFor(uid).doc(notificationId).update({'isRead': true});
  }

  Future<void> deleteNotification(String uid, String notificationId) async {
    await _notificationsFor(uid).doc(notificationId).delete();
  }

  Future<void> markAllNotificationsRead(String uid) async {
    final snap = await _notificationsFor(
      uid,
    ).where('isRead', isEqualTo: false).get();
    final batch = _db.batch();
    for (final doc in snap.docs) {
      batch.update(doc.reference, {'isRead': true});
    }
    await batch.commit();
  }

  // ── Donation centers ───────────────────────────────────────────────────────

  /// One-time fetch of all donation centers.
  Future<List<DonationCenter>> getCenters() async {
    final snap = await _centers.orderBy('distanceKm').get();
    return snap.docs.map(DonationCenter.fromFirestore).toList();
  }

  /// Real-time stream of donation centers.
  Stream<List<DonationCenter>> centersStream() {
    return _centers
        .orderBy('distanceKm')
        .snapshots()
        .map((snap) => snap.docs.map(DonationCenter.fromFirestore).toList());
  }

  // ── Blood supply ───────────────────────────────────────────────────────────

  /// Real-time stream of blood supply levels.
  Stream<List<BloodSupplyEntry>> bloodSupplyStream() {
    return _bloodSupply.snapshots().map(
      (snap) => snap.docs.map(BloodSupplyEntry.fromFirestore).toList(),
    );
  }

  // ── Admin analytics ─────────────────────────────────────────────────────────

  /// One-time fetch of all user documents.
  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  getAllUsers() async {
    final snap = await _users.get();
    return snap.docs;
  }

  /// One-time fetch of all appointment documents.
  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  getAllAppointments() async {
    final snap = await _appointments.get();
    return snap.docs;
  }

  // ── One-time seeding ───────────────────────────────────────────────────────

  /// Explicit administrator action: publish example slots for the next six days.
  Future<void> prepareDemoSchedule() async {
    await seedCentersIfEmpty();
    await seedBloodSupplyIfEmpty();
    for (final center in await getCenters()) {
      for (final day in bookingDays()) {
        for (final template in availableSlots.where((slot) => slot.available)) {
          final instant = slotInstant(day, template.time);
          final ref = _slots.doc(scheduleId(center.id, instant));
          await _db.runTransaction((tx) async {
            final existing = await tx.get(ref);
            if (!existing.exists) {
              tx.set(ref, {
                'centerId': center.id,
                'time': template.time,
                'scheduledAt': Timestamp.fromDate(instant),
                'enabled': true,
                'appointmentId': null,
              });
            }
          });
        }
      }
    }
  }

  /// Writes centers to Firestore if the collection is empty.
  /// Safe to call on every app start — only seeds once.
  Future<void> seedCentersIfEmpty() async {
    final snap = await _centers.limit(1).get();
    if (snap.docs.isNotEmpty) return;

    final batch = _db.batch();
    for (final c in seedCenters) {
      batch.set(_centers.doc(), c);
    }
    await batch.commit();
  }

  /// Writes blood supply levels to Firestore if the collection is empty.
  Future<void> seedBloodSupplyIfEmpty() async {
    final snap = await _bloodSupply.limit(1).get();
    if (snap.docs.isNotEmpty) return;

    final batch = _db.batch();
    for (final entry in seedBloodSupply) {
      // Use the blood type as document id so admins can find it easily
      batch.set(_bloodSupply.doc(entry['type'] as String), entry);
    }
    await batch.commit();
  }
}
