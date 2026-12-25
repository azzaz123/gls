import 'dart:async';
import 'package:flutter/foundation.dart';
import '../db/database_helper.dart';

class CleanupService {
  static DateTime? _lastCheck;
  static Timer? _timer;

  static Future<void> checkMidnight() async {
    final now = DateTime.now();
    final last = _lastCheck;
    if (last == null) {
      _lastCheck = now;
      return;
    }
    final sameDay = last.year == now.year &&
        last.month == now.month && last.day == now.day;
    if (!sameDay) {
      await DatabaseHelper.instance.deleteAll();
      _lastCheck = now;
      debugPrint('🧹 Datos borrados al detectar cambio de día');
    }
  }

  static void startTimer() {
    _lastCheck ??= DateTime.now();
    _timer ??= Timer.periodic(const Duration(minutes: 1), (_) {
      checkMidnight();
    });
  }

  static void stopTimer() {
    _timer?.cancel();
    _timer = null;
  }
}
