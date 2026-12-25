import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:url_launcher/url_launcher.dart';
import '../models/loading_zone.dart';
import '../models/scan_record.dart';
class LoadingZonesService {
  LoadingZonesService._();
  static final instance = LoadingZonesService._();
  List<LoadingZone> _zones = [];
  bool _loaded = false;
  List<LoadingZone> get zones => List.unmodifiable(_zones);
  static bool validCoordinates(double lat, double lng) => lat.isFinite && lng.isFinite && lat.abs() <= 90 && lng.abs() <= 180 && (lat != 0 || lng != 0);
  Future<void> load() async {
    if (_loaded) return;
    final data = jsonDecode(await rootBundle.loadString('assets/loading_zones_sevilla.json')) as List;
    _zones = data.map((e) => LoadingZone.fromJson(Map<String,dynamic>.from(e))).where((z) => z.verified && validCoordinates(z.lat,z.lng) && z.startMinutes >= 0 && z.startMinutes < 1440 && z.endMinutes >= 0 && z.endMinutes <= 1440 && z.days.every((d) => d >= 1 && d <= 7)).toList();
    _loaded = true;
  }
  double distance(double a,double b,double c,double d) => const ll.Distance().as(ll.LengthUnit.Meter,ll.LatLng(a,b),ll.LatLng(c,d));
  List<LoadingZoneMatch> nearest({required double lat, required double lng, double radius = 300, int limit = 3, DateTime? now}) {
    if (!validCoordinates(lat,lng)) return [];
    final time = now ?? DateTime.now();
    final matches = _zones.map((z) => LoadingZoneMatch(z,distance(lat,lng,z.lat,z.lng))).where((m) => m.meters <= radius).toList();
    matches.sort((a,b) { final x = a.zone.isWithinSchedule(time), y = b.zone.isWithinSchedule(time); return x != y ? (x ? -1 : 1) : a.meters.compareTo(b.meters); });
    return matches.take(limit).toList();
  }
  List<ScanRecord> nearbyPackages(LoadingZone zone,List<ScanRecord> records,{double radius = 150}) => records.where((r) => r.visible && validCoordinates(r.lat,r.lng) && distance(zone.lat,zone.lng,r.lat,r.lng) <= radius).toList();
  Future<bool> navigate(LoadingZone zone) => launchUrl(Uri.https('www.google.com','/maps/search/',{'api':'1','query':'${zone.lat},${zone.lng}'}),mode: LaunchMode.externalApplication);
}
