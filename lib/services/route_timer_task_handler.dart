import 'dart:ui';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:sqflite/sqflite.dart';
import '../db/database_helper.dart';
import '../models/route_timer.dart';

@pragma('vm:entry-point')
void routeTimerCallback() {
  DartPluginRegistrant.ensureInitialized();
  FlutterForegroundTask.setTaskHandler(RouteTimerTaskHandler());
}
class RouteTimerTaskHandler extends TaskHandler {
  final _db = DatabaseHelper.instance;
  Future<void> _queue = Future.value();
  void _enqueue(Future<void> Function() action) {
    _queue = _queue.then((_) => action()).catchError((Object e) { print('Timer background: $e'); });
  }
  bool _updating = false;
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async { await _update(); }
  @override
  void onRepeatEvent(DateTime timestamp) {
    if (_updating) return;
    _updating = true;
    _enqueue(() async { try { await _update(); } finally { _updating = false; } });
  }
  Future<void> _update() async {
    final timers = await _db.getActiveTimers();
    if (timers.isEmpty) {
      FlutterForegroundTask.sendDataToMain('timer_changed');
      await FlutterForegroundTask.stopService(); return;
    }
    final lines = <String>[];
    for (final t in timers) {
      final pending = Sqflite.firstIntValue(await (await _db.database).rawQuery('SELECT COUNT(*) FROM scans WHERE tipo = ?', [t.tipo])) ?? 0;
      lines.add('${t.tipo == 'R' ? 'Recogidas' : 'Entregas'}: ${RouteTimer.formatDuration(t.workDuration)} | $pending pendientes${t.isPaused ? ' (pausa)' : ''}');
    }
    await FlutterForegroundTask.updateService(notificationTitle: 'AZIZ GLS', notificationText: lines.join('\n'), notificationButtons: [const NotificationButton(id:'open',text:'ABRIR')]);
  }
  @override
  void onNotificationButtonPressed(String id) { if (id == 'open') FlutterForegroundTask.launchApp(); }
  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();
  @override
  void onReceiveData(Object data) => _enqueue(_update);
  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}
