
class ScanRecord {
  final int? id;
  final String nombre, apellido, telefono, direccion, fecha, tipo;
  final double lat, lng;
  final bool visible;

  ScanRecord({
    this.id,
    required this.nombre,
    required this.apellido,
    required this.telefono,
    required this.direccion,
    required this.lat,
    required this.lng,
    this.visible = true,
    required this.fecha,
    this.tipo = 'E',
  });

  Map<String, dynamic> toMap() => {
    'id': id,
    'nombre': nombre,
    'apellido': apellido,
    'telefono': telefono,
    'direccion': direccion,
    'lat': lat,
    'lng': lng,
    'visible': visible ? 1 : 0,
    'fecha': fecha,
    'tipo': tipo,
  };

  factory ScanRecord.fromMap(Map<String, dynamic> m) =>
      ScanRecord(
        id: m['id'] as int?,
        nombre: m['nombre'] as String,
        apellido: m['apellido'] as String,
        telefono: m['telefono'] as String,
        direccion: m['direccion'] as String,
        lat: (m['lat'] as num).toDouble(),
        lng: (m['lng'] as num).toDouble(),
        visible: m['visible'] == 1,
        fecha: m['fecha'] as String,
        tipo: m['tipo'] == 'R' ? 'R' : 'E',
      );

  ScanRecord copyWith({
    int? id,
    String? nombre,
    String? apellido,
    String? telefono,
    String? direccion,
    double? lat,
    double? lng,
    bool? visible,
    String? fecha,
    String? tipo,
  }) =>
      ScanRecord(
        id: id ?? this.id,
        nombre: nombre ?? this.nombre,
        apellido: apellido ?? this.apellido,
        telefono: telefono ?? this.telefono,
        direccion: direccion ?? this.direccion,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
        visible: visible ?? this.visible,
        fecha: fecha ?? this.fecha,
        tipo: tipo ?? this.tipo,
      );
}
