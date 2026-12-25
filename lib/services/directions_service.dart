import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class DirectionsService {
  static DateTime? _lastGeocodeRequest;
  static Future<void> _geocodeQueue = Future<void>.value();

  static Future<Map<String, double>?> geocodeAddress(String address) {
    final task = _geocodeQueue.then((_) => _geocodeWithFallback(address));
    _geocodeQueue = task.then<void>((_) {}, onError: (Object e, StackTrace s) {});
    return task;
  }

  static Future<Map<String, double>?> _geocodeWithFallback(String address) async {
    final original = address.trim();
    if (original.isEmpty) return null;
    try {
      final result = await _searchAddress(original);
      if (result != null) return result;
      final simplified = _simplifyAddress(original);
      if (simplified != original) return await _searchAddress(simplified);
      return null;
    } catch (e) {
      print('Geocodificación fallida: $e');
      return null;
    }
  }

  static String _simplifyAddress(String address) {
    // Solo elimina complementos posteriores al número del portal.
    // Conserva el nombre de la calle, el número y los campos de localidad.
    final parts = address.split(',');
    parts[0] = parts[0].replaceFirstMapped(
      RegExp(r'(\d+[a-z]?)\s+(?:casa|piso|puerta|bloque|escalera|bajo|planta|portal|ático|atico)\b.*$', caseSensitive: false),
      (match) => match.group(1)!,
    );
    return parts.join(',').trim();
  }

  static Future<Map<String, double>?> _searchAddress(String address) async {
    final last = _lastGeocodeRequest;
    if (last != null) {
      final remaining = const Duration(milliseconds: 1100) - DateTime.now().difference(last);
      if (remaining > Duration.zero) await Future<void>.delayed(remaining);
    }
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': address, 'format': 'json', 'limit': '1', 'countrycodes': 'es',
    });
    _lastGeocodeRequest = DateTime.now();
    final res = await http.get(uri, headers: {
      'User-Agent': 'BarcodeMapApp/1.0 (contacto@barcodeapp.com)',
      'Accept-Language': 'es',
    }).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) throw StateError('HTTP ${res.statusCode}');
    final data = jsonDecode(res.body) as List<dynamic>;
    if (data.isEmpty) return null;
    return {
      'lat': double.parse(data.first['lat'].toString()),
      'lng': double.parse(data.first['lon'].toString()),
    };
  }

  /// Usa perfiles de bicicleta y peatón de routing.openstreetmap.de.
  /// Servicio público de demostración: no garantiza disponibilidad ni SLA.
  static Future<List<LatLng>> getRoute(
    double oLat, double oLng, double dLat, double dLng, {
    String mode = 'walking',
  }) async {
    final bicycle = mode == 'cycling' || mode == 'bicycling';
    final endpoint = bicycle ? 'routed-bike' : 'routed-foot';
    final uri = Uri.https(
      'routing.openstreetmap.de',
      '/$endpoint/route/v1/driving/$oLng,$oLat;$dLng,$dLat',
      {'overview': 'full', 'geometries': 'geojson', 'steps': 'false'},
    );
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        print('Ruta HTTP ${res.statusCode}: $endpoint');
        return [];
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final routes = data['routes'] as List<dynamic>?;
      if (routes == null || routes.isEmpty) return [];
      final geometry = routes.first['geometry'] as Map<String, dynamic>;
      final coords = geometry['coordinates'] as List<dynamic>;
      return coords.map((point) {
        final p = point as List<dynamic>;
        return LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble());
      }).toList();
    } catch (e) {
      print('Error obteniendo ruta $mode: $e');
      return [];
    }
  }
}
