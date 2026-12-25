class LoadingZone {
  final String id, address;
  final double lat, lng;
  final int startMinutes, endMinutes;
  final List<int> days;
  final int? maxStayMinutes;
  final bool verified;
  final String? openingHours;
  const LoadingZone({required this.id, required this.address, required this.lat, required this.lng, required this.startMinutes, required this.endMinutes, required this.days, this.maxStayMinutes, this.openingHours, this.verified = false});
  factory LoadingZone.fromJson(Map<String, dynamic> j) => LoadingZone(id: j['id'] as String, address: j['address'] as String, lat: (j['lat'] as num).toDouble(), lng: (j['lng'] as num).toDouble(), startMinutes: j['startMinutes'] as int, endMinutes: j['endMinutes'] as int, days: List<int>.from(j['days']), maxStayMinutes: j['maxStayMinutes'] as int?, openingHours: j['openingHours'] as String?, verified: j['verified'] == true);
  Map<String,dynamic> toJson() => {'id':id,'address':address,'lat':lat,'lng':lng,'startMinutes':startMinutes,'endMinutes':endMinutes,'days':days,'verified':verified,'maxStayMinutes':maxStayMinutes,'openingHours':openingHours};
  bool isWithinSchedule(DateTime now) {
    final m = now.hour * 60 + now.minute;
    if (startMinutes <= endMinutes) return days.contains(now.weekday) && m >= startMinutes && m < endMinutes;
    return m >= startMinutes ? days.contains(now.weekday) : m < endMinutes && days.contains(now.weekday == 1 ? 7 : now.weekday - 1);
  }
  static String formatTime(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  String get schedule => days.isEmpty ? (openingHours ?? 'Desconocido') : '${formatTime(startMinutes)} – ${formatTime(endMinutes)}';
}
class LoadingZoneMatch {
  final LoadingZone zone;
  final double meters;
  const LoadingZoneMatch(this.zone, this.meters);
}
