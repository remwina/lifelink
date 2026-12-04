import 'dart:async';
import 'package:flutter/material.dart';
import '../models/blood_supply.dart';
import '../models/booking.dart';
import '../models/donation_center.dart';
import '../models/notification_item.dart';
import '../models/user_profile.dart';
import '../services/firestore_service.dart';
import '../services/reminder_service.dart';

class AppProvider extends ChangeNotifier {
  final bool demoMode;
  String? _sessionUid;
  late final FirestoreService _db;

  final Duration loadTimeout;
  final Map<String, Timer> _loadTimers = {};
  final Map<String, String> _loadErrors = {};
  int _sessionVersion = 0;
  bool _appointmentsLoading = false;

  AppProvider({
    this.demoMode = false,
    FirestoreService? service,
    this.loadTimeout = const Duration(seconds: 12),
  }) {
    if (!demoMode) _db = service ?? FirestoreService();
  }

  String? get sessionError =>
      _loadErrors.entries
          .where((entry) => entry.key != 'slots')
          .map((entry) => entry.value)
          .firstOrNull ??
      (_user != null && _user!.bookingSchemaVersion != 1
          ? 'Your account needs a booking update before you can book. Contact an administrator.'
          : null);
  String? get centersError => _loadErrors['centers'];
  bool get bookingDataReady =>
      demoMode ||
      (_user != null &&
          _user!.bookingSchemaVersion == 1 &&
          !_userLoading &&
          !_centersLoading &&
          !_appointmentsLoading &&
          !['profile', 'centers', 'appointments'].any(_loadErrors.containsKey));

  bool _isCurrent(int version) =>
      !_disposed && _sessionUid != null && version == _sessionVersion;

  void _beginLoad(String key, String message) {
    _loadTimers.remove(key)?.cancel();
    _loadErrors.remove(key);
    final version = _sessionVersion;
    _loadTimers[key] = Timer(loadTimeout, () {
      if (!_isCurrent(version)) return;
      _failedLoad(key, message);
      if (key == 'profile') _userLoading = false;
      if (key == 'centers') _centersLoading = false;
      if (key == 'appointments') _appointmentsLoading = false;
      if (key == 'bloodSupply') _bloodSupplyLoading = false;
      if (key == 'slots') {
        _slotsLoading = false;
        _slotsError = message;
      }
      notifyListeners();
    });
  }

  void _loaded(String key) {
    _loadTimers.remove(key)?.cancel();
    _loadErrors.remove(key);
  }

  void _failedLoad(String key, String message) {
    _loadTimers.remove(key)?.cancel();
    _loadErrors[key] = message;
  }

  void retrySession() {
    final uid = _sessionUid;
    if (uid != null && !demoMode) startSession(uid);
  }

  void retrySlots() {
    final center = _selectedCenter;
    if (center == null) return;
    _listenToSlots(center.id);
    notifyListeners();
  }

  bool get remindersEnabled => _user?.remindersEnabled ?? false;

  void _syncReminders() {
    if (!demoMode) {
      ReminderService.sync(_appointments, enabled: remindersEnabled);
    }
  }

  Future<bool> setRemindersEnabled(bool enabled) async {
    final user = _user;
    if (user == null || demoMode) return false;
    if (enabled && !await ReminderService.requestPermission()) return false;
    try {
      await _db.updateUserProfile(user.uid, {'remindersEnabled': enabled});
      if (_disposed || _user?.uid != user.uid) return false;
      _user = _user!.copyWith(remindersEnabled: enabled);
      _syncReminders();
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── Dark Mode ──────────────────────────────────────────────────────────────
  bool _isDarkMode = false;
  bool get isDarkMode => _isDarkMode;

  void toggleDarkMode() {
    _isDarkMode = !_isDarkMode;
    debugPrint('🌙 Dark mode toggled: $_isDarkMode');
    notifyListeners();
  }

  // ── Navigation ─────────────────────────────────────────────────────────────
  int _currentIndex = 0;
  int get currentIndex => _currentIndex;

  void setIndex(int i) {
    _currentIndex = i;
    notifyListeners();
  }

  // ── Pulse Alert overlay ────────────────────────────────────────────────────
  bool _pulseAlertVisible = false;
  bool get pulseAlertVisible => _pulseAlertVisible;

  void showPulseAlert() {
    _pulseAlertVisible = true;
    notifyListeners();
  }

  void dismissPulseAlert() {
    _pulseAlertVisible = false;
    notifyListeners();
  }

  // ── User profile ───────────────────────────────────────────────────────────
  UserProfile? _user;
  UserProfile? get user => _user;

  bool _userLoading = false;
  bool get userLoading => _userLoading;

  StreamSubscription<UserProfile?>? _userSub;

  void listenToUser(String uid) {
    _userSub?.cancel();
    _userLoading = true;
    notifyListeners();

    final version = _sessionVersion;
    _beginLoad(
      'profile',
      'Your donor profile could not be loaded. Check your connection and retry.',
    );

    _userSub = _db
        .userProfileStream(uid)
        .listen(
          (profile) async {
            if (!_isCurrent(version) || _sessionUid != uid) return;
            if (profile == null) {
              // Document doesn't exist yet — wait for it
              return;
            }
            List<DonationHistory> history = [];
            try {
              history = await _db.getDonationHistory(uid);
            } catch (_) {}
            if (!_isCurrent(version) || _sessionUid != uid) return;
            _loaded('profile');
            _user = profile.copyWith(history: history);
            _syncReminders();
            _userLoading = false;
            notifyListeners();
          },
          onError: (Object error) {
            if (!_isCurrent(version) || _sessionUid != uid) return;
            debugPrint('AppProvider: userProfileStream error: $error');
            _userLoading = false;
            _failedLoad(
              'profile',
              'Your donor profile could not be loaded. Check your connection and retry.',
            );
            notifyListeners();
          },
        );
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    for (final timer in _loadTimers.values) {
      timer.cancel();
    }
    _loadTimers.clear();
    _sessionUid = null;
    _userSub?.cancel();
    _notifSub?.cancel();
    _centersSub?.cancel();
    _bloodSupplySub?.cancel();
    _appointmentsSub?.cancel();
    _slotsSub?.cancel();
    super.dispose();
  }

  Future<void> refreshUserHistory(String uid) async {
    if (_user == null) return;
    try {
      final history = await _db.getDonationHistory(uid);
      if (_disposed || _sessionUid != uid || _user == null) return;
      _user = _user!.copyWith(history: history);
      notifyListeners();
    } catch (_) {}
  }

  // ── Notifications ──────────────────────────────────────────────────────────
  List<NotificationItem> _notifications = [];
  List<NotificationItem> get notifications => _notifications;
  int get unreadCount => _notifications.where((n) => !n.isRead).length;

  StreamSubscription<List<NotificationItem>>? _notifSub;

  void listenToNotifications(String uid) {
    final version = _sessionVersion;
    _beginLoad(
      'notifications',
      'Alerts could not be loaded. Check your connection and retry.',
    );
    _notifSub?.cancel();
    _notifSub = _db
        .notificationsStream(uid)
        .listen(
          (items) {
            if (_disposed || _sessionUid != uid) return;
            if (!_isCurrent(version)) return;
            _loaded('notifications');
            _notifications = items;
            notifyListeners();
          },
          onError: (Object error) {
            if (!_isCurrent(version)) return;
            _failedLoad(
              'notifications',
              'Alerts could not be loaded. Check your connection and retry.',
            );
            notifyListeners();
            debugPrint('AppProvider: notificationsStream error: $error');
          },
        );
  }

  Future<void> markAllRead(String uid) async {
    if (demoMode) {
      _notifications = _notifications
          .map((n) => n.copyWith(isRead: true))
          .toList();
      notifyListeners();
      return;
    }
    try {
      await _db.markAllNotificationsRead(uid);
    } catch (_) {}
  }

  Future<void> refreshNotifications(String uid) async {
    if (demoMode) return;
    final version = _sessionVersion;
    final items = await _db.getNotifications(uid);
    if (!_isCurrent(version) || _sessionUid != uid) return;
    _notifications = items;
    notifyListeners();
  }

  Future<void> markNotificationRead(String uid, String notificationId) async {
    if (demoMode) {
      _notifications = _notifications
          .map((n) => n.id == notificationId ? n.copyWith(isRead: true) : n)
          .toList();
      notifyListeners();
      return;
    }
    await _db.markNotificationRead(uid, notificationId);
  }

  Future<void> deleteNotification(String uid, String notificationId) async {
    if (demoMode) {
      _notifications = _notifications
          .where((n) => n.id != notificationId)
          .toList();
      notifyListeners();
      return;
    }
    await _db.deleteNotification(uid, notificationId);
  }

  // ── Donation centers ───────────────────────────────────────────────────────
  List<DonationCenter> _centers = [];
  List<DonationCenter> get centers => _centers;

  bool _centersLoading = false;
  bool get centersLoading => _centersLoading;

  StreamSubscription<List<DonationCenter>>? _centersSub;

  void listenToCenters() {
    _centersSub?.cancel();
    _centersLoading = true;
    notifyListeners();

    final version = _sessionVersion;
    _beginLoad(
      'centers',
      'Donation centers could not be loaded. Check your connection and retry.',
    );

    _centersSub = _db.centersStream().listen(
      (list) {
        if (!_isCurrent(version)) return;
        _loaded('centers');
        _centers = list;
        _centersLoading = false;
        // Auto-select the first center if the user hasn't chosen one yet
        if (_selectedCenter == null && list.isNotEmpty) {
          _selectedCenter = list.first;
          _listenToSlots(list.first.id);
        }
        notifyListeners();
      },
      onError: (Object error) {
        if (!_isCurrent(version)) return;
        _failedLoad(
          'centers',
          'Donation centers could not be loaded. Check your connection and retry.',
        );
        debugPrint('AppProvider: centersStream error: $error');
        _centersLoading = false;
        notifyListeners();
      },
    );
  }

  // ── Blood supply ───────────────────────────────────────────────────────────
  List<BloodSupplyEntry> _bloodSupply = [];
  List<BloodSupplyEntry> get bloodSupply => _bloodSupply;

  bool _bloodSupplyLoading = false;
  bool get bloodSupplyLoading => _bloodSupplyLoading;

  StreamSubscription<List<BloodSupplyEntry>>? _bloodSupplySub;

  void listenToBloodSupply() {
    _bloodSupplySub?.cancel();
    _bloodSupplyLoading = true;
    notifyListeners();

    final version = _sessionVersion;
    _beginLoad(
      'bloodSupply',
      'Blood supply could not be loaded. Check your connection and retry.',
    );

    _bloodSupplySub = _db.bloodSupplyStream().listen(
      (list) {
        if (!_isCurrent(version)) return;
        _loaded('bloodSupply');
        _bloodSupply = list;
        _bloodSupplyLoading = false;
        notifyListeners();
      },
      onError: (Object error) {
        if (!_isCurrent(version)) return;
        _failedLoad(
          'bloodSupply',
          'Blood supply could not be loaded. Check your connection and retry.',
        );
        debugPrint('AppProvider: bloodSupplyStream error: $error');
        _bloodSupplyLoading = false;
        notifyListeners();
      },
    );
  }

  // ── Appointments ──────────────────────────────────────────────────────────
  List<Appointment> _appointments = [];
  List<Appointment> get appointments => _appointments;

  bool _isCancelling = false;
  bool get isCancelling => _isCancelling;

  String? _cancelError;
  String? get cancelError => _cancelError;

  Appointment? get nextAppointment {
    final upcoming = _appointments
        .where((a) => a.status == AppointmentStatus.upcoming)
        .toList();
    return upcoming.isNotEmpty ? upcoming.first : null;
  }

  StreamSubscription<List<Appointment>>? _appointmentsSub;
  StreamSubscription<List<TimeSlot>>? _slotsSub;
  List<TimeSlot> _slots = [];
  List<DateTime> _bookingDays = bookingDays();
  List<String> get bookingDateLabels =>
      _bookingDays.map(bookingDateLabel).toList();
  bool _slotsLoading = false;
  bool get slotsLoading => _slotsLoading;
  String? _slotsError;
  String? get slotsError => _slotsError;

  List<TimeSlot> get slotsForSelectedDate {
    final day = _bookingDays[_selectedDateIndex];
    return _slots.where((slot) {
      final local = slot.scheduledAt!.toUtc().add(const Duration(hours: 8));
      return local.year == day.year &&
          local.month == day.month &&
          local.day == day.day;
    }).toList();
  }

  void _listenToSlots(String centerId) {
    final version = _sessionVersion;
    _loadTimers.remove('slots')?.cancel();
    _slotsSub?.cancel();
    _slots = [];
    _slotsError = null;
    if (demoMode) {
      _slotsLoading = false;
      _slots = [
        for (final day in _bookingDays)
          for (final template in availableSlots)
            TimeSlot(
              id: scheduleId(centerId, slotInstant(day, template.time)),
              time: template.time,
              available: template.available,
              scheduledAt: slotInstant(day, template.time),
            ),
      ];
      return;
    }
    _slotsLoading = true;
    _beginLoad(
      'slots',
      'Available times could not be loaded. Check your connection and retry.',
    );
    _slotsSub = _db
        .slotsStream(centerId)
        .listen(
          (slots) {
            if (!_isCurrent(version) || _selectedCenter?.id != centerId) return;
            _loaded('slots');
            _slots = slots;
            _slotsLoading = false;
            _slotsError = null;
            // Keep an unavailable selection visible on review; confirmation checks again.
            if (_bookingStep == 0 &&
                _selectedSlot != null &&
                !slots.any((s) => s.id == _selectedSlot!.id && s.available)) {
              _selectedSlot = null;
            }
            notifyListeners();
          },
          onError: (Object error) {
            if (!_isCurrent(version) || _selectedCenter?.id != centerId) return;
            _slotsLoading = false;
            _slotsError =
                'Available times could not be loaded. Check your connection and retry.';
            _failedLoad('slots', _slotsError!);
            notifyListeners();
          },
        );
  }

  void listenToAppointments(String uid) {
    final version = _sessionVersion;
    _appointmentsLoading = true;
    _beginLoad(
      'appointments',
      'Your appointments could not be loaded. Check your connection and retry.',
    );
    _appointmentsSub?.cancel();
    _appointmentsSub = _db
        .appointmentsStream(uid)
        .listen(
          (list) {
            if (_disposed || _sessionUid != uid) return;
            if (!_isCurrent(version)) return;
            _loaded('appointments');
            _appointmentsLoading = false;
            _appointments = list;
            _syncReminders();
            notifyListeners();
          },
          onError: (Object error) {
            if (!_isCurrent(version)) return;
            _appointmentsLoading = false;
            _failedLoad(
              'appointments',
              'Your appointments could not be loaded. Check your connection and retry.',
            );
            notifyListeners();
            debugPrint('AppProvider: appointmentsStream error: $error');
          },
        );
  }

  // ── Session management ─────────────────────────────────────────────────────

  void startSession(String uid) {
    if (_sessionUid != null && _sessionUid != uid) clearSession();
    _sessionVersion++;
    _sessionUid = uid;
    if (demoMode) {
      _loadDemoSession();
      return;
    }
    listenToUser(uid);
    listenToNotifications(uid);
    listenToCenters();
    listenToBloodSupply();
    listenToAppointments(uid);
    if (_selectedCenter != null) _listenToSlots(_selectedCenter!.id);
    notifyListeners();
  }

  void _loadDemoSession() {
    _user = UserProfile(
      uid: 'demo-donor',
      name: 'Jamie Donor',
      email: 'demo@lifelink.app',
      bloodType: 'O+',
      donationsTotal: 6,
      livesHelped: 18,
      bloodGivenL: 2.7,
      streakCount: 4,
      nextEligibleDate: 'Eligible now',
      daysUntilEligible: 0,
      history: const [
        DonationHistory(
          id: 'demo-hist-1',
          date: 'Jul 15, 2026',
          center: 'Philippine General Hospital',
          type: 'Whole Blood',
          volumeL: 0.45,
        ),
        DonationHistory(
          id: 'demo-hist-2',
          date: 'Jun 3, 2026',
          center: 'Red Cross — Manila Chapter',
          type: 'Whole Blood',
          volumeL: 0.45,
        ),
        DonationHistory(
          id: 'demo-hist-3',
          date: 'Apr 22, 2026',
          center: 'St. Luke\'s Medical Center',
          type: 'Double Red Cell',
          volumeL: 0.35,
        ),
        DonationHistory(
          id: 'demo-hist-4',
          date: 'Mar 10, 2026',
          center: 'Philippine General Hospital',
          type: 'Whole Blood',
          volumeL: 0.45,
        ),
      ],
      challenges: const [
        Challenge(
          title: 'First Drop',
          description: 'Complete your first donation',
          current: 1,
          target: 1,
          reward: '🩸 First Drop Badge',
          completed: true,
        ),
        Challenge(
          title: 'Frequent Donor',
          description: 'Complete 5 donations',
          current: 4,
          target: 5,
          reward: '🏆 Gold Badge',
        ),
      ],
      badges: const [
        DonorBadge(emoji: '🩸', label: 'First Drop', earned: true),
        DonorBadge(emoji: '🔥', label: '4-Streak', earned: true),
        DonorBadge(emoji: '⭐', label: '10 Donations', earned: false),
        DonorBadge(emoji: '🏆', label: 'Life Saver', earned: true),
        DonorBadge(emoji: '🌟', label: 'Hero', earned: false),
        DonorBadge(emoji: '💎', label: 'Elite', earned: false),
      ],
    );
    _bloodSupply = const [
      BloodSupplyEntry(type: 'A+', percentage: 72),
      BloodSupplyEntry(type: 'A−', percentage: 34),
      BloodSupplyEntry(type: 'B+', percentage: 58),
      BloodSupplyEntry(type: 'B−', percentage: 21),
      BloodSupplyEntry(type: 'AB+', percentage: 65),
      BloodSupplyEntry(type: 'AB−', percentage: 18),
      BloodSupplyEntry(type: 'O+', percentage: 47),
      BloodSupplyEntry(type: 'O−', percentage: 8),
    ];
    _centers = const [
      DonationCenter(
        id: 'demo-pgh',
        name: 'Philippine General Hospital',
        address: 'Taft Ave, Ermita',
        hours: 'Open until 8 PM',
        distanceKm: 1.2,
        slotStatus: SlotStatus.open,
        lat: 14.5794,
        lng: 120.9843,
      ),
      DonationCenter(
        id: 'demo-red-cross',
        name: 'Red Cross — Manila Chapter',
        address: 'Port Area',
        hours: 'Open until 5 PM',
        distanceKm: 5.1,
        slotStatus: SlotStatus.open,
        lat: 14.5995,
        lng: 120.9842,
      ),
    ];
    // Auto-select the first center so the booking flow has a valid default
    _selectedCenter ??= _centers.first;
    _listenToSlots(_selectedCenter!.id);
    _notifications = const [
      NotificationItem(
        id: 'demo-urgent',
        type: NotificationType.urgent,
        title: 'O+ supply needs you',
        body: 'Your blood type is running low nearby. Every drop helps.',
        timeAgo: 'now',
        hasAction: true,
        actionLabel: 'Book Now',
      ),
      NotificationItem(
        id: 'demo-streak',
        type: NotificationType.achievement,
        title: 'You’re on a 4-donation streak!',
        body: 'Keep your kindness streak glowing.',
        timeAgo: '2h ago',
      ),
    ];
    notifyListeners();
  }

  void clearSession() {
    _sessionVersion++;
    for (final timer in _loadTimers.values) {
      timer.cancel();
    }
    _loadTimers.clear();
    _loadErrors.clear();
    _appointmentsLoading = false;
    _sessionUid = null;
    if (!demoMode) ReminderService.sync([], enabled: false);
    _slotsSub?.cancel();
    _slots = [];
    _slotsLoading = false;
    _slotsError = null;
    _userSub?.cancel();
    _notifSub?.cancel();
    _centersSub?.cancel();
    _bloodSupplySub?.cancel();
    _appointmentsSub?.cancel();
    _user = null;
    _userLoading = false;
    _notifications = [];
    _centers = [];
    _centersLoading = false;
    _bloodSupply = [];
    _bloodSupplyLoading = false;
    _appointments = [];
    _currentIndex = 0;
    _pulseAlertVisible = false;
    resetBooking();
    notifyListeners();
  }

  Future<bool> cancelAppointment(String appointmentId) async {
    // Find the appointment to get its details for reminder cancellation
    final appointment = _appointments.firstWhere(
      (a) => a.id == appointmentId,
      orElse: () => Appointment(
        id: '',
        userId: '',
        centerName: '',
        centerAddress: '',
        centerId: '',
        date: '',
        time: '',
        status: AppointmentStatus.cancelled,
        createdAt: DateTime.now(),
      ),
    );

    if (demoMode) {
      if (appointment.id.isEmpty ||
          appointment.status != AppointmentStatus.upcoming) {
        return false;
      }
      _slots = _slots
          .map(
            (slot) => slot.id == appointment.slotId
                ? TimeSlot(
                    id: slot.id,
                    time: slot.time,
                    available: true,
                    scheduledAt: slot.scheduledAt,
                  )
                : slot,
          )
          .toList();
      _appointments = _appointments.map((a) {
        if (a.id == appointmentId) {
          return Appointment(
            id: a.id,
            userId: a.userId,
            centerName: a.centerName,
            centerAddress: a.centerAddress,
            centerId: a.centerId,
            date: a.date,
            time: a.time,
            status: AppointmentStatus.cancelled,
            createdAt: a.createdAt,
            slotId: a.slotId,
            scheduledAt: a.scheduledAt,
            questionnaire: a.questionnaire,
          );
        }
        return a;
      }).toList();

      _syncReminders();

      notifyListeners();
      return true;
    }

    _isCancelling = true;
    _cancelError = null;
    notifyListeners();

    try {
      await _db.cancelAppointment(appointmentId);

      _syncReminders();

      _isCancelling = false;
      notifyListeners();
      return true;
    } catch (e) {
      _cancelError = 'Could not cancel appointment. Please try again.';
      _isCancelling = false;
      notifyListeners();
      return false;
    }
  }

  // ── Booking flow ───────────────────────────────────────────────────────────
  int _bookingStep = 0;
  int get bookingStep => _bookingStep;

  DonationCenter? _selectedCenter;
  DonationCenter? get selectedCenter => _selectedCenter;

  int _selectedDateIndex = 0;
  int get selectedDateIndex => _selectedDateIndex;

  TimeSlot? _selectedSlot;
  TimeSlot? get selectedSlot => _selectedSlot;

  Map<String, bool> _screenerAnswers = {};
  Map<String, bool> get screenerAnswers => _screenerAnswers;

  bool _isConfirming = false;
  bool get isConfirming => _isConfirming;

  String? _bookingError;
  String? get bookingError => _bookingError;

  void selectCenter(DonationCenter c) {
    _selectedCenter = c;
    _listenToSlots(c.id);
    _bookingStep = 0;
    _selectedSlot = null;
    _screenerAnswers = {};
    _bookingError = null;
    notifyListeners();
  }

  void selectDate(int index) {
    if (index < 0 || index >= _bookingDays.length) return;
    _selectedDateIndex = index;
    _selectedSlot = null;
    notifyListeners();
  }

  void selectSlot(TimeSlot slot) {
    if (!slot.available || _selectedCenter?.slotStatus == SlotStatus.full) {
      return;
    }
    _selectedSlot = slot;
    notifyListeners();
  }

  void advanceBooking() {
    if (_bookingStep < 3) {
      _bookingStep++;
      notifyListeners();
    }
  }

  void goBack() {
    if (_bookingStep > 0) {
      _bookingStep--;
      notifyListeners();
    }
  }

  void resetBooking() {
    _bookingStep = 0;
    _bookingDays = bookingDays();
    _selectedCenter = null;
    _slotsSub?.cancel();
    _slots = [];
    _selectedDateIndex = 0;
    _selectedSlot = null;
    _screenerAnswers = {};
    _isConfirming = false;
    _bookingError = null;
    notifyListeners();
  }

  void setScreenerAnswer(String qId, bool answer) {
    _screenerAnswers[qId] = answer;
    notifyListeners();
  }

  bool get screenerComplete =>
      screenerQuestions.every((q) => _screenerAnswers.containsKey(q.id));

  bool get screenerPassed =>
      screenerQuestions.every((q) => _screenerAnswers[q.id] == true);

  // Fix #15: guard against empty uid
  Future<void> confirmBooking(String uid) async {
    if (_isConfirming || _bookingStep == 3) return;
    if (!screenerPassed) {
      _bookingError = 'Please complete the screening questions before booking.';
      notifyListeners();
      return;
    }
    if (!bookingDataReady) {
      _bookingError =
          'Wait for your donor profile and appointments to load, or retry the connection.';
      notifyListeners();
      return;
    }
    if (uid.isEmpty) {
      _bookingError = 'You must be signed in to book an appointment.';
      notifyListeners();
      return;
    }
    if (_selectedCenter == null || _selectedSlot == null) {
      _bookingError = 'Please select a center, date and time.';
      notifyListeners();
      return;
    }

    _isConfirming = true;
    _bookingError = null;
    notifyListeners();

    try {
      final dates = bookingDateLabels;
      final appointment = Appointment(
        id: 'demo-${DateTime.now().microsecondsSinceEpoch}',
        userId: uid,
        centerName: _selectedCenter!.name,
        centerAddress: _selectedCenter!.address,
        centerId: _selectedCenter!.id,
        date: dates[_selectedDateIndex],
        time: _selectedSlot!.time,
        slotId: _selectedSlot!.id,
        scheduledAt: _selectedSlot!.scheduledAt,
        questionnaire: Map.of(_screenerAnswers),
      );
      if (!demoMode) {
        await _db.createAppointment(appointment);
      } else {
        if (nextAppointment != null) {
          throw StateError('You already have an upcoming appointment.');
        }
        if (_selectedCenter!.slotStatus == SlotStatus.full) {
          throw StateError('This center is full.');
        }
        _appointments = [appointment, ..._appointments];
        _slots = _slots
            .map(
              (slot) => slot.id == appointment.slotId
                  ? TimeSlot(
                      id: slot.id,
                      time: slot.time,
                      available: false,
                      scheduledAt: slot.scheduledAt,
                    )
                  : slot,
            )
            .toList();
      }
      _syncReminders();
      _bookingStep = 3;
    } on StateError catch (e) {
      _bookingError = e.message.toString();
    } catch (e) {
      _bookingError = 'Could not save appointment. Please try again.';
    } finally {
      _isConfirming = false;
      notifyListeners();
    }
  }
}
