import 'dart:async';
import 'package:AZIZ_GLS/services/image_crop_screen.dart';
import 'package:geolocator/geolocator.dart';
import 'dart:io';
import 'package:latlong2/latlong.dart' as ll;
import '../services/location_service.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import '../db/database_helper.dart';
import '../models/scan_record.dart';
import '../services/barcode_parser.dart';
import '../services/directions_service.dart';
import '../widgets/scan_tile.dart';
import 'map_screen.dart';
import '../services/route_timer_service.dart';
import 'timer_history_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<ScanRecord> _allRecords = [];
  List<ScanRecord> get _records => _allRecords.where((r) => r.tipo == (_currentTab == 1 ? 'R' : 'E')).toList();
  StreamSubscription<Position>? _homePositionStream;
  ll.LatLng? _homePosition;
  bool _startingGps = false;
  bool _loading = true;
  bool _refreshingNearest = false;
  int? _selectedDeliveryId;
  bool _selectionMode = false;
  bool _deletingSelected = false;
  bool _fabExpanded = false;
  final Set<String> _expandedGroups = <String>{};
  final Set<int> _selectedIds = <int>{};
  final RouteTimerService _routeTimer = RouteTimerService();
  int _tab = 0;
  int get _currentTab => _tab;
  set _currentTab(int value) { _tab = value; if (value != 2) _routeTimer.tipo = value == 1 ? 'R' : 'E'; }
  int _historyRevision = 0;

  @override
  void initState() {
    super.initState();
    _routeTimer.onHistoryChanged = () {
      if (mounted) setState(() => _historyRevision++);
    };
    _load();
    _startHomeGps();
  }

  @override
  void dispose() {
    _routeTimer.dispose();
    _homePositionStream?.cancel();
    super.dispose();
  }

  Future<void> _startHomeGps() async {
    if (_startingGps || _homePositionStream != null) return;
    _startingGps = true;
    try {
      final allowed = await LocationService.ensurePermission();
      if (!mounted || !allowed) return;
      _homePositionStream = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 10,
        ),
      ).listen((position) {
        if (!mounted) return;
        _applyHomePosition(position.latitude, position.longitude);
      }, onError: (Object error) {
        if (!mounted) return;
        setState(() { _homePosition = null; _selectedDeliveryId = null; });
        print('GPS lista: $error');
      });
      final pos = await LocationService.current();
      if (mounted && pos != null && _homePosition == null) {
        _applyHomePosition(pos.latitude, pos.longitude);
      }
    } catch (e) {
      print('GPS lista: $e');
    } finally {
      _startingGps = false;
    }
  }
Future<void> _openSupport() async {
  const phone = '678656787';

  const message =
      'Hola, necesito ayuda con la aplicación de reparto.';

  final uri = Uri.https(
    'wa.me',
    '/$phone',
    {'text': message},
  );

  try {
    final opened = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    );

    if (!opened) {
      throw Exception('No se pudo abrir WhatsApp');
    }
  } catch (e) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('No se pudo abrir WhatsApp'),
      ),
    );
  }
}

  void _applyHomePosition(double lat, double lng) {
    setState(() {
      _homePosition = ll.LatLng(lat, lng);
      _selectNearestFromGps();
    });
  }

  double _distanceTo(ScanRecord record) => const ll.Distance().as(
    ll.LengthUnit.Meter, _homePosition!, ll.LatLng(record.lat, record.lng));

  void _selectNearestFromGps() {
  _selectedDeliveryId = null;

  if (_homePosition == null) return;

  double best = double.infinity;

  for (final record in _records) {
    if (!record.visible ||
        !_hasNearbyCoordinates(record)) {
      continue;
    }

    final meters = _distanceTo(record);

    if (meters < best) {
      best = meters;
      _selectedDeliveryId = record.id;
    }
  }
}

  String _distanceLabel(List<ScanRecord> group) {
  if (_homePosition == null) {
    return 'GPS no disponible';
  }

  final meters = _groupDistance(group);

  if (!meters.isFinite) {
    return 'Distancia no disponible';
  }

  if (meters < 1000) {
    return '${meters.round()} m';
  }

  return '${(meters / 1000).toStringAsFixed(2)
      .replaceAll('.', ',')} km';
}

  Future<void> _load({bool showLoading = true}) async {
    if (showLoading) setState(() => _loading = true);
    final data = await DatabaseHelper.instance.getAll();
    final previousTimer = _routeTimer.activeTimer;
    await _routeTimer.refresh();
    if (!mounted) return;
    setState(() {
      _allRecords = data;
      _selectedIds.removeWhere((id) => !data.any((r) => r.id == id));
      if (_selectedDeliveryId != null &&
          !data.any((r) => r.id == _selectedDeliveryId)) {
        _selectedDeliveryId = null;
      }
      _selectNearestFromGps();
      _loading = false;
      _historyRevision++;
    });
    if (previousTimer != null && !_routeTimer.hasActiveTimer) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_currentTab == 1 ? 'Recogida finalizada. Pulsa START para la siguiente.' : 'Paquete finalizado. Pulsa START para el siguiente.'),
        backgroundColor: _currentTab == 1 ? Colors.blue : Colors.green,
      ));
    }
  }

  Future<void> _refreshNearest() async {
    if (_refreshingNearest || _loading || _deletingSelected) return;
    setState(() => _refreshingNearest = true);
    try {
      await _load(showLoading: false);
      if (!mounted) return;
      if (!_records.any((r) => r.visible)) return;
      final pos = await LocationService.current();
      if (!mounted) return;
      if (pos == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo obtener tu ubicación.')),
        );
        return;
      }
      _applyHomePosition(pos.latitude, pos.longitude);
      if (_homePositionStream == null) _startHomeGps();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo actualizar el destino: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshingNearest = false);
    }
  }

  String _lookupKey(String value) {
    var text = value.toLowerCase();
    const accents = {'á':'a','é':'e','í':'i','ó':'o','ú':'u','ü':'u'};
    accents.forEach((a,b) => text = text.replaceAll(a,b));
    return text.replaceAll('°','º').replaceAll(RegExp(r'[^a-z0-9ñº]'), '');
  }

  Future<void> _locatePackage() async {
    final query = await Navigator.push<ScanRecord>(context,
      MaterialPageRoute(builder: (_) => const _ScannerPage(locate: true)));
    if (!mounted || query == null) return;
    final matches = <Widget>[];
    final name = _lookupKey('${query.nombre} ${query.apellido}');
    final address = _lookupKey(query.direccion);
    for (final tipo in ['E', 'R']) {
      final groups = _groupedRecords(tipo);
      for (var i = 0; i < groups.length; i++) {
        final group = groups[i];
        for (var j = 0; j < group.length; j++) {
          final r = group[j];
          final sameName = _lookupKey('${r.nombre} ${r.apellido}') == name;
          final sameAddress = _lookupKey(r.direccion).startsWith(address);
          if (!sameAddress) continue;
          final number = group.length == 1 ? '${i+1}' : '${i+1}.${j+1}';
          matches.add(ListTile(
            leading: Text(number, style: const TextStyle(fontSize: 24, color: Colors.blue, fontWeight: FontWeight.bold)),
            title: Text('${r.nombre} ${r.apellido}'),
            subtitle: Text('${tipo == 'E' ? 'Entrega' : 'Recogida'} · ${sameName ? 'Nombre coincidente' : 'Solo dirección coincidente'}\n${r.direccion}'),
          ));
        }
      }
    }
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(matches.isEmpty ? 'Paquete no encontrado' : 'Posición en la lista'),
      content: SizedBox(width: double.maxFinite, child: matches.isEmpty
        ? const Text('No coincide la dirección. Revisa la lectura de la etiqueta.')
        : ListView(shrinkWrap: true, children: matches)),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar'))],
    ));
  }

  Future<void> _scan() async {
    final ScanRecord? newRecord = await Navigator.push<ScanRecord>(
      context,
      MaterialPageRoute(builder: (_) => const _ScannerPage()),
    );
    
    if (newRecord == null) return;

    await DatabaseHelper.instance.insert(newRecord);
    if (!mounted) return;
    setState(() { _currentTab = newRecord.tipo == 'R' ? 1 : 0; _selectedIds.clear(); _selectionMode = false; _selectedDeliveryId = null; });
    await _load();
    
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('✅ Guardado: ${newRecord.nombre} en ${newRecord.direccion}'),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  Future<void> _delete(ScanRecord r) async {
    if (r.id == null) return;
    await DatabaseHelper.instance.delete(r.id!);
    await _load();
  }

  void _toggleSelection(ScanRecord record) {
    final id = record.id;
    if (id == null || _deletingSelected) return;
    setState(() {
      if (!_selectedIds.add(id)) _selectedIds.remove(id);
    });
  }

  void _toggleSelectAll() {
    if (_deletingSelected) return;
    final allIds = _records.map((r) => r.id).whereType<int>().toSet();
    setState(() {
      if (allIds.isNotEmpty && _selectedIds.containsAll(allIds)) {
        _selectedIds.clear();
      } else {
        _selectedIds.addAll(allIds);
      }
    });
  }

  void _exitSelection() {
    if (_deletingSelected) return;
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  Future<void> _deleteSelected() async {
    if (_deletingSelected || _selectedIds.isEmpty) return;
    final ids = Set<int>.from(_selectedIds);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar entregas'),
        content: Text('¿Eliminar ${ids.length} entregas seleccionadas? '
            'Esta acción no se puede deshacer.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Eliminar', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _deletingSelected = true);
    try {
      final deleted = await DatabaseHelper.instance.deleteMany(ids);
      if (!mounted) return;
      setState(() {
        _selectionMode = false;
        _selectedIds.clear();
        _deletingSelected = false;
        if (_selectedDeliveryId != null && ids.contains(_selectedDeliveryId)) {
          _selectedDeliveryId = null;
        }
      });
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$deleted entregas finalizadas')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _deletingSelected = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al eliminar entregas: $e')),
      );
    }
  }

  Future<void> _deleteGroup(List<ScanRecord> group) async {
    if (_deletingSelected) return;
    final ids = group.map((r) => r.id).whereType<int>().toSet();
    if (ids.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar grupo'),
        content: Text('¿Eliminar los ${ids.length} paquetes de esta dirección?\n\n'
            '${group.first.direccion}\n\nEsta acción no se puede deshacer.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
            child: Text('Eliminar ${ids.length} paquetes',
              style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (!mounted || confirmed != true || _deletingSelected) return;
    setState(() => _deletingSelected = true);
    try {
      final deleted = await DatabaseHelper.instance.deleteMany(ids);
      if (!mounted) return;
      setState(() {
        _selectedIds.removeAll(ids);
        if (ids.contains(_selectedDeliveryId)) _selectedDeliveryId = null;
      });
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$deleted paquetes finalizados')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al eliminar grupo: $e')),
      );
    } finally {
      if (mounted) setState(() => _deletingSelected = false);
    }
  }

  Future<void> _editRecord(ScanRecord r) async {
    if (r.id == null || _deletingSelected) return;
    final edited = await Navigator.push<ScanRecord>(context,
      MaterialPageRoute(builder: (_) => _EditSavedRecordPage(record: r)));
    if (!mounted || edited == null) return;
    try {
      await DatabaseHelper.instance.update(edited);
      if (!mounted) return;
      await _load(showLoading: false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Etiqueta actualizada')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo guardar: $e')));
    }
  }

  // Abre la ficha de la dirección en la aplicación Google Maps.
  Future<void> _openAddressInGoogleMaps(ScanRecord r) async {
    final address = r.direccion.trim();
    if (address.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('La etiqueta no tiene dirección.')),
      );
      return;
    }
    final query = address;
    final uri = Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': query,
    });
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo abrir Google Maps.')),
      );
    }
  }

  void _openMap() {
    final visibles = _records.where((r) => r.visible).toList();
    if (visibles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No hay direcciones guardadas para mostrar.')),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MapScreen(
          records: visibles,
          onDestinationSelected: (record) {
            if (!mounted) return;
            setState(() => _selectedDeliveryId = record.id);
          },
        ),
      ),
    );
  }

List<List<ScanRecord>> _groupedRecords([String? tipo]) {
  final groups = <String, List<ScanRecord>>{};

  final records = tipo == null ? _records : _allRecords.where((r) => r.tipo == tipo).toList();

  for (var i = 0; i < records.length; i++) {
    final record = records[i];

    final address = record.direccion
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'\s*,\s*'), ',');

    final key = address.isEmpty
        ? 'empty:$i'
        : 'address:$address';

    groups.putIfAbsent(
      key,
      () => <ScanRecord>[],
    ).add(record);
  }

  final sortedGroups = groups.values.toList();

  // Ordenar desde el más cercano al más lejano.
  if (_homePosition != null) {
    sortedGroups.sort((a, b) {
      return _groupDistance(a).compareTo(
        _groupDistance(b),
      );
    });
  }

  return sortedGroups;
}
double _groupDistance(List<ScanRecord> group) {
  if (_homePosition == null) {
    return double.infinity;
  }

  double nearest = double.infinity;

  for (final record in group) {
    if (!record.visible ||
        !_hasNearbyCoordinates(record)) {
      continue;
    }

    final meters = _distanceTo(record);

    if (meters < nearest) {
      nearest = meters;
    }
  }

  return nearest;
}
  String _nearbyAddressKey(ScanRecord record) => record.direccion.trim()
      .toLowerCase().replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'\s*,\s*'), ',');

  bool _hasNearbyCoordinates(ScanRecord r) => r.lat.isFinite &&
      r.lng.isFinite && r.lat.abs() <= 90 && r.lng.abs() <= 180 &&
      (r.lat != 0 || r.lng != 0);

  Widget _buildNearbyServices(List<ScanRecord> group) {
    final isDelivery = group.first.tipo == 'E';
    final opposite = isDelivery ? 'R' : 'E';
    final color = isDelivery ? Colors.blue.shade800 : Colors.green.shade800;
    final singular = isDelivery ? 'recogida' : 'entrega';
    final plural = isDelivery ? 'recogidas' : 'entregas';
    final matches = <({ScanRecord record, double meters, bool sameAddress})>[];
    for (final r in _allRecords.where((r) => r.tipo == opposite && r.visible)) {
      double best = double.infinity;
      bool sameAddress = false;
      for (final origin in group.where((r) => r.visible)) {
        final address = _nearbyAddressKey(origin);
        if (address.isNotEmpty && address == _nearbyAddressKey(r)) {
          sameAddress = true;
          best = 0;
          break;
        }
        if (!_hasNearbyCoordinates(origin) || !_hasNearbyCoordinates(r)) continue;
        final meters = const ll.Distance().as(ll.LengthUnit.Meter,
          ll.LatLng(origin.lat, origin.lng), ll.LatLng(r.lat, r.lng));
        if (meters < best) best = meters;
      }
      if (best <= 300) matches.add((record: r, meters: best, sameAddress: sameAddress));
    }
    if (matches.isEmpty) return const SizedBox.shrink();
    matches.sort((a, b) => a.meters.compareTo(b.meters));
    final nearest = matches.first;
    final label = matches.length == 1 ? '1 $singular cercana' : '${matches.length} $plural cercanas';
    final ids = group.map((r) => r.id).join(',');
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      child: Material(
        color: isDelivery ? Colors.blue.shade50 : Colors.green.shade50,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          key: PageStorageKey('nearby:$opposite:$ids'),
          initiallyExpanded: false,
          leading: Icon(isDelivery ? Icons.inventory_2_outlined : Icons.local_shipping, color: color),
          title: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          subtitle: Text(nearest.sameAddress ? 'En la misma dirección' : 'La más cercana a ${nearest.meters.round()} m', style: TextStyle(color: color)),
          iconColor: color,
          collapsedIconColor: color,
          children: [
            for (final match in matches)
              ListTile(
                leading: Text(opposite, style: TextStyle(color: color, fontWeight: FontWeight.bold)),
                title: Text(match.record.direccion, style: const TextStyle(color: Colors.black87)),
                subtitle: Text(match.sameAddress ? 'En la misma dirección' : '${match.meters.round()} m en línea recta', style: TextStyle(color: color)),
                trailing: IconButton(
                  tooltip: 'Abrir en Google Maps',
                  icon: Icon(Icons.navigation, color: color),
                  onPressed: () => _openAddressInGoogleMaps(match.record),
                ),
              ),
          ],
        ),
      ),
    );
  }

  ScanRecord? get _greenPackage {
    for (final r in _records) {
      if (r.id != null && r.id == _selectedDeliveryId && r.visible) return r;
    }
    return null;
  }

  bool get _canOpenTimer => !_loading && !_deletingSelected &&
      (_routeTimer.hasActiveTimer || _greenPackage != null);

  Widget _buildTimerIcon() => AnimatedBuilder(
    animation: _routeTimer,
    builder: (context, _) => IconButton(
      tooltip: _routeTimer.hasActiveTimer
          ? 'Cronómetro: ${_routeTimer.formattedTime}' : 'Iniciar cronómetro',
      icon: Icon(_routeTimer.isPaused ? Icons.pause_circle_filled : Icons.timer,
        color: _routeTimer.hasActiveTimer ? Colors.red : _greenPackage == null ? Colors.grey : Colors.green, size: 28),
      onPressed: _canOpenTimer ? _showTimerPanel : null,
    ),
  );

  PreferredSizeWidget _buildTimerBar() => PreferredSize(
    preferredSize: const Size.fromHeight(40),
    child: AnimatedBuilder(
      animation: _routeTimer,
      builder: (context, _) => InkWell(
        onTap: _canOpenTimer ? _showTimerPanel : null,
        child: Container(
          height: 40,
          color: _routeTimer.isPaused ? const Color.fromARGB(183, 239, 108, 0)
              : _routeTimer.hasActiveTimer ? const Color.fromARGB(178, 211, 47, 47) : _greenPackage == null ? Colors.grey : const Color.fromARGB(178, 56, 142, 60),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(_routeTimer.isPaused ? Icons.pause_circle : Icons.timer,
              color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Text(_routeTimer.formattedTime, style: const TextStyle(
              color: Colors.white, fontSize: 21, fontWeight: FontWeight.bold)),
            const SizedBox(width: 12),
            Text(_routeTimer.isPaused ? 'EN PAUSA'
                : _routeTimer.hasActiveTimer ? (_currentTab == 1 ? 'EN RECOGIDA' : 'EN REPARTO') : _greenPackage == null ? 'DESACTIVADO' : 'START',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ]),
        ),
      ),
    ),
  );

  Widget _buildBottomNavigation() => BottomNavigationBar(
    currentIndex: _currentTab,
    selectedItemColor: Colors.green,
    unselectedItemColor: Colors.grey,
    type: BottomNavigationBarType.fixed,
    onTap: (index) {
      if (_deletingSelected) return;
      setState(() {
        _currentTab = index;
        _selectedDeliveryId = null;
        _selectNearestFromGps();
        {
          _selectionMode = false;
          _selectedIds.clear();
          _historyRevision++;
        }
      });
    },
    items: [
      BottomNavigationBarItem(icon: Icon(Icons.local_shipping_outlined),
        activeIcon: Icon(Icons.local_shipping), label: 'Entregas (${_allRecords.where((r) => r.tipo == 'E').length})'),
      BottomNavigationBarItem(icon: const Icon(Icons.inventory_2_outlined), label: 'Recogidas (${_allRecords.where((r) => r.tipo == 'R').length})'),
      BottomNavigationBarItem(icon: Icon(Icons.history), label: 'Historial'),
    ],
  );

  Future<bool> _runTimerAction(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Error del cronómetro: $e'), backgroundColor: Colors.red));
      }
      return false;
    }
  }

  Future<void> _showTimerPanel() async {
    // Reutilizar la consulta durante los ticks del cronómetro.
    final scanIdFutures = <int, Future<int?>>{};
    Future<int?> scanIdFor(int id) => scanIdFutures.putIfAbsent(
        id, () => DatabaseHelper.instance.getTimerScanId(id));
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => AnimatedBuilder(
        animation: _routeTimer,
        builder: (context, _) {
          final active = _routeTimer.hasActiveTimer;
          final paused = _routeTimer.isPaused;
          final busy = _routeTimer.busy;
          final timer = _routeTimer.activeTimer;
          final color = _currentTab == 1 ? Colors.blue : Colors.green;
          return SafeArea(child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.timer, color: color, size: 48),
              const SizedBox(height: 10),
              Text(_currentTab == 1 ? 'Cronómetro de recogida' : 'Cronómetro de reparto', style: const TextStyle(
                fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text(paused ? (_currentTab == 1 ? 'RECOGIDA EN PAUSA' : 'REPARTO EN PAUSA') : active ? (_currentTab == 1 ? 'RECOGIDA EN CURSO' : 'REPARTO EN CURSO')
                  : 'PREPARADO PARA EMPEZAR', style: TextStyle(
                    color: paused ? Colors.orange : color, fontWeight: FontWeight.bold)),
              if (active && timer?.id != null)
                FutureBuilder<int?>(key: ValueKey(timer!.id), future: scanIdFor(timer!.id!), builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) return const SizedBox.shrink();
                  final matches = _allRecords.where((r) => r.id == snapshot.data);
                  if (matches.isEmpty) return const Text('Cronómetro anterior: STOP no eliminará ningún paquete.');
                  final r = matches.first;
                  return Text('${r.nombre} ${r.apellido}\n${r.direccion}', textAlign: TextAlign.center);
                }),
              const SizedBox(height: 18),
              FittedBox(child: Text(_routeTimer.formattedTime, style: TextStyle(
                fontSize: 48, fontWeight: FontWeight.bold, color: color))),
              Text('Descanso: ${_routeTimer.formattedRest}',
                style: const TextStyle(color: Colors.orange, fontSize: 15)),
              const SizedBox(height: 20),
              Row(children: [
                _timerStat(Icons.inventory_2, 'Iniciales', (_currentTab == 1 ? timer?.initialCollectedPackages : timer?.initialDeliveredPackages) ?? (_records.isEmpty ? 0 : 1), Colors.blue),
                _timerStat(Icons.check_circle, 'Finalizados', (_currentTab == 1 ? timer?.collectedPackages : timer?.deliveredPackages) ?? 0, Colors.green),
                _timerStat(Icons.local_shipping, 'Pendientes', _records.length, Colors.orange),
              ]),
              const SizedBox(height: 24),
              if (!active)
                SizedBox(width: double.infinity, height: 54,
                  child: ElevatedButton.icon(
                    onPressed: busy || _greenPackage == null ? null : () async {
                      final chosen = _greenPackage;
                      if (chosen == null || chosen.id == null) return;
                      await _runTimerAction(() async {
                        await DatabaseHelper.instance.startRouteTimer(chosen.tipo, scanId: chosen.id);
                        await _routeTimer.refresh();
                      });
                    },
                    icon: const Icon(Icons.play_arrow), label: const Text('START'),
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                  )),
              if (active)
                Row(children: [
                  Expanded(child: ElevatedButton.icon(
                    onPressed: busy ? null : () async {
                      await _runTimerAction(paused ? _routeTimer.resume : _routeTimer.pause);
                    },
                    icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                    label: Text(paused ? 'CONTINUAR' : 'PAUSA'),
                    style: ElevatedButton.styleFrom(backgroundColor: paused ? Colors.green : Colors.orange,
                      foregroundColor: Colors.white, minimumSize: const Size(0, 54)),
                  )),
                  const SizedBox(width: 12),
                  Expanded(child: ElevatedButton.icon(
                    onPressed: busy || _deletingSelected ? null : () async {
                      if (timer?.id == null) return;
                      final id = timer!.id!;
                      final ok = await _runTimerAction(() async {
                        final bound = await DatabaseHelper.instance.getTimerScanId(id);
                        if (bound == null) {
                          await _routeTimer.stop();
                        } else {
                          await DatabaseHelper.instance.finishTimedPackage(id);
                          await _routeTimer.refresh();
                        }
                      });
                      if (!ok || !mounted) return;
                      await _load(showLoading: false);
                      if (!mounted) return;
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        const SnackBar(content: Text('Cronómetro finalizado. Historial actualizado.')),
                      );
                    },
                    icon: const Icon(Icons.stop), label: const Text('STOP'),
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.red,
                      foregroundColor: Colors.white, minimumSize: const Size(0, 54)),
                  )),
                ]),
              if (!active && _greenPackage == null)
                Padding(padding: const EdgeInsets.only(top: 12),
                  child: Text('Espera a que se seleccione un destino en verde.', textAlign: TextAlign.center)),
            ]),
          ));
        },
      ),
    );
  }

  Widget _timerStat(IconData icon, String label, int value, Color color) => Expanded(
    child: Column(children: [
      Icon(icon, color: color),
      const SizedBox(height: 5),
      Text('$value', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      Text(label, textAlign: TextAlign.center),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final groups = _groupedRecords();
    final selectedIndex = _selectedDeliveryId == null
        ? -1
        : groups.indexWhere((group) =>
            group.any((r) => r.id == _selectedDeliveryId));
    final selectedNumber = selectedIndex >= 0 ? selectedIndex + 1 : null;

    if (_currentTab == 2) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Historial de rutas'),
        ),
        body: TimerHistoryScreen(key: ValueKey(_historyRevision)),
        bottomNavigationBar: _buildBottomNavigation(),
      );
    }
    return Scaffold(
      appBar: AppBar(
        bottom: _buildTimerBar(),
        title: Text(_selectionMode
            ? '${_selectedIds.length} seleccionadas'
            : selectedNumber != null
                ? 'D Nº $selectedNumber · ${_records.length} ${_currentTab == 1 ? 'R' : 'E'}'
                : 'Ruta de ${_currentTab == 1 ? 'Recogidas' : 'Entregas'} (${_records.where((r) => r.visible).length})'),
        actions: [
          if (_selectionMode) ...[
            IconButton(
              tooltip: 'Seleccionar o desmarcar todas',
              icon: const Icon(Icons.select_all),
              onPressed: _deletingSelected ? null : _toggleSelectAll,
            ),
            IconButton(
              tooltip: 'Eliminar seleccionadas',
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              onPressed: _selectedIds.isEmpty || _deletingSelected
                  ? null : _deleteSelected,
            ),
            IconButton(
              tooltip: 'Cancelar selección',
              icon: const Icon(Icons.close),
              onPressed: _deletingSelected ? null : _exitSelection,
            ),
          ] else ...[
            IconButton(tooltip: 'Localizar paquete', icon: const Icon(Icons.manage_search, color: Colors.blue), onPressed: _locatePackage),
            IconButton(
              tooltip: 'Seleccionar entregas',
              icon: const Icon(Icons.checklist),
              onPressed: _records.isEmpty ? null : () {
                setState(() => _selectionMode = true);
              },
            ),
            _buildTimerIcon(),
            IconButton(
              tooltip: 'Actualizar y buscar destino más cercano',
              icon: _refreshingNearest
                  ? const SizedBox(width: 22, height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh),
              onPressed: _refreshingNearest || _loading || _deletingSelected
                  ? null : _refreshNearest,
            ),
          ],
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () => _load(showLoading: false),
              child: _records.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        SizedBox(
                          height: 300,
                          child: Center(
                            child: Text(
                              'Sin registros.\nUsa el botón + para escanear.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 16, color: Colors.grey),
                            ),
                          ),
                        ),
                      ],
                    )
                  :  ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: groups.length,
                  itemBuilder: (_, i) {
                    final group = groups[i];
                    final multiple = group.length > 1;
                    final groupKey = '${group.first.tipo}:${_nearbyAddressKey(group.first)}';
                    final expanded = _expandedGroups.contains(groupKey);
                    final selected = _selectedDeliveryId != null &&
                        group.any((r) => r.id == _selectedDeliveryId);
                    return Card(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      elevation: selected ? 6 : 3,
                      shadowColor: selected
                          ? const Color(0x5534A853)
                          : const Color(0x33475569),
                      surfaceTintColor: Colors.transparent,
                      color: selected ? const Color(0xFFECFDF5)
                          : multiple ? const Color(0xFFFFFBEB) : Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: BorderSide(
                          color: selected ? const Color(0xFF34A853)
                              : multiple ? const Color(0xFFFCD34D)
                              : const Color(0xFFE2E8F0),
                          width: selected ? 2 : 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                            child: Row(
                              children: [
                                if (selected) ...[
                                  const Icon(Icons.near_me, color: Color.fromARGB(200, 21, 128, 60), size: 18),
                                  const SizedBox(width: 6),
                                  const Expanded(
                                    child: Text('DESTINO SELECCIONADO',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: const Color(0xFF15803D),
                                        fontWeight: FontWeight.bold, fontSize: 13)),
                                  ),
                                ] else
                                  const Spacer(),
                                const SizedBox(width: 8),
                                Icon(Icons.near_me_outlined, size: 16,
                                  color: selected ? const Color(0xFF15803D) : const Color(0xFF64748B)),
                                const SizedBox(width: 5),
                                Text(_distanceLabel(group),
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold,
                                    color: selected ? const Color(0xFF15803D) : const Color(0xFF64748B))),
                              ],
                            ),
                          ),
                          if (multiple)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                              child: Row(children: [
                                Expanded(
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text('Destino Nº ${i + 1}',
                                        style: TextStyle(color: Colors.brown.shade800,
                                          fontWeight: FontWeight.bold)),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFFD54F),
                                          borderRadius: BorderRadius.circular(10),
                                          border: Border.all(color: const Color(0xFFF9A825)),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.inventory_2, size: 18, color: Color(0xFF4E342E)),
                                            const SizedBox(width: 6),
                                            Text('${group.length} paquetes',
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF4E342E),
                                              )),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: expanded ? 'Contraer paquetes' : 'Expandir paquetes',
                                  icon: Icon(expanded ? Icons.expand_less : Icons.expand_more,
                                    color: const Color(0xFF1E40AF), size: 30),
                                  onPressed: () => setState(() {
                                    if (expanded) {
                                      _expandedGroups.remove(groupKey);
                                    } else {
                                      _expandedGroups.add(groupKey);
                                    }
                                  }),
                                ),
                                IconButton(
                                  tooltip: 'Eliminar grupo completo',
                                  icon: const Icon(Icons.delete_sweep, color: Colors.red),
                                  onPressed: _deletingSelected || _selectionMode
                                      ? null : () => _deleteGroup(group),
                                ),
                              ]),
                            ),
                          for (var j = 0; j < (expanded ? group.length : 1); j++) ...[
                            if (j > 0) const Divider(height: 1),
                            InkWell(
                              onTap: () => _selectionMode
                                  ? _toggleSelection(group[j])
                                  : _editRecord(group[j]),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(children: [
                                    Padding(
                                      padding: const EdgeInsets.only(left: 10, right: 4),
                                      child: Container(
                                        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: const Color.fromARGB(179, 30, 64, 175),
                                          borderRadius: BorderRadius.circular(36),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(multiple ? '${i + 1}.${j + 1}' : '${i + 1}',
                                          style: const TextStyle(fontWeight: FontWeight.bold,
                                            fontSize: 22, color: Colors.white)),
                                      ),
                                    ),
                                    if (_selectionMode)
                                      Checkbox(
                                        value: group[j].id != null && _selectedIds.contains(group[j].id),
                                        onChanged: _deletingSelected ? null : (_) => _toggleSelection(group[j]),
                                      ),
                                    Expanded(
                                      child: IgnorePointer(
                                        ignoring: _selectionMode,
                                        child: ScanTile(record: group[j],
                                          onDelete: () => _delete(group[j])),
                                      ),
                                    ),
                                  ]),
                                  if (!_selectionMode)
                                    Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                                      TextButton.icon(onPressed: () => _editRecord(group[j]),
                                        icon: const Icon(Icons.edit), label: const Text('Modificar')),
                                      TextButton.icon(onPressed: () => _openAddressInGoogleMaps(group[j]),
                                        icon: const Icon(Icons.map), label: const Text('Google Maps')),
                                    ]),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                                    child: Text(_selectionMode
                                        ? 'Toca para marcar o desmarcar esta entrega'
                                        : 'Toca esta etiqueta para modificar sus datos',
                                      style: const TextStyle(fontSize: 11, color: const Color(0xFF64748B))),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (multiple && !expanded)
                            TextButton.icon(
                              onPressed: () => setState(() => _expandedGroups.add(groupKey)),
                              icon: const Icon(Icons.expand_more),
                              label: Text('Ver ${group.length - 1} paquetes más'),
                            ),
                          if (!_selectionMode) _buildNearbyServices(group),
                        ],
                      ),
                    );
                  },
                ),
            ),
     
bottomNavigationBar: _buildBottomNavigation(),
floatingActionButton: Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    if (_fabExpanded) ...[
      FloatingActionButton(
        heroTag: 'support',
        backgroundColor: const Color(0xFF25D366),
        shape: const CircleBorder(),
        tooltip: 'Soporte técnico',
        onPressed: () {
          setState(() => _fabExpanded = false);
          _openSupport();
        },
        child: const Icon(
          Icons.support_agent,
          color: Colors.white,
        ),
      ),
      const SizedBox(height: 12),

      FloatingActionButton(
        heroTag: 'btn_map',
        backgroundColor: Colors.blueAccent,
        shape: const CircleBorder(),
        tooltip: 'Ver mapa',
        onPressed: () {
          setState(() => _fabExpanded = false);
          _openMap();
        },
        child: const Icon(
          Icons.map,
          color: Colors.white,
        ),
      ),
      const SizedBox(height: 12),

      FloatingActionButton(
        heroTag: 'btn_scan',
        backgroundColor: Colors.green,
        shape: const CircleBorder(),
        tooltip: 'Escanear paquete',
        onPressed: () {
          setState(() => _fabExpanded = false);
          _scan();
        },
        child: const Icon(
          Icons.qr_code_scanner,
          color: Colors.white,
        ),
      ),
      const SizedBox(height: 12),
    ],

    // Botón principal del menú
    FloatingActionButton(
      heroTag: 'btn_menu',
      backgroundColor: const Color.fromARGB(178, 21, 101, 192),
      shape: const CircleBorder(),
      tooltip: _fabExpanded ? 'Cerrar menú' : 'Abrir menú',
      onPressed: () {
        setState(() {
          _fabExpanded = !_fabExpanded;
        });
      },
      child: AnimatedRotation(
        turns: _fabExpanded ? 0.125 : 0,
        duration: const Duration(milliseconds: 200),
        child: const Icon(
          Icons.add,
          color: Colors.white,
          size: 30,
        ),
      ),
    ),
  ],
),

        
    );
  }
}

/// Pantalla de escaneo mejorada con previsualización y opción de galería
class _ScannerPage extends StatefulWidget {
  final bool locate;
  const _ScannerPage({this.locate = false});
  @override
  State<_ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<_ScannerPage> {
  final ImagePicker _picker = ImagePicker();
  bool _isProcessing = false;
  File? _capturedImage;
  File? _originalImage;
  bool _isCropping = false;

  Future<void> _scanMatrix() async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);
    try {
      final candidate = await Navigator.push<GlsRecipient>(context,
        MaterialPageRoute(builder: (_) => const _MatrixScannerPage()));
      if (!mounted || candidate == null) return;
      final record = await Navigator.push<ScanRecord>(context,
        MaterialPageRoute(builder: (_) => _ReviewRecipientPage(initial: candidate, locate: widget.locate)));
      if (mounted && record != null) Navigator.pop(context, record);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  /// Captura desde la cámara nativa del móvil
  Future<void> _captureFromCamera() async {
    if (_isProcessing) return;

    final XFile? photo = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 100,
    );

    if (photo == null) return;

    setState(() {
      _originalImage = File(photo.path);
      _capturedImage = _originalImage;
      _isProcessing = false;
    });
  }

  /// Selecciona una imagen desde la galería / archivos (para PC/emulador)
  Future<void> _pickFromGallery() async {
    if (_isProcessing) return;

    final XFile? image = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 100,
    );

    if (image == null) return;

    setState(() {
      _originalImage = File(image.path);
      _capturedImage = _originalImage;
      _isProcessing = false;
    });
  }

  /// Permite seleccionar con el dedo la zona de la imagen que leerá el OCR.
  /// Se recorta siempre desde la foto original para poder repetir el recorte.
  Future<void> _cropImage() async {
    if (_originalImage == null || _isProcessing || _isCropping) return;
    setState(() => _isCropping = true);
    try {
      final cropped = await Navigator.push<File>(context,
        MaterialPageRoute(builder: (_) => ImageCropScreen(source: _originalImage!)),
      );
      if (!mounted) return;
      if (cropped != null) {
        setState(() => _capturedImage = cropped);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo recortar la imagen: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isCropping = false);
    }
  }

  void _resetPhoto() {
    setState(() {
      _capturedImage = null;
      _originalImage = null;
    });
  }

  /// OCR independiente del código de barras.
  Future<void> _processImage() async {
    if (_capturedImage == null || _isProcessing) return;
    setState(() => _isProcessing = true);
    final imagePath = _capturedImage!.path;
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);

    try {
      debugPrint('🚀 Iniciando OCR GLS: $imagePath');
      final input = InputImage.fromFilePath(imagePath);
      final recognized = await recognizer.processImage(input);
      debugPrint('📝 Texto detectado por OCR:\n${recognized.text}');

      if (recognized.text.trim().isEmpty) {
        throw const FormatException(
          'No se ha reconocido texto. Repite la foto con más luz y enfoque.',
        );
      }

      // Utilizar las posiciones de las líneas, no solo recognized.text.
      final candidate = BarcodeParser.extractFromRecognizedText(recognized);
      if (!mounted) return;
      if (candidate == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se encontró una dirección. Repite la foto o recorta la etiqueta.')),
        );
        return;
      }

      // Confirmación obligatoria: el OCR puede confundir destinatario/remitente.
      final record = await Navigator.push<ScanRecord>(
        context,
        MaterialPageRoute(builder: (_) => _ReviewRecipientPage(initial: candidate, locate: widget.locate)),
      );
      if (!mounted) return;
      if (record != null) Navigator.pop(context, record);
    } catch (e, stack) {
      debugPrint('❌ Error al procesar etiqueta GLS: $e');
      debugPrintStack(stackTrace: stack);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error de lectura: $e')),
        );
      }
    } finally {
      await recognizer.close();
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_capturedImage != null) {
      return _buildPreview();
    }
    return _buildCaptureScreen();
  }

  Widget _buildCaptureScreen() {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.locate ? 'Localizar paquete' : 'Capturar Etiqueta'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(40),
                  decoration: const BoxDecoration(
                    color: Colors.white10,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.camera_alt,
                    size: 80,
                    color: Colors.green,
                  ),
                ),
                const SizedBox(height: 32),
                const Text(
                  'Captura la etiqueta',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 40),
                  child: Text(
                    'Escanea Data Matrix / QR o utiliza OCR desde cámara o archivo.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                ),
              ],
            ),
          ),

          // 🚀 DOS BOTONES: Cámara y Galería
          Positioned(
            bottom: 60,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildActionButton(
                  icon: Icons.qr_code_scanner,
                  label: 'QR / Matrix',
                  color: Colors.orange,
                  onTap: _scanMatrix,
                ),
                // Botón "Cámara"
                _buildActionButton(
                  icon: Icons.camera_alt,
                  label: 'Cámara',
                  color: Colors.green,
                  onTap: _captureFromCamera,
                ),
                // Botón "Galería"
                _buildActionButton(
                  icon: Icons.photo_library,
                  label: 'Archivo',
                  color: Colors.blueAccent,
                  onTap: _pickFromGallery,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: color, width: 4),
              color: Colors.white,
            ),
            child: Icon(icon, color: color, size: 40),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreview() {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Revisar Foto'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            _resetPhoto();
          },
        ),
      ),
      body: Stack(
        children: [
          Center(
            child: InteractiveViewer(
              maxScale: 10,
              child: Image.file(
                _capturedImage!,
                fit: BoxFit.contain,
              ),
            ),
          ),
          Positioned(
            top: 20,
            left: 20,
            right: 20,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Recorta el nombre y la dirección si lo necesitas.\nDespués pulsa Procesar.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white, fontSize: 14),
              ),
            ),
          ),
          Positioned(
            bottom: 30,
            left: 16,
            right: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: OutlinedButton.icon(
                    onPressed: (_isProcessing || _isCropping) ? null : _cropImage,
                    icon: const Icon(Icons.crop),
                    label: Text(_isCropping ? 'Abriendo editor...' : 'Recortar imagen'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 56,
                        child: OutlinedButton.icon(
                          onPressed: (_isProcessing || _isCropping) ? null : _resetPhoto,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Reintentar'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: 56,
                        child: ElevatedButton.icon(
                          onPressed: (_isProcessing || _isCropping) ? null : _processImage,
                          icon: _isProcessing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.check),
                          label: Text(_isProcessing ? 'Procesando...' : 'Procesar'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Permite corregir los campos antes de geocodificar y guardar.
class _ReviewRecipientPage extends StatefulWidget {
  final GlsRecipient initial;
  final bool locate;
  const _ReviewRecipientPage({required this.initial, this.locate = false});
  @override
  State<_ReviewRecipientPage> createState() => _ReviewRecipientPageState();
}

class _ReviewRecipientPageState extends State<_ReviewRecipientPage> {
  late final TextEditingController name;
  late final TextEditingController street;
  late final TextEditingController postal;
  late final TextEditingController city;
  late final TextEditingController phone;
  bool working = false;
  String tipo = 'E';

  @override
  void initState() {
    super.initState();
    final r = widget.initial;
    name = TextEditingController(text: r.nombreCompleto);
    street = TextEditingController(text: r.direccion);
    postal = TextEditingController(text: r.codigoPostal);
    city = TextEditingController(text: r.ciudad);
    phone = TextEditingController(text: r.telefono);
  }

  @override
  void dispose() {
    name.dispose(); street.dispose(); postal.dispose(); city.dispose(); phone.dispose();
    super.dispose();
  }

  Future<void> confirm() async {
    if (working) return;
    if (widget.locate) {
      if (street.text.trim().isEmpty) return;
      final parts = name.text.trim().split(RegExp(r'\s+'));
      final address = street.text.trim() + (postal.text.trim().isEmpty ? '' : ', ${postal.text.trim()}');
      Navigator.pop(context, ScanRecord(nombre: parts.first, apellido: parts.skip(1).join(' '), telefono: phone.text, direccion: address, lat: 0.0, lng: 0.0, fecha: DateTime.now().toIso8601String()));
      return;
    }
    if (name.text.trim().isEmpty || street.text.trim().isEmpty ||
        !RegExp(r'^\d{5}$').hasMatch(postal.text.trim()) || city.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Revisa nombre, calle, código postal de 5 cifras y ciudad.')),
      );
      return;
    }
    setState(() => working = true);
    try {
      // Se comprueba antes de geocodificar y antes de guardar.
      // BarcodeParser guarda siempre la ciudad Sevilla.
      final addressToCheck =
          '${street.text.trim()}, ${postal.text.trim()}, Sevilla, España';
      final duplicate = await DatabaseHelper.instance.findByAddress(
        addressToCheck,
      );
      if (!mounted) return;

      if (duplicate != null) {
        final proceed = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Dirección duplicada'),
            content: Text(
              'Esta dirección ya está registrada:\n\n'
              '${duplicate.direccion}\n\n'
              '¿Quieres guardarla otra vez?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Guardar igualmente'),
              ),
            ],
          ),
        );
        if (!mounted || proceed != true) return;
      }

      final record = await BarcodeParser.createRecord(GlsRecipient(
        nombreCompleto: name.text, direccion: street.text,
        codigoPostal: postal.text, ciudad: city.text,
        telefono: phone.text, necesitaRevision: false,
      ));
      if (!mounted) return;
      if (record == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No se pudo localizar la dirección. Corrígela y vuelve a intentarlo.'),
        ));
      } else {
        Navigator.pop(context, record.copyWith(tipo: tipo));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error de geocodificación: $e')));
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Widget field(String label, TextEditingController controller, {TextInputType? keyboard}) =>
      Padding(padding: const EdgeInsets.only(bottom: 14), child: TextField(
        controller: controller, keyboardType: keyboard,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      ));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Confirmar destinatario')),
    body: ListView(padding: const EdgeInsets.all(18), children: [
      Text(widget.locate ? 'Comprueba los datos antes de buscar.' : 'Comprueba los datos antes de guardar. El OCR puede equivocarse.',
        style: TextStyle(fontSize: 15)),
      const SizedBox(height: 18),
      if (!widget.locate) SegmentedButton<String>(segments: const [ButtonSegment(value: 'E', label: Text('E · Entrega'), icon: Icon(Icons.local_shipping)), ButtonSegment(value: 'R', label: Text('R · Recogida'), icon: Icon(Icons.inventory_2))], selected: {tipo}, onSelectionChanged: working ? null : (values) => setState(() => tipo = values.first)),
      const SizedBox(height: 16),
      field('Nombre y apellidos', name),
      field('Calle y número', street),
      field('Código postal', postal, keyboard: TextInputType.number),
      field('Ciudad / municipio', city),
      field('Teléfono (opcional)', phone, keyboard: TextInputType.phone),
      const SizedBox(height: 12),
      ElevatedButton.icon(
        onPressed: working ? null : confirm,
        icon: working ? const SizedBox(width: 18, height: 18,
          child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check),
        label: Text(working ? 'Localizando...' : (widget.locate ? 'Buscar paquete' : 'Confirmar y guardar')),
      ),
    ]),
  );
}


class _MatrixScannerPage extends StatefulWidget {
  const _MatrixScannerPage();
  @override
  State<_MatrixScannerPage> createState() => _MatrixScannerPageState();
}

class _MatrixScannerPageState extends State<_MatrixScannerPage> {
  final MobileScannerController _controller = MobileScannerController(
    formats: [BarcodeFormat.dataMatrix, BarcodeFormat.qrCode],
  );
  bool _finished = false;
  String _message = 'Apunta al Data Matrix con los datos del destinatario';

  void _detect(BarcodeCapture capture) {
    if (_finished || !mounted) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null) continue;
      final candidate = BarcodeParser.extractFromBarcode(raw);
      if (candidate != null) {
        _finished = true;
        Navigator.pop(context, candidate);
        return;
      }
    }
    const message = 'Código sin datos GLS reconocibles. Prueba el otro código.';
    if (_message != message) setState(() => _message = message);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Escanear Data Matrix / QR')),
    body: Stack(fit: StackFit.expand, children: [
      MobileScanner(controller: _controller, onDetect: _detect),
      Center(child: IgnorePointer(child: Container(
        width: 220, height: 220,
        decoration: BoxDecoration(border: Border.all(color: Colors.green, width: 3),
          borderRadius: BorderRadius.circular(12)),
      ))),
      Positioned(bottom: 24, left: 16, right: 16, child: SafeArea(
        child: Container(padding: const EdgeInsets.all(16), color: Colors.black87,
          child: Text(_message, textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white))),
      )),
    ]),

  );
}


class _EditSavedRecordPage extends StatefulWidget {
  final ScanRecord record;
  const _EditSavedRecordPage({required this.record});
  @override
  State<_EditSavedRecordPage> createState() => _EditSavedRecordPageState();
}

class _EditSavedRecordPageState extends State<_EditSavedRecordPage> {
  late final TextEditingController name, surname, address, phone;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    final r = widget.record;
    name = TextEditingController(text: r.nombre);
    surname = TextEditingController(text: r.apellido);
    address = TextEditingController(text: r.direccion);
    phone = TextEditingController(text: r.telefono);
  }
  @override
  void dispose() {
    name.dispose(); surname.dispose(); address.dispose(); phone.dispose();
    super.dispose();
  }
  Future<void> save() async {
    if (busy) return;
    final r = widget.record;
    final n = name.text.trim(), a = address.text.trim();
    if (n.isEmpty || a.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Introduce nombre y dirección.')));
      return;
    }
    setState(() => busy = true);
    try {
      double lat = r.lat, lng = r.lng;
      if (a != r.direccion.trim() || (lat == 0 && lng == 0)) {
        final coords = await DirectionsService.geocodeAddress(a);
        if (!mounted) return;
        if (coords == null) throw Exception('No se pudo localizar la dirección. Revisa calle, portal y código postal.');
        lat = coords['lat']!; lng = coords['lng']!;
      }
      if (!mounted) return;
      Navigator.pop(context, r.copyWith(nombre: n, apellido: surname.text.trim(),
        direccion: a, telefono: phone.text.trim(), lat: lat, lng: lng));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
  Widget field(String label, TextEditingController controller, {TextInputType? keyboard}) => Padding(
    padding: const EdgeInsets.only(bottom: 16), child: TextField(controller: controller,
      enabled: !busy, keyboardType: keyboard, decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())));
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Modificar etiqueta')),
    body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
      field('Nombre', name), field('Apellidos', surname), field('Dirección completa', address),
      field('Teléfono', phone, keyboard: TextInputType.phone),
      FilledButton.icon(onPressed: busy ? null : save, icon: const Icon(Icons.save),
        label: Text(busy ? 'Localizando dirección...' : 'Guardar cambios')),
      TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
    ])),
  );
}
