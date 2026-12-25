class RouteTimer {
  final int? id;
  final DateTime startedAt;
  final DateTime? endedAt, pausedAt;
  final int pausedMilliseconds, initialPackages, deletedPackages;
  final int collectedPackages;
  final int? initialDeliveredPackages, initialCollectedPackages;
  int get deliveredPackages => deletedPackages - collectedPackages;
  final String status;
  final String tipo;
  final String? finishReason;
  const RouteTimer({this.id, required this.startedAt, this.endedAt,
    this.pausedAt, this.pausedMilliseconds = 0, required this.initialPackages,
    this.initialDeliveredPackages, this.initialCollectedPackages, this.deletedPackages = 0, this.collectedPackages = 0, this.tipo = 'E', this.status = 'running', this.finishReason});
  bool get isRunning => status == 'running';
  bool get isPaused => status == 'paused';
  bool get isFinished => status == 'finished';
  Duration get workDuration => Duration(milliseconds: ((endedAt ?? pausedAt ?? DateTime.now()).difference(startedAt).inMilliseconds - pausedMilliseconds).clamp(0, 9007199254740991).toInt());
  Duration get restDuration => Duration(milliseconds: (pausedMilliseconds + (isPaused && pausedAt != null ? DateTime.now().difference(pausedAt!).inMilliseconds : 0)).clamp(0, 9007199254740991).toInt());
  static String formatDuration(Duration d) => [d.inHours, d.inMinutes.remainder(60), d.inSeconds.remainder(60)].map((n) => n.toString().padLeft(2, '0')).join(':');
  Map<String, dynamic> toMap() => {'id': id, 'tipo': tipo, 'started_at': startedAt.millisecondsSinceEpoch, 'ended_at': endedAt?.millisecondsSinceEpoch, 'paused_at': pausedAt?.millisecondsSinceEpoch, 'paused_ms': pausedMilliseconds, 'initial_packages': initialPackages, 'initial_delivered_packages': initialDeliveredPackages, 'initial_collected_packages': initialCollectedPackages, 'deleted_packages': deletedPackages, 'collected_packages': collectedPackages, 'status': status, 'finish_reason': finishReason};
  factory RouteTimer.fromMap(Map<String, dynamic> m) {
    DateTime? date(String k) => m[k] == null ? null : DateTime.fromMillisecondsSinceEpoch(m[k] as int);
    return RouteTimer(id: m['id'] as int?, startedAt: date('started_at')!, endedAt: date('ended_at'), pausedAt: date('paused_at'), pausedMilliseconds: m['paused_ms'] as int, initialPackages: m['initial_packages'] as int, initialDeliveredPackages: m['initial_delivered_packages'] as int?, initialCollectedPackages: m['initial_collected_packages'] as int?, deletedPackages: m['deleted_packages'] as int, collectedPackages: (m['collected_packages'] as int?) ?? 0, tipo: (m['tipo'] as String?) ?? 'E', status: m['status'] as String, finishReason: m['finish_reason'] as String?);
  }
}
