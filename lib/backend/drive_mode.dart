import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter/services.dart';
import 'alert_delivery.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'notification_service.dart';

/// Fatigue event recorded when a drowsy sign is detected.
class FatigueEvent {
  final DateTime timestamp;
  final String type; // eye_closure | head_nod
  final double? latitude;
  final double? longitude;

  FatigueEvent({
    required this.timestamp,
    required this.type,
    this.latitude,
    this.longitude,
  });

  Map<String, Object?> toMap() => {
    'timestamp': Timestamp.fromDate(timestamp),
    'type': type,
    if (latitude != null) 'lat': latitude,
    if (longitude != null) 'lng': longitude,
  };
}

/// DriveModeService simulates detection and handles alerting + logging.
class DriveModeService {
  DriveModeService._();
  static final DriveModeService instance = DriveModeService._();

  final _firestore = FirebaseFirestore.instance;
  final _auth = FirebaseAuth.instance;
  Timer? _simTimer;
  Timer? _heartbeatTimer;
  final List<DateTime> _recentAlerts = [];
  Timer? _flushTimer;
  final ValueNotifier<int> recentCount = ValueNotifier<int>(0);

  // Demo/config flags
  bool simulationEnabled = true;
  bool includeLocation = true;
  bool notificationsEnabled = true;
  int criticalThreshold = 3;
  int criticalWindowMinutes = 10;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    simulationEnabled = prefs.getBool('drive_simulationEnabled') ?? true;
    includeLocation = prefs.getBool('drive_includeLocation') ?? true;
    notificationsEnabled = prefs.getBool('drive_notificationsEnabled') ?? true;
    criticalThreshold = prefs.getInt('drive_criticalThreshold') ?? 3;
    criticalWindowMinutes = prefs.getInt('drive_criticalWindowMinutes') ?? 10;
  }

  Future<void> setSimulationEnabled(bool v) async {
    simulationEnabled = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('drive_simulationEnabled', v);
  }

  Future<void> setIncludeLocation(bool v) async {
    includeLocation = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('drive_includeLocation', v);
  }

  Future<void> setNotificationsEnabled(bool v) async {
    notificationsEnabled = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('drive_notificationsEnabled', v);
  }

  Future<void> setCriticalThreshold(int n) async {
    criticalThreshold = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('drive_criticalThreshold', n);
  }

  Future<void> setCriticalWindowMinutes(int m) async {
    criticalWindowMinutes = m;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('drive_criticalWindowMinutes', m);
  }

  bool get isRunning => _simTimer != null;

  /// Start simulated detection loop.
  void start() {
    if (_simTimer != null) return;

    // Every ~20s on average, simulate a fatigue sign.
    _simTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
      // Random-ish toggle: even ticks = event, odd = no-op
      final now = DateTime.now();
      if (simulationEnabled && now.second % 2 == 0) {
        await recordFatigueSign(
          type: (now.millisecond % 2 == 0) ? 'eye_closure' : 'head_nod',
        );
      }
    });

    // Start periodic flush of offline queue
    _flushTimer ??= Timer.periodic(const Duration(seconds: 30), (_) {
      _flushOfflineQueue();
    });

    // Start heartbeat location updates (best-effort) every 12 seconds.
    _heartbeatTimer ??= Timer.periodic(
      const Duration(seconds: 12),
      (_) => _updateLiveStatus(),
    );
  }

  void stop() {
    _simTimer?.cancel();
    _simTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _recentAlerts.clear();
    _flushTimer?.cancel();
    _flushTimer = null;
    recentCount.value = 0;
  }

  Future<void> recordFatigueSign({
    required String type,
    double? lat,
    double? lng,
  }) async {
    bool isMobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    // 1) Vibrate seat/device as first-level alert
    try {
      // Use built-in haptic feedback as a lightweight alert
      if (isMobile) {
        await HapticFeedback.heavyImpact();
      }
    } catch (_) {}

    // 2) Capture rough location (optional permissions)
    if (isMobile && includeLocation && (lat == null || lng == null)) {
      try {
        final pos = await _safeGetPosition();
        lat = lat ?? pos?.latitude;
        lng = lng ?? pos?.longitude;
      } catch (_) {}
    }

    // 3) Log event in Firestore under user's drive session collection
    final uid = _auth.currentUser?.uid;
    if (uid != null) {
      final evt = FatigueEvent(
        timestamp: DateTime.now(),
        type: type,
        latitude: lat,
        longitude: lng,
      );
      final ok = await _tryWriteEvent(uid: uid, evt: evt);
      if (!ok) {
        await _enqueueOffline(evt);
      }
    }

    // 4) Track frequency and escalate if 3 events within 10 minutes
    final now = DateTime.now();
    _recentAlerts.add(now);
    // Remove older than 10 minutes
    _recentAlerts.removeWhere(
      (t) => now.difference(t) > Duration(minutes: criticalWindowMinutes),
    );
    // Notify user (and mirror to Wear OS)
    if (notificationsEnabled) {
      await NotificationService.instance.showEvent(
        title: 'Fatigue detected',
        body: type == 'eye_closure'
            ? 'Eyes closed too long'
            : 'Head nod detected',
      );
    }

    if (_recentAlerts.length >= criticalThreshold) {
      await _sendCriticalAlert(lat: lat, lng: lng);
      _recentAlerts.clear(); // reset window after escalate
      recentCount.value = 0;
    }
    recentCount.value = _recentAlerts.length;
  }

  Future<bool> _tryWriteEvent({
    required String uid,
    required FatigueEvent evt,
  }) async {
    try {
      final eventsRef = _firestore
          .collection('users')
          .doc(uid)
          .collection('fatigueEvents');
      await eventsRef.add(evt.toMap());
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _enqueueOffline(FatigueEvent evt) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('offline_fatigue_events') ?? [];
    final map = evt.toMap();
    // convert Timestamp back to ISO for storage
    map['timestamp'] = (map['timestamp'] as Timestamp)
        .toDate()
        .toIso8601String();
    list.add(jsonEncode(map));
    await prefs.setStringList('offline_fatigue_events', list);
  }

  Future<void> _flushOfflineQueue() async {
    final dynamic status = await Connectivity().checkConnectivity();
    bool hasNetwork = true;
    try {
      if (status is ConnectivityResult) {
        hasNetwork = status != ConnectivityResult.none;
      } else if (status is List) {
        final list = status.cast<ConnectivityResult>();
        hasNetwork = list.any((r) => r != ConnectivityResult.none);
      }
    } catch (_) {
      hasNetwork = true;
    }
    if (!hasNetwork) return;
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('offline_fatigue_events') ?? [];
    if (list.isEmpty) return;
    final remaining = <String>[];
    for (final raw in list) {
      try {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        final evt = FatigueEvent(
          timestamp: DateTime.parse(map['timestamp'] as String),
          type: map['type'] as String,
          latitude: (map['lat'] as num?)?.toDouble(),
          longitude: (map['lng'] as num?)?.toDouble(),
        );
        final ok = await _tryWriteEvent(uid: uid, evt: evt);
        if (!ok) remaining.add(raw);
      } catch (_) {
        // drop malformed
      }
    }
    await prefs.setStringList('offline_fatigue_events', remaining);
  }

  Future<void> _sendCriticalAlert({double? lat, double? lng}) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;

    final alertsRef = _firestore
        .collection('users')
        .doc(uid)
        .collection('criticalAlerts');

    await alertsRef.add({
      'timestamp': Timestamp.now(),
      'message': 'Critical fatigue detected: 3 events within 10 minutes.',
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      'deliveredTo': ['driver_device'], // Extendable to admin/relatives
    });

    // Publish to global feed for admin/relative dashboards.
    await AlertDeliveryService.instance.publishCriticalAlert(
      lat: lat,
      lng: lng,
    );

    if (notificationsEnabled) {
      await NotificationService.instance.showCritical(
        title: 'CRITICAL: Driver fatigue',
        body: '3 fatigue events within 10 minutes',
      );
    }
  }

  Future<Position?> _safeGetPosition() async {
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever ||
        permission == LocationPermission.denied) {
      return null;
    }
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return null;
    return Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.low);
  }

  Future<void> _updateLiveStatus() async {
    // Only update on mobile platforms
    final isMobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (!isMobile) return;

    if (!includeLocation) return; // respect settings

    final uid = _auth.currentUser?.uid;
    if (uid == null) return;

    try {
      final pos = await _safeGetPosition();
      if (pos == null) return;

      final statusRef = _firestore
          .collection('users')
          .doc(uid)
          .collection('status')
          .doc('live');
      await statusRef.set({
        'lat': pos.latitude,
        'lng': pos.longitude,
        'speed': pos.speed, // m/s
        'heading': pos.heading, // degrees
        'updatedAt': Timestamp.now(),
      }, SetOptions(merge: true));
    } catch (_) {
      // ignore transient failures
    }
  }
}
