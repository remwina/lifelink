import 'package:flutter_test/flutter_test.dart';
import 'package:lifelink/models/booking.dart';
import 'package:lifelink/providers/app_provider.dart';
import 'package:lifelink/services/reminder_service.dart';

void main() {
  test('Manila slots retain year and timezone across New Year', () {
    final days = bookingDays(now: DateTime.utc(2026, 12, 31));
    expect(bookingDateLabel(days.first), 'Fri, Jan 1, 2027');
    expect(slotInstant(days.first, '8:00 AM'), DateTime.utc(2027, 1, 1));
    expect(slotInstant(days.first, '12:00 PM'), DateTime.utc(2027, 1, 1, 4));
    expect(slotInstant(days.first, '12:00 AM'), DateTime.utc(2026, 12, 31, 16));
  });

  test(
    'demo bookings keep unique ids and release their reserved slot on cancellation',
    () async {
      final provider = AppProvider(demoMode: true)..startSession('demo-donor');
      addTearDown(provider.dispose);
      provider.selectSlot(
        provider.slotsForSelectedDate.firstWhere((s) => s.available),
      );
      await provider.confirmBooking('demo-donor');
      expect(provider.appointments, isEmpty); // A screener cannot be bypassed.
      for (final question in screenerQuestions) {
        provider.setScreenerAnswer(question.id, true);
      }
      await provider.confirmBooking('demo-donor');
      final first = provider.appointments.single;
      await provider.confirmBooking('demo-donor');
      expect(provider.appointments, hasLength(1));
      expect(first.id, isNotEmpty);
      expect(first.questionnaire, hasLength(5));
      await provider.cancelAppointment(first.id);
      expect(
        provider.slotsForSelectedDate
            .firstWhere((s) => s.id == first.slotId)
            .available,
        isTrue,
      );
      provider.resetBooking();
      provider.selectCenter(provider.centers.first);
      provider.selectSlot(
        provider.slotsForSelectedDate.firstWhere((s) => s.available),
      );
      for (final question in screenerQuestions) {
        provider.setScreenerAnswer(question.id, true);
      }
      await provider.confirmBooking('demo-donor');
      expect(provider.appointments, hasLength(2));
      expect(provider.appointments.first.id, isNot(first.id));
    },
  );

  test('reminders use stable ids and the saved timestamp', () {
    final when = DateTime.utc(2027, 1, 1);
    final appointment = Appointment(
      id: 'booking-123',
      userId: 'donor',
      centerName: 'Center',
      centerAddress: 'Manila',
      centerId: 'center',
      date: 'Jan 1, 2027',
      time: '8:00 AM',
      scheduledAt: when,
    );
    expect(ReminderService.notificationId(appointment.id), 336750270);
    expect(
      ReminderService.reminderAt(appointment),
      when.subtract(const Duration(hours: 24)),
    );
  });
}
