import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as fm;
import 'package:google_maps_flutter/google_maps_flutter.dart' as gm;
import 'package:latlong2/latlong.dart' as ll;
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/scan_record.dart';
import '../services/directions_service.dart';
import '../services/location_service.dart';
import '../db/database_helper.dart';

class MapScreen extends StatefulWidget {
  final List<ScanRecord> records;
  final ValueChanged<ScanRecord>? onDestinationSelected;
  const MapScreen({
    super.key,
    required this.records,
    this.onDestinationSelected,
  });
  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final fm.MapController _osmController = fm.MapController();
  gm.GoogleMapController? _googleController;
  bool _osmReady = false;
  bool _followUser = true;
  bool _routeLoading = false;
  int _routeRequestId = 0;
  DateTime? _lastRouteUpdate;
  double _osmZoom = 15.0;
  double _travelHeading = 0.0;
  ll.LatLng? _previousGps;
  bool _programmaticGoogleCamera = false;
  Timer? _googleCameraGuard;

  void _updateHeading(Position position, ll.LatLng next) {
    // Ignora rumbos imprecisos cuando el usuario está parado.
    if (position.speed >= 0.8 && position.heading.isFinite && position.heading >= 0) {
      _travelHeading = position.heading % 360;
    } else if (_previousGps != null &&
        ll.Distance().as(ll.LengthUnit.Meter, _previousGps!, next) >= 8 &&
        position.accuracy <= 35) {
      _travelHeading = (Geolocator.bearingBetween(
        _previousGps!.latitude, _previousGps!.longitude,
        next.latitude, next.longitude,
      ) + 360) % 360;
    }
    _previousGps = next;
  }

  void _moveGoogle(gm.LatLng target, double zoom) {
    if (_googleController == null || !_followUser) return;
    _programmaticGoogleCamera = true;
    _googleCameraGuard?.cancel();
    _googleController!.animateCamera(gm.CameraUpdate.newCameraPosition(
      gm.CameraPosition(target: target, zoom: zoom, bearing: _travelHeading),
    ));
    _googleCameraGuard = Timer(const Duration(milliseconds: 900), () {
      _programmaticGoogleCamera = false;
    });
  }

  void _moveOsm(ll.LatLng position, [double? zoom]) {
    if (!mounted || _useGoogle || !_osmReady) return;
    final targetZoom = zoom ?? _osmZoom;
    _osmController.move(position, targetZoom);
    // La cámara se gira en sentido contrario al rumbo de avance.
    _osmController.rotate(-_travelHeading);
    _osmZoom = targetZoom;
  }

  bool _useGoogle = false;
  List<ll.LatLng> _routePoints = [];
  ll.LatLng? _myPos;
  ScanRecord? _nearest;
  late List<ScanRecord> _records;
  String _currentMode = 'walking';
  
  final ll.Distance _distance = const ll.Distance();
  
  // 🚀 STREAM DEL GPS PARA TIEMPO REAL
  StreamSubscription<Position>? _positionStream;

  @override
  void initState() {
    super.initState();
    _records = List.from(widget.records);
    _init();
    _startRealtimeLocation(); // 🚀 Activar GPS en tiempo real
  }

  @override
  void dispose() {
    _positionStream?.cancel(); // Cancelar el stream al cerrar
    _googleCameraGuard?.cancel();
    _routeRequestId++;
    _googleController?.dispose();
    _osmController.dispose();
    super.dispose();
  }

  // 🚀 ESCUCHAR EL GPS EN TIEMPO REAL
  void _startRealtimeLocation() async {
    // Verificar permisos
    final hasPermission = await LocationService.ensurePermission();
    if (!hasPermission || !mounted) return;

    _positionStream = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5, // Actualizar cada 5 metros
      ),
    ).listen((Position position) {
      if (!mounted) return;
      
      final newPos = ll.LatLng(position.latitude, position.longitude);
      _updateHeading(position, newPos);
      
      setState(() {
        _myPos = newPos;
      });

      // Solo seguir si el usuario no está explorando manualmente.
      if (!_followUser) return;
      if (_useGoogle) {
        _moveGoogle(gm.LatLng(newPos.latitude, newPos.longitude), 17);
      } else {
        _moveOsm(newPos);
      }
    });
  }

  Future<void> _init() async {
    final pos = await LocationService.current();
    if (pos == null || !mounted) return;
    setState(() {
      _myPos = ll.LatLng(pos.latitude, pos.longitude);
    });

    _records.sort((a, b) {
      final distA = _distance.as(ll.LengthUnit.Meter, _myPos!, ll.LatLng(a.lat, a.lng));
      final distB = _distance.as(ll.LengthUnit.Meter, _myPos!, ll.LatLng(b.lat, b.lng));
      return distA.compareTo(distB);
    });

    if (!mounted) return;
    _nearest = _records.isNotEmpty ? _records.first : null;
    if (_nearest != null) widget.onDestinationSelected?.call(_nearest!);
    await _drawRoute();
  }

  Future<void> _drawRoute() async {
    final requestId = ++_routeRequestId;
    if (_myPos == null || _nearest == null) {
      if (mounted) {
        setState(() {
          _routePoints = [];
          _routeLoading = false;
        });
      }
      return;
    }
    final origin = _myPos!;
    final destination = _nearest!;
    setState(() {
      _routeLoading = true;
      _routePoints = [];
    });
    final route = await DirectionsService.getRoute(
      origin.latitude, origin.longitude,
      destination.lat, destination.lng,
      mode: _currentMode,
    );
    if (!mounted || requestId != _routeRequestId) return;
    setState(() {
      _routePoints = route;
      _routeLoading = false;
      _lastRouteUpdate = DateTime.now();
    });
    if (route.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo calcular la ruta. Revisa la conexión.')),
      );
    }
    if (_followUser) _centerOnUser(zoom: 16);
  }

  void _centerOnUser({double zoom = 17}) {
    if (_myPos == null || !mounted) return;
    setState(() => _followUser = true);
    final p = _myPos!;
    if (_useGoogle) {
      _moveGoogle(gm.LatLng(p.latitude, p.longitude), zoom);
    } else {
      _moveOsm(p, zoom);
    }
  }

  void _stopFollowing() {
    if (_followUser && mounted) setState(() => _followUser = false);
  }

  void _showTransportSelector(ScanRecord r) {
    showModalBottomSheet(
      context: context,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('¿Cómo quieres ir?',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Destino: ${r.nombre} (${r.direccion})',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, color: Colors.grey)),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildTransportOption(Icons.directions_bike, 'Bici', 'cycling', r),
                _buildTransportOption(Icons.directions_walk, 'A pie', 'walking', r),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransportOption(IconData icon, String label, String mode, ScanRecord r) {
    return Expanded(
      child: InkWell(
        onTap: () async {
          Navigator.pop(context);
          setState(() {
            _currentMode = mode;
            _nearest = r;
          });
          widget.onDestinationSelected?.call(r);
          await _drawRoute();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Ruta actualizada: $label'),
                backgroundColor: Colors.green,
                duration: const Duration(seconds: 2),
              ),
            );
          }
        },
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _currentMode == mode 
                    ? Colors.green.withOpacity(0.3) 
                    : Colors.blue.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 32, 
                  color: _currentMode == mode ? Colors.green : Colors.blue),
            ),
            const SizedBox(height: 8),
            Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  Future<void> _launchGoogleMaps(ScanRecord r, String mode) async {
    final address = r.direccion.trim();
    if (address.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('La etiqueta no tiene dirección.')),
        );
      }
      return;
    }
    final url = Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': address,
    });
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (e) {
      debugPrint('Error al abrir Google Maps: $e');
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo abrir Google Maps.')),
      );
    }
  }

  void _showDetails(ScanRecord r) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${r.nombre} ${r.apellido}',
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Row(children: [
              const Icon(Icons.location_on, color: Colors.red, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text(r.direccion, style: const TextStyle(fontSize: 16))),
            ]),
            const SizedBox(height: 8),
            if (r.telefono.isNotEmpty)
              Row(children: [
                const Icon(Icons.phone, color: Colors.blue, size: 20),
                const SizedBox(width: 8),
                Text(r.telefono, style: const TextStyle(fontSize: 16)),
              ]),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: () {
                  Navigator.pop(context);
                  _showTransportSelector(r);
                },
                icon: const Icon(Icons.navigation, size: 24),
                label: const Text('Elegir cómo ir',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.blue,
                  side: const BorderSide(color: Colors.blue),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () {
                  Navigator.pop(context);
                  _launchGoogleMaps(r, _currentMode);
                },
                icon: const Icon(Icons.map, size: 20),
                label: const Text('Abrir en Google Maps (navegación)'),
              ),
            ),
            const SizedBox(height: 12),
            Row(children: [
              if (r.telefono.isNotEmpty)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => launchUrl(Uri.parse('tel:${r.telefono}')),
                    icon: const Icon(Icons.call),
                    label: const Text('Llamar'),
                  ),
                ),
              if (r.telefono.isNotEmpty) const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red,
                    side: const BorderSide(color: Colors.red),
                  ),
                  onPressed: () async {
                    if (r.id != null) {
                      await DatabaseHelper.instance.delete(r.id!);
                    }
                    setState(() => _records.removeWhere((x) => x.id == r.id));
                    Navigator.pop(context);
                    _init();
                  },
                  icon: const Icon(Icons.delete),
                  label: const Text('Eliminar'),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  // Conexiones directas, no caminos peatonales calculados.
  List<ll.LatLng> get _initialApproachPoints {
    if (_routePoints.isEmpty || _myPos == null || _routeLoading) return [];
    return _approach(_myPos!, _routePoints.first);
  }

  List<ll.LatLng> get _finalApproachPoints {
    if (_routePoints.isEmpty || _nearest == null || _routeLoading) return [];
    return _approach(_routePoints.last, ll.LatLng(_nearest!.lat, _nearest!.lng));
  }

  List<ll.LatLng> _approach(ll.LatLng start, ll.LatLng end) {
    final meters = _distance.as(ll.LengthUnit.Meter, start, end);
    return meters < 1 ? [] : [start, end];
  }

  List<fm.CircleMarker> _approachDots(List<ll.LatLng> points) {
    if (points.length < 2) return [];
    final start = points.first;
    final end = points.last;
    final meters = _distance.as(ll.LengthUnit.Meter, start, end);
    final count = (meters / 3).ceil().clamp(1, 100).toInt();
    return List.generate(count + 1, (i) {
      final t = i / count;
      return fm.CircleMarker(
        point: ll.LatLng(
          start.latitude + (end.latitude - start.latitude) * t,
          start.longitude + (end.longitude - start.longitude) * t,
        ),
        radius: 3.5,
        color: Colors.blueAccent,
        borderColor: Colors.white,
        borderStrokeWidth: 1,
        useRadiusInMeter: false,
      );
    });
  }

  Widget _buildOSMMap() {
    return fm.FlutterMap(
      mapController: _osmController,
      options: fm.MapOptions(
        initialCenter: _myPos!,
        initialZoom: 15.0,
        onMapReady: () {
          _osmReady = true;
          if (_followUser && _myPos != null) _moveOsm(_myPos!, 15);
        },
        onPositionChanged: (camera, hasGesture) {
          _osmZoom = camera.zoom;
          if (hasGesture) _stopFollowing();
        },
      ),
      children: [
        fm.TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.example.barcode_map_app',
        ),
        fm.PolylineLayer(
          polylines: [
            fm.Polyline(
              points: _routePoints,
              color: Colors.green,
              strokeWidth: 5.0,
            ),
          ],
        ),
        fm.CircleLayer(
          circles: [
            ..._approachDots(_initialApproachPoints),
            ..._approachDots(_finalApproachPoints),
          ],
        ),
        fm.MarkerLayer(
          markers: [
            fm.Marker(
              point: _myPos!,
              width: 40, height: 40,
              child: const Icon(Icons.my_location, color: Colors.blue, size: 30),
            ),
            
..._records.map((r) {
              final isNearest = _nearest?.id == r.id;
              final nombreCompleto =
                  '${r.nombre} ${r.apellido}'.trim();

              return fm.Marker(
                point: ll.LatLng(r.lat, r.lng),
                width: 260,
                height: 76,
                alignment: Alignment.bottomCenter,
                rotate: true, // Los nombres permanecen horizontales al girar el mapa.
                child: GestureDetector(
                  onTap: () => _showDetails(r),
                  behavior: HitTestBehavior.translucent,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // El pico del marcador queda sobre la coordenada exacta.
                      Positioned(
                        left: 111,
                        bottom: 0,
                        child: Icon(
                          Icons.location_on,
                          color: isNearest ? Colors.green : Colors.red,
                          size: 38,
                        ),
                      ),
                      // Nombre desplazado a la derecha del punto de entrega.
                      // Así no queda encima del inicio/final del trayecto.
                      if (nombreCompleto.isNotEmpty)
                        Positioned(
                            left: 160,
                            bottom: 40,
                            width: 96,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.94),
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(color: Colors.black12),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black12,
                                  blurRadius: 3,
                                ),
                              ],
                            ),
                            child: Text(
                              nombreCompleto,
                              textAlign: TextAlign.left,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.black87,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }),

          ],
        ),
      ],
    );
  }

  Widget _buildGoogleMap() {
    return gm.GoogleMap(
      mapType: gm.MapType.normal,
      mapToolbarEnabled: false,
      onMapCreated: (c) {
        _googleController = c;
        if (_followUser && _myPos != null) _centerOnUser(zoom: 15);
      },
      onCameraMoveStarted: () {
        if (!_programmaticGoogleCamera) _stopFollowing();
      },
      initialCameraPosition: gm.CameraPosition(
        target: gm.LatLng(_myPos!.latitude, _myPos!.longitude),
        zoom: 15,
        bearing: _travelHeading,
      ),
      myLocationEnabled: true,
      myLocationButtonEnabled: false,
      markers: {
        gm.Marker(
          markerId: const gm.MarkerId('me'),
          position: gm.LatLng(_myPos!.latitude, _myPos!.longitude),
          icon: gm.BitmapDescriptor.defaultMarkerWithHue(gm.BitmapDescriptor.hueAzure),
        ),
        ..._records.map((r) {
          final isNearest = _nearest?.id == r.id;
          final nombreCompleto = '${r.nombre} ${r.apellido}'.trim();
          return gm.Marker(
            markerId: gm.MarkerId('rec_${r.id}'),
            position: gm.LatLng(r.lat, r.lng),
            icon: gm.BitmapDescriptor.defaultMarkerWithHue(
              isNearest ? gm.BitmapDescriptor.hueGreen : gm.BitmapDescriptor.hueRed,
            ),
            infoWindow: gm.InfoWindow(title: nombreCompleto, snippet: r.direccion),
            onTap: () => _showDetails(r),
          );
        }),
      },
      polylines: {
        gm.Polyline(
          polylineId: const gm.PolylineId('route'),
          points: _routePoints
              .map((p) => gm.LatLng(p.latitude, p.longitude))
              .toList(),
          color: Colors.green,
          width: 5,
        ),
        if (_initialApproachPoints.isNotEmpty)
          gm.Polyline(
            polylineId: const gm.PolylineId('initial_approach'),
            points: _initialApproachPoints
                .map((p) => gm.LatLng(p.latitude, p.longitude))
                .toList(),
            color: Colors.blueAccent,
            width: 5,
            patterns: [gm.PatternItem.dot, gm.PatternItem.gap(10)],
          ),
        if (_finalApproachPoints.isNotEmpty)
          gm.Polyline(
            polylineId: const gm.PolylineId('final_approach'),
            points: _finalApproachPoints
                .map((p) => gm.LatLng(p.latitude, p.longitude))
                .toList(),
            color: Colors.blueAccent,
            width: 5,
            patterns: [gm.PatternItem.dot, gm.PatternItem.gap(10)],
          ),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_myPos == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(_useGoogle ? 'Mapa (Google)' : 'Mapa (OSM)'),
      ),
      body: Stack(
        children: [
          _useGoogle ? _buildGoogleMap() : _buildOSMMap(),
          if (_routeLoading) const Positioned(
            top: 75, left: 20, right: 20,
            child: LinearProgressIndicator(),
          ),

          Positioned(
            top: 16,
            right: 16,
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(30),
                boxShadow: const [
                  BoxShadow(color: Colors.black26, blurRadius: 8),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildMapToggle('OSM', false),
                  _buildMapToggle('Google', true),
                ],
              ),
            ),
          ),

          Positioned(
            bottom: 30,
            left: 20,
            right: 20,
            child: Row(
              children: [
                FloatingActionButton.small(
                  heroTag: 'center',
                  backgroundColor: Colors.white,
                  onPressed: () => _centerOnUser(),
                  child: Icon(_followUser ? Icons.gps_fixed : Icons.gps_not_fixed, color: Colors.blue),
                ),
                const SizedBox(width: 12),
                if (_nearest != null)
                  Expanded(
                    child: SizedBox(
                      height: 60,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.blueAccent,
                          foregroundColor: Colors.white,
                          elevation: 8,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30),
                          ),
                        ),
                        onPressed: () => _showTransportSelector(_nearest!),
                        icon: const Icon(Icons.navigation, size: 28),
                        label: Text(
                          'Ir a ${_nearest!.nombre} ${_nearest!.apellido}',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMapToggle(String label, bool isGoogle) {
    final active = _useGoogle == isGoogle;
    return GestureDetector(
      onTap: () {
        if (_useGoogle != isGoogle) {
          _osmReady = false;
          _googleController = null;
          setState(() => _useGoogle = isGoogle);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _myPos == null) return;
            if (isGoogle && _followUser) {
              _moveGoogle(gm.LatLng(_myPos!.latitude, _myPos!.longitude), 15);
            } else if (_followUser) {
              _moveOsm(_myPos!, 15);
            }
          });
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: active ? Colors.blue : Colors.transparent,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : Colors.black87,
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
      ),
    );
  }
}