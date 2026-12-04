import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifelink/models/booking.dart';
import 'package:lifelink/services/reminder_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');

  test(
    'mobile channel schedules in Manila time and cleans up after cancellation, disable and sign-out',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      final calls = <MethodCall>[];
      Completer<void>? pauseSchedule;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'zonedSchedule' && pauseSchedule != null) {
              await pauseSchedule.future;
            }
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });
      expect(await ReminderService.requestPermission(), isTrue);
      final when = DateTime.now().toUtc().add(const Duration(days: 3));
      final appointment = Appointment(
        id: 'reminder-booking',
        userId: 'donor',
        centerName: 'Center',
        centerAddress: 'Manila',
        centerId: 'center',
        date: 'Display only',
        time: '8:00 AM',
        scheduledAt: when,
      );
      await ReminderService.sync([appointment], enabled: true);
      final scheduled = calls.lastWhere(
        (call) => call.method == 'zonedSchedule',
      );
      expect(scheduled.arguments['timeZoneName'], 'Asia/Manila');
      expect(
        scheduled.arguments['id'],
        ReminderService.notificationId(appointment.id),
      );
      calls.clear();
      await ReminderService.sync(
        [],
        enabled: true,
      ); // Cancelled booking disappears from the feed.
      expect(calls.map((call) => call.method), ['cancelAll']);
      calls.clear();
      await ReminderService.sync([appointment], enabled: false);
      expect(calls.map((call) => call.method), ['cancelAll']);

      // Simulate sign-out while the native scheduler is still processing a request.
      calls.clear();
      pauseSchedule = Completer<void>();
      final scheduling = ReminderService.sync([appointment], enabled: true);
      while (!calls.any((call) => call.method == 'zonedSchedule')) {
        await Future<void>.delayed(Duration.zero);
      }
      final signOut = ReminderService.sync([], enabled: false);
      pauseSchedule.complete();
      await Future.wait([scheduling, signOut]);
      expect(calls.last.method, 'cancelAll');
    },
  );
}
