import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../models/booking.dart';

/// Optional device reminders. Web/desktop have no scheduled-reminder support here.
class ReminderService {
  ReminderService._();
  static final _notifications = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static int _generation = 0;
  static Future<void> _syncQueue = Future.value();
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static Future<void> initialize() async {
    if (!supported || _initialized) return;
    tzdata.initializeTimeZones();
    await _notifications.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
    _initialized = true;
  }

  static Future<bool> requestPermission() async {
    if (!supported) return false;
    try {
      await initialize();
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await _notifications
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.requestNotificationsPermission() ??
            false;
      }
      return await _notifications
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, badge: true, sound: true) ??
          false;
    } catch (error) {
      debugPrint('Notification permission unavailable: $error');
      return false;
    }
  }

  /// Stable across app restarts; Dart's Object.hash is intentionally not used.
  static int notificationId(String appointmentId) {
    var value = 0;
    for (final code in appointmentId.codeUnits) {
      value = (value * 31 + code) & 0x7fffffff;
    }
    return value;
  }

  static DateTime? reminderAt(Appointment appointment) =>
      appointment.scheduledAt?.subtract(const Duration(hours: 24));

  /// Reconcile this device's reminders after bookings, preferences or auth change.
  static Future<void> sync(
    List<Appointment> appointments, {
    required bool enabled,
  }) async {
    final generation = ++_generation;
    if (!supported) return;
    // Serialize native calls so a stale sync cannot cancel newer reminders.
    _syncQueue = _syncQueue.then((_) async {
      if (generation != _generation) return;
      try {
        await initialize();
        if (generation != _generation) return;
        await _notifications.cancelAll();
        for (final appointment in appointments) {
          if (generation != _generation) return;
          final when = reminderAt(appointment);
          if (!enabled ||
              appointment.status != AppointmentStatus.upcoming ||
              when == null ||
              !when.isAfter(DateTime.now())) {
            continue;
          }
          await _notifications.zonedSchedule(
            id: notificationId(appointment.id),
            title: 'Your donation appointment is tomorrow',
            body:
                '${appointment.centerName} at ${appointment.time} (Manila time).',
            scheduledDate: tz.TZDateTime.from(
              when,
              tz.getLocation('Asia/Manila'),
            ),
            notificationDetails: const NotificationDetails(
              android: AndroidNotificationDetails(
                'appointments',
                'Appointment reminders',
                channelDescription:
                    'Reminders 24 hours before a donation appointment',
              ),
              iOS: DarwinNotificationDetails(),
            ),
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          );
        }
      } catch (error) {
        debugPrint('Could not update device reminders: $error');
      }
    });
    await _syncQueue;
  }
}
