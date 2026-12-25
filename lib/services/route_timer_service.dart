import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import '../db/database_helper.dart';
import '../models/route_timer.dart';
import 'route_timer_task_handler.dart';

class RouteTimerService extends ChangeNotifier with WidgetsBindingObserver {
  final _db = DatabaseHelper.instance;
  final Map<String, RouteTimer> _timers = {};
  String tipo = 'E';
  RouteTimer? get _activeTimer => _timers[tipo];
  Timer? _ticker;
  bool _busy = false, _disposed = false;
  Future<void> _queue = Future.value();
  VoidCallback? onHistoryChanged;
  RouteTimerService() {
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isAndroid) {
      FlutterForegroundTask.initCommunicationPort();
      FlutterForegroundTask.addTaskDataCallback(_onTaskData);
      FlutterForegroundTask.init(androidNotificationOptions: AndroidNotificationOptions(channelId:'aziz_gls_route_timer',channelName:'Cronómetro de reparto',channelDescription:'Tiempo de trabajo durante el reparto',channelImportance:NotificationChannelImportance.LOW,priority:NotificationPriority.LOW,onlyAlertOnce:true),iosNotificationOptions: const IOSNotificationOptions(showNotification:false,playSound:false),foregroundTaskOptions: ForegroundTaskOptions(eventAction:ForegroundTaskEventAction.repeat(1000),autoRunOnBoot:false,autoRunOnMyPackageReplaced:false,allowWakeLock:true,allowWifiLock:false));
    }
    _ticker = Timer.periodic(const Duration(seconds:1), (_) { if (_timers.isNotEmpty) _notify(); });
  }
  RouteTimer? get activeTimer => _activeTimer;
  bool get isRunning => _activeTimer?.isRunning ?? false;
  bool get isPaused => _activeTimer?.isPaused ?? false;
  bool get hasActiveTimer => _activeTimer != null;
  bool get busy => _busy;
  Duration get elapsed => _activeTimer?.workDuration ?? Duration.zero;
  Duration get rest => _activeTimer?.restDuration ?? Duration.zero;
  String get formattedTime => RouteTimer.formatDuration(elapsed);
  String get formattedRest => RouteTimer.formatDuration(rest);
  void _notify() { if (!_disposed) notifyListeners(); }
  Future<void> initialize() => refresh();
  Future<void> refresh() {
    final next = _queue.then((_) => _refresh());
    _queue = next.catchError((Object e) { debugPrint('Timer: $e'); });
    return next;
  }
  Future<void> _refresh() async {
    if (_disposed) return;
    final previous = _timers.values.map((t) => t.id).toSet();
    final timers = await _db.getActiveTimers();
    if (_disposed) return;
    _timers..clear()..addEntries(timers.map((t) => MapEntry(t.tipo, t)));
    _notify();
    if (previous.difference(timers.map((t) => t.id).toSet()).isNotEmpty) onHistoryChanged?.call();
    if (!Platform.isAndroid) return;
    final running = await FlutterForegroundTask.isRunningService;
    if (timers.isEmpty) { if (running) await FlutterForegroundTask.stopService(); return; }
    if (running) { FlutterForegroundTask.sendDataToTask('refresh'); return; }
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    final result = await FlutterForegroundTask.startService(serviceId:7341,notificationTitle:'AZIZ GLS',notificationText:'Cronómetro de reparto',callback:routeTimerCallback);
    if (result is ServiceRequestFailure) debugPrint('No se pudo iniciar el servicio: $result');
  }
  void _onTaskData(Object data) { if (data == 'timer_changed') _safeRefresh(); }
  Future<void> _safeRefresh() async { try { await refresh(); } catch(e) { debugPrint('Timer: $e'); } }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) { if (state == AppLifecycleState.resumed) _safeRefresh(); }
  Future<void> _execute(Future<void> Function() action) async {
    if (_busy || _disposed) return;
    _busy = true; _notify();
    try { await action(); await refresh(); } finally { _busy = false; _notify(); }
  }
  Future<void> start() => _execute(() async {
    if (Platform.isAndroid && await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) await FlutterForegroundTask.requestNotificationPermission();
    await _db.startRouteTimer(tipo);
  });
  Future<void> pause() => _execute(() async { final id = _activeTimer?.id; if (id != null) await _db.pauseRouteTimer(id); });
  Future<void> resume() => _execute(() async { final id = _activeTimer?.id; if (id != null) await _db.resumeRouteTimer(id); });
  Future<void> stop() => _execute(() async { final id = _activeTimer?.id; if (id != null) await _db.stopRouteTimer(id); });
  @override
  void dispose() {
    _disposed = true; _ticker?.cancel(); WidgetsBinding.instance.removeObserver(this);
    if (Platform.isAndroid) FlutterForegroundTask.removeTaskDataCallback(_onTaskData);
    onHistoryChanged = null; super.dispose();
  }
}
