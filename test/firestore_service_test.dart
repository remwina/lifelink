import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifelink/models/booking.dart';
import 'package:lifelink/services/firestore_service.dart';

void main() {
  late FakeFirebaseFirestore db;
  late FirestoreService service;
  late DateTime instant;

  Appointment appointment({String uid = 'donor', String slot = 'slot'}) =>
      Appointment(
        id: '',
        userId: uid,
        centerId: 'center',
        centerName: 'Center',
        centerAddress: 'Manila',
        date: 'Dec 5, 2026',
        time: '8:00 AM',
        slotId: slot,
        scheduledAt: instant,
        questionnaire: {
          for (final question in screenerQuestions) question.id: true,
        },
      );

  setUp(() async {
    db = FakeFirebaseFirestore();
    service = FirestoreService(firestore: db);
    instant = DateTime.now().toUtc().add(const Duration(days: 2));
    await db.doc('users/donor').set({
      'bookingSchemaVersion': 1,
      'donationsTotal': 0,
      'livesHelped': 0,
      'bloodGivenL': 0.0,
      'streakCount': 0,
    });
    await db.doc('users/other').set({
      'bookingSchemaVersion': 1,
      'donationsTotal': 0,
    });
    await db.doc('centers/center').set({
      'name': 'Center',
      'address': 'Manila',
      'slotStatus': 'open',
    });
    for (final id in ['slot', 'second']) {
      await db.doc('slots/$id').set({
        'centerId': 'center',
        'time': '8:00 AM',
        'scheduledAt': Timestamp.fromDate(instant),
        'enabled': true,
        'appointmentId': null,
      });
    }
  });

  test('reserves a slot and rejects a competing donor', () async {
    final id = await service.createAppointment(appointment());
    expect((await db.doc('slots/slot').get()).data()!['appointmentId'], id);
    expect(
      (await db.doc('users/donor/bookingState/current').get())
          .data()!['appointmentId'],
      id,
    );
    await expectLater(
      service.createAppointment(appointment(uid: 'other')),
      throwsStateError,
    );
    expect((await db.collection('appointments').get()).docs, hasLength(1));
  });

  test('one donor cannot hold two active bookings', () async {
    await service.createAppointment(appointment());
    await expectLater(
      service.createAppointment(appointment(slot: 'second')),
      throwsStateError,
    );
    expect(
      (await db.doc('slots/second').get()).data()!['appointmentId'],
      isNull,
    );
  });

  test(
    'cancellation releases the slot and donor lock; repeat cancellation is safe',
    () async {
      final id = await service.createAppointment(appointment());
      await service.cancelAppointment(id);
      await service.cancelAppointment(id);
      expect(
        (await db.doc('slots/slot').get()).data()!['appointmentId'],
        isNull,
      );
      expect(
        (await db.doc('users/donor/bookingState/current').get()).exists,
        isFalse,
      );
      await service.createAppointment(appointment(uid: 'other'));
    },
  );

  test(
    'repeated completion updates totals, badges and history exactly once',
    () async {
      final id = await service.createAppointment(appointment());
      await db.doc('appointments/$id').update({
        'scheduledAt': Timestamp.fromDate(
          DateTime.now().subtract(const Duration(hours: 1)),
        ),
      });
      final saved = Appointment.fromFirestore(
        await db.doc('appointments/$id').get(),
      );
      await service.completeAppointment(saved);
      await service.completeAppointment(saved);
      final user = (await db.doc('users/donor').get()).data()!;
      expect(user['donationsTotal'], 1);
      expect(user['livesHelped'], 3);
      expect(user['bloodGivenL'], 0.45);
      expect((user['badges'] as List).first['earned'], isTrue);
      expect(
        (await db.collection('users/donor/donationHistory').get()).docs,
        hasLength(1),
      );
      expect(
        (await db.doc('users/donor/bookingState/current').get()).exists,
        isFalse,
      );
    },
  );

  test('cannot complete a future or cancelled appointment', () async {
    final id = await service.createAppointment(appointment());
    final saved = Appointment.fromFirestore(
      await db.doc('appointments/$id').get(),
    );
    await expectLater(service.completeAppointment(saved), throwsStateError);
    await service.cancelAppointment(id);
    await expectLater(service.completeAppointment(saved), throwsStateError);
    expect((await db.doc('users/donor').get()).data()!['donationsTotal'], 0);
  });

  test(
    'closed centers, incomplete screening and eligibility dates reject booking',
    () async {
      await db.doc('centers/center').update({'slotStatus': 'full'});
      await expectLater(
        service.createAppointment(appointment()),
        throwsStateError,
      );
      await db.doc('centers/center').update({'slotStatus': 'open'});
      final incomplete = Appointment(
        id: '',
        userId: 'donor',
        centerId: 'center',
        centerName: 'Center',
        centerAddress: 'Manila',
        date: 'Dec 5, 2026',
        time: '8:00 AM',
        slotId: 'slot',
        scheduledAt: instant,
      );
      await expectLater(
        service.createAppointment(incomplete),
        throwsStateError,
      );
      await db.doc('users/donor').update({
        'nextEligibleAt': Timestamp.fromDate(
          instant.add(const Duration(days: 1)),
        ),
      });
      await expectLater(
        service.createAppointment(appointment()),
        throwsStateError,
      );
      expect((await db.collection('appointments').get()).docs, isEmpty);
    },
  );

  test('feedback persists the actual submitted content', () async {
    await service.submitFeedback(
      uid: 'donor',
      category: 'Bug Report',
      subject: ' Booking ',
      message: ' Please fix this. ',
    );
    final feedback = (await db.collection('feedback').get()).docs.single.data();
    expect(feedback['subject'], 'Booking');
    expect(feedback['message'], 'Please fix this.');
    expect(feedback['userId'], 'donor');
  });
}
