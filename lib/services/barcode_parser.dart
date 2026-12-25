import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'directions_service.dart';
import 'address_corrector.dart';
import '../models/scan_record.dart';

/// Datos editables: no se almacenan códigos de barras ni seguimientos.
class GlsRecipient {
  final String nombreCompleto;
  final String direccion;
  final String codigoPostal;
  final String ciudad;
  final String telefono;
  final bool necesitaRevision;

  const GlsRecipient({
    required this.nombreCompleto,
    required this.direccion,
    required this.codigoPostal,
    required this.ciudad,
    required this.telefono,
    required this.necesitaRevision,
  });
}

class _OcrLine {
  final String text;
  final double x;
  final double y;
  final int index;
  const _OcrLine(this.text, this.x, this.y, this.index);
}

class BarcodeParser {
  static final _cp = RegExp(r'(?<!\d)(?:ES[\s-]*)?([0-5]\d{4})(?!\d)', caseSensitive: false);
  static final _street = RegExp(
    r'(?<!\w)(?:c\s*[./]\s*|calle\b|avda?\.?\s*|avenida\b|plaza\b|pza\.?\s*|paseo\b|ps[o]?\.?\s*|camino\b|carretera\b|ctra\.?\s*|ronda\b|traves[ií]a\b|pasaje\b|bulevar\b|alameda\b|glorieta\b|rambla\b|cuesta\b|urbanizaci[oó]n\b|urb\.?\s*|pol[ií]gono\b|pol\.?\s*|partida\b|diseminado\b|sector\b|parcela\b|finca\b)',
    caseSensitive: false,
  );
  // Complementos habituales de dirección: piso, puerta, bloque y escalera.
  // Complementos en líneas independientes: "3º D", "3 D", "Piso 3",
  // "Puerta B", "Bloque 2", "Escalera A", "3º Dcha", etc.
  static final _unit = RegExp(
    r'^(?:(?:piso|planta|pta\.?|puerta|portal|bloque|blq\.?|escalera|esc\.?|ático|atico|bajo)\s*[:.\-]?\s*)?(?:\d{1,2}\s*[º°ªo]?\s*[-/]?\s*(?:[A-Za-z]|dcha\.?|izq\.?|derecha|izquierda)?|(?:bajo|ático|atico)\s*[A-Za-z]?|(?:portal|bloque|escalera|esc\.?|piso|planta|puerta|pta\.?)\s*[A-Za-z0-9º°ª/-]{1,12})$',
    caseSensitive: false,
  );
  static final _compoundUnit = RegExp(
    r'^(?:(?:piso|planta)\s*)?\d{1,2}\s*[º°ªo]?\s*(?:(?:pta\.?|puerta)\s*)?[A-Za-z](?:\s+(?:dcha\.?|izq\.?))?$',
    caseSensitive: false,
  );
  static final _phone = RegExp(r'(?<!\d)(?:\+34[\s.-]*)?([6789]\d{2}[\s.-]?\d{3}[\s.-]?\d{3})(?!\d)');
  static final _person = RegExp(r"^[A-Za-zÁÉÍÓÚÜÑáéíóúüñÀ-ÿ'’-]+(?:\s+[A-Za-zÁÉÍÓÚÜÑáéíóúüñÀ-ÿ'’-]+){1,5}$");
  static final _recipientPrefix = RegExp(r'^(?:destinatario|recipient|consignee|entregar a|ship to|para)\s*[:\-]?\s*', caseSensitive: false);
  static final _contactPrefix = RegExp(r'^contacto\s*[:\-]?\s*', caseSensitive: false);
  static final _sender = RegExp(r'\b(?:remitente|sender|shipper|expedidor|return to|devoluci[oó]n|fulfilment|lidl)\b', caseSensitive: false);
  static final _noise = RegExp(r'^(?:nota|contacto|observaciones|c[oó]digo postal|codigs poatird|ref\.?\s*cliente|ref\.?\s*parte|n[uú]m\.?|n[uú]mero|seguimiento|gls|es|s50|remitente|destinatario|referencia|bulto|peso|ruta|lidl|la informaci[oó]n|glsgroup|gls-group)\b', caseSensitive: false);
  static final _logistics = RegExp(r'(?:\bgls\b|tracking|seguimiento|ref\.?|cliente|bulto|\bkg\b|protecci[oó]n de datos|https?://|www\.|\.eu/|fulfilment|devoluci[oó]n|\bdev\.)', caseSensitive: false);

  static String _clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

  // El OCR puede confundir el ordinal º con 9 o 0.
  // Aplicar únicamente a complementos de vivienda, nunca a números de calle.
  static String corregirPisoOcr(String texto) {
    var valor = _clean(texto);

    // "39 D" / "30 D" -> "3º D" (piso y puerta aislados).
    valor = valor.replaceAllMapped(
      RegExp(r'^([1-9])[90]\s+([A-Za-z])$', caseSensitive: false),
      (m) => '${m.group(1)}º ${m.group(2)!.toUpperCase()}',
    );

    // Normaliza variantes del ordinal ya reconocidas.
    valor = valor.replaceAllMapped(
      RegExp(r'(?<!\d)([1-9])\s*[°º]\s+([A-Za-z])$'),
      (m) => '${m.group(1)}º ${m.group(2)!.toUpperCase()}',
    );
    return valor;
  }


  static bool _isStreet(String s) {
    if (_sender.hasMatch(s) || _logistics.hasMatch(s)) return false;
    if (RegExp(r'c\s*/\s*dev', caseSensitive: false).hasMatch(s)) return false;
    if (!_street.hasMatch(s) && !AddressCorrector.hasStreetPrefix(s) && !AddressCorrector.knownStreet(s)) return false;
    // Requiere algo después del tipo de vía, no solamente «C/».
    return s.length >= 7;
  }

  static bool _isPerson(String s) {
    if (!_person.hasMatch(s) || (_street.hasMatch(s) || AddressCorrector.hasStreetPrefix(s)) || _noise.hasMatch(s)) return false;
    if (_sender.hasMatch(s) || _logistics.hasMatch(s) || _cp.hasMatch(s)) return false;
    return !RegExp(r'\d').hasMatch(s);
  }

  static bool _isUnit(String s) {
    final value = _clean(s).replaceAll(RegExp(r'^[,;:]+|[,;:]+$'), '');
    return value.isNotEmpty && value.length <= 30 && (_unit.hasMatch(value) || _compoundUnit.hasMatch(value));
  }

  static bool _isCity(String s) {
    if (s.length < 3 || s.length > 50 || _noise.hasMatch(s) || _isUnit(s)) return false;
    if (_sender.hasMatch(s) || _logistics.hasMatch(s) || _street.hasMatch(s)) return false;
    if (RegExp(r'\d').hasMatch(s)) return false;
    return RegExp(r"^[A-Za-zÁÉÍÓÚÜÑáéíóúüñÀ-ÿ .()'-]+$").hasMatch(s);
  }

  /// Formato GLS A, separado por barras verticales Unicode.
  static GlsRecipient? extractFromBarcode(String raw) {
    final fixed = raw.replaceAll('â”‚', '│').replaceAll('â', '│');
    final fields = fixed.split(RegExp(r'[│|]'));
    if (fields.length < 4 || fields[0].trim() != 'A') return null;
    String cleanField(String value) {
      const replacements = {'Ã¡':'á','Ã©':'é','Ã­':'í','Ã³':'ó','Ãº':'ú','Ã±':'ñ','Ã¼':'ü','Ã':'Á','Ã':'É','Ã':'Í','Ã':'Ó','Ã':'Ú','Ã':'Ñ','Ã':'Ü'};
      replacements.forEach((bad, good) => value = value.replaceAll(bad, good));
      return _clean(value);
    }
    final name = cleanField(fields[1]);
    final street = cleanField(fields[2]);
    final city = cleanField(fields[3]);
    if (name.isEmpty || street.isEmpty || city.isEmpty) return null;
    return GlsRecipient(nombreCompleto: name, direccion: street,
      codigoPostal: '', ciudad: city, telefono: '', necesitaRevision: true);
  }

  /// Prefiere la disposición espacial del OCR cuando está disponible.
  static GlsRecipient? extractFromRecognizedText(RecognizedText recognized) {
    final lines = <_OcrLine>[];
    var i = 0;
    for (final block in recognized.blocks) {
      for (final line in block.lines) {
        final value = _clean(line.text);
        if (value.isNotEmpty) {
          lines.add(_OcrLine(value, line.boundingBox.left.toDouble(), line.boundingBox.top.toDouble(), i++));
        }
      }
    }
    if (lines.isEmpty) return extractFromText(recognized.text);
    return _extract(lines);
  }

  /// Alternativa compatible con las llamadas anteriores.
  static GlsRecipient? extractFromText(String rawText) {
    final parts = rawText.split(RegExp(r'\r?\n')).map(_clean).where((s) => s.isNotEmpty).toList();
    return _extract([for (var i = 0; i < parts.length; i++) _OcrLine(parts[i], 0, i.toDouble(), i)]);
  }

  // Pantalla de servicio GLS: campos identificados por sus títulos.
  static GlsRecipient? _extractGlsScreen(List<_OcrLine> lines) {
    final ordered = [...lines]..sort((a, b) {
      final y = a.y.compareTo(b.y);
      return y != 0 ? y : a.x.compareTo(b.x);
    });
    final recipient = RegExp(r'^destinatario\b\s*[:\-]?\s*', caseSensitive: false);
    final addressLabel = RegExp(r'^direcci[oó]n\b\s*[:\-]?\s*', caseSensitive: false);
    final boundary = RegExp(r'^(?:estado|fecha de entrega|cliente|n[uú]mero de env[ií]o|direcci[oó]n|destinatario|cerrar servicio|tel[eé]fono|\d+\s+bultos?)\b', caseSensitive: false);
    final phonePattern = RegExp(r'^(?:(?:[+＋]\s*34|0034|34)[\s.\-]*)?([6789](?:[\s.\-]*\d){8})$');
    final ni = ordered.indexWhere((l) => recipient.hasMatch(l.text));
    final ai = ordered.indexWhere((l) => addressLabel.hasMatch(l.text));
    if (ni < 0 || ai < 0) return null;
    String field(int i, RegExp label) {
      final inline = _clean(ordered[i].text.replaceFirst(label, ''));
      if (inline.isNotEmpty) return inline;
      if (i + 1 < ordered.length && !boundary.hasMatch(ordered[i + 1].text)) {
        return ordered[i + 1].text;
      }
      return '';
    }
    final name = field(ni, recipient);
    var address = field(ai, addressLabel);
    final inlineAddress = ordered[ai].text.replaceFirst(addressLabel, '').trim().isNotEmpty;
    var next = ai + (inlineAddress ? 1 : 2);
    while ((!_cp.hasMatch(address) || !_street.hasMatch(address)) && next < ordered.length && next <= ai + 4) {
      final value = ordered[next].text;
      if (boundary.hasMatch(value) || phonePattern.hasMatch(value)) break;
      address = '$address, $value';
      next++;
    }
    final cp = _cp.firstMatch(address);
    final postal = cp?.group(1) ?? '';
    // GLS puede mostrar ciudad y CP antes o después de la calle.
    final street = address
        .replaceAll(_cp, '')
        .split(RegExp(r'[,;]'))
        .map(_clean)
        .where((part) => part.isNotEmpty &&
            !RegExp(r'^(?:sevilla|españa|espana|spain|es)$',
                caseSensitive: false).hasMatch(part))
        .join(', ')
        .replaceAll(RegExp(r'^sevilla\s+|\s+sevilla$',
            caseSensitive: false), '')
        .trim();
    String phone = '';
    // El icono no es necesario. Buscar números completos debajo de Dirección.
    final phoneSearch = RegExp(
      r'(?<![0-9])(?:(?:[+＋]\s*34|0034|34)[\s.\-]*)?([6789](?:[\s.\-]*[0-9]){8})(?![0-9])',
    );
    final stop = RegExp(r'^(?:estado|fecha de entrega|cliente|n[uú]mero de env[ií]o|destinatario|nombre original|direcci[oó]n original|cerrar servicio|\d+\s+bultos?)\b', caseSensitive: false);
    String normalizePhone(String raw) {
      return raw.replaceAll(RegExp(r'[\u200B-\u200F\u202A-\u202E\u2060\uFEFF]'), '')
          .replaceAll('＋', '+').replaceAll('−', '-');
    }
    for (var i = ai + 1; i < ordered.length; i++) {
      final raw = normalizePhone(ordered[i].text);
      if (stop.hasMatch(raw)) break;
      // Excluir la propia dirección y cualquier número de envío etiquetado.
      if (_cp.hasMatch(raw) && !phoneSearch.hasMatch(raw)) continue;
      final match = phoneSearch.firstMatch(raw);
      if (match != null) {
        phone = match.group(1)!.replaceAll(RegExp(r'\D'), '');
        break;
      }
      // ML Kit puede separar el prefijo o el número en dos líneas.
      if (i + 1 < ordered.length &&
          RegExp(r'^[+＋0-9\s.\-]+$').hasMatch(raw) &&
          RegExp(r'^[0-9\s.\-]+$').hasMatch(ordered[i + 1].text)) {
        final joined = '$raw ${normalizePhone(ordered[i + 1].text)}';
        final combined = phoneSearch.firstMatch(joined);
        if (combined != null) {
          phone = combined.group(1)!.replaceAll(RegExp(r'\D'), '');
          break;
        }
      }
    }
    return GlsRecipient(nombreCompleto: name, direccion: street,
      codigoPostal: postal, ciudad: 'Sevilla', telefono: phone,
      necesitaRevision: true);
  }

  static GlsRecipient? _extract(List<_OcrLine> lines) {
    if (lines.isEmpty) return null;
    final screen = _extractGlsScreen(lines);
    if (screen != null) return screen;
    // En muchas etiquetas el remitente está al final, pero no se presupone.
    final senderIndices = <int>[];
    for (var i = 0; i < lines.length; i++) {
      if (_sender.hasMatch(lines[i].text)) senderIndices.add(i);
    }

    bool senderArea(int i) {
      final text = lines[i].text;
      if (_sender.hasMatch(text) || _logistics.hasMatch(text)) return true;
      // Un remitente explícito a pocos renglones del candidato penaliza ese candidato.
      for (final j in senderIndices) {
        if ((i - j).abs() <= 2 && !_recipientPrefix.hasMatch(text)) return true;
      }
      return false;
    }

    int streetIndex = -1;
    var best = -999999;
    for (var i = 0; i < lines.length; i++) {
      final text = lines[i].text;
      if (!_isStreet(text)) continue;
      var score = 20;
      if (RegExp(r'\d').hasMatch(text)) score += 12;
      if (senderArea(i)) score -= 90;
      for (var j = 0; j < lines.length; j++) {
        final gap = (i - j).abs();
        if (gap > 7) continue;
        if (_cp.hasMatch(lines[j].text) && !senderArea(j)) score += 15 - gap;
        final name = _clean(lines[j].text.replaceFirst(_recipientPrefix, '').replaceFirst(_contactPrefix, ''));
        if (_isPerson(name) && !senderArea(j)) score += 7 - (gap ~/ 2);
      }
      if (score > best) { best = score; streetIndex = i; }
    }
    if (streetIndex < 0 || best < 0) {
      print('⚠️ GLS: no se pudo identificar una dirección del destinatario');
      return null;
    }

    final street = lines[streetIndex];
    // Busca complementos tanto antes como después de la calle. El OCR puede
    // entregar los bloques en orden diferente al que se ve en la fotografía.
    final inlinePostal = _cp.firstMatch(street.text);
    final streetText = inlinePostal == null ? street.text : street.text.substring(0, inlinePostal.start);
    final addressParts = <String>[AddressCorrector.cleanOcrStreet(streetText).replaceFirst(RegExp(r'[,;\s]+$'), '')];
    final usedUnits = <String>{};
    final nearbyUnits = <int>[];
    final start = streetIndex - 5 < 0 ? 0 : streetIndex - 5;
    final end = streetIndex + 6 > lines.length ? lines.length : streetIndex + 6;
    for (var i = start; i < end; i++) {
      if (i == streetIndex) continue;
      final candidate = corregirPisoOcr(_clean(lines[i].text));
      if (!_isUnit(candidate) || senderArea(i) ||
          _cp.hasMatch(candidate) || _phone.hasMatch(candidate) ||
          _isStreet(candidate)) continue;
      // Cuando ML Kit ofrece posiciones reales, exigimos cercanía horizontal
      // al bloque del destinatario para evitar la columna del remitente.
      final hasGeometry = street.x != 0 || lines[i].x != 0;
      if (hasGeometry && (lines[i].x - street.x).abs() > 170) continue;
      nearbyUnits.add(i);
    }
    // Mantener el orden visual de los complementos.
    nearbyUnits.sort((a, b) {
      if (street.x != 0 || lines[a].x != 0 || lines[b].x != 0) {
        final byY = lines[a].y.compareTo(lines[b].y);
        if (byY != 0) return byY;
      }
      return a.compareTo(b);
    });
    for (final i in nearbyUnits) {
      final unit = corregirPisoOcr(_clean(lines[i].text));
      final key = unit.toLowerCase().replaceAll(RegExp(r'\s+'), '');
      if (usedUnits.add(key)) addressParts.add(unit);
    }
    var fullStreet = addressParts.join(', ');
    String postal = '';
    int postalIndex = -1;
    var postalScore = -99999;
    for (var i = 0; i < lines.length; i++) {
      final match = _cp.firstMatch(lines[i].text);
      if (match == null || senderArea(i)) continue;
      final gap = (i - streetIndex).abs();
      var score = 30 - gap * 4;
      if (i > streetIndex && gap <= 3) score += 9;
      if (gap <= 2) score += 12;
      if (score > postalScore) {
        postalScore = score;
        postal = match.group(1)!;
        postalIndex = i;
      }
    }

    // Si el único CP procede de la cabecera de clasificación, no lo
    // consideramos suficientemente fiable para confirmar automáticamente.
    final postalNearRecipient = postalIndex >= 0 &&
        (postalIndex - streetIndex).abs() <= 4;

    final originalStreet = fullStreet;
    fullStreet = AddressCorrector.correct(fullStreet, postal);
    final postalWarning = AddressCorrector.postalWarning(fullStreet, postal);
    if (postalWarning != null) print('⚠️ GLS: $postalWarning');
    String name = '';
    var nameScore = -99999;
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].text;
      final hasPrefix = _recipientPrefix.hasMatch(raw);
      final contact = _contactPrefix.hasMatch(raw);
      final candidate = _clean(raw.replaceFirst(_recipientPrefix, '').replaceFirst(_contactPrefix, ''));
      if (!_isPerson(candidate) || senderArea(i)) continue;
      final gap = (i - streetIndex).abs();
      var score = 25 - gap * 3;
      if (hasPrefix) score += 35;
      if (contact) score += 10;
      if (gap <= 2) score += 15;
      if (i == streetIndex - 1) score += 9;
      if (score > nameScore) { nameScore = score; name = candidate; }
    }

    String city = '';
    var cityScore = -99999;
    for (var i = 0; i < lines.length; i++) {
      if (i == streetIndex || senderArea(i)) continue;
      var candidate = lines[i].text;
      if (RegExp(r"^(cerrado|abierto|llegada estimada)\b", caseSensitive: false).hasMatch(candidate)) continue;
      var samePostalLine = false;
      if (postal.isNotEmpty && _cp.hasMatch(candidate)) {
        candidate = _clean(candidate.replaceAll(_cp, '').replaceAll(RegExp(r'^(?:ES)\s+', caseSensitive: false), '').replaceAll(RegExp(r'^[,\s-]+|[,\s-]+$'), ''));
        samePostalLine = true;
      }
      if (!_isCity(candidate) || candidate.toLowerCase() == name.toLowerCase()) continue;
      if (_contactPrefix.hasMatch(candidate)) continue;
      if (name.isNotEmpty && candidate.toLowerCase().contains(name.toLowerCase())) continue;
      final gapStreet = (i - streetIndex).abs();
      final gapPostal = postalIndex < 0 ? 99 : (i - postalIndex).abs();
      var score = 20 - gapStreet;
      if (samePostalLine) score += 45;
      if (gapPostal <= 2) score += 12;
      // Los nombres de personas cercanos son más ambiguos que una localidad aislada.
      if (_isPerson(candidate)) score -= 6;
      if (score > cityScore) { cityScore = score; city = candidate; }
    }

    // Esta aplicación trabaja con direcciones de Sevilla capital.
    city = 'Sevilla';

    String phone = '';
    for (var i = 0; i < lines.length; i++) {
      if (senderArea(i) || (i - streetIndex).abs() > 10) continue;
      final match = _phone.firstMatch(lines[i].text);
      if (match != null) { phone = match.group(1)!.replaceAll(RegExp(r'\D'), ''); break; }
    }

    print('👤 GLS candidato: $name');
    print('📍 GLS candidato: $fullStreet, $postal, $city');
    return GlsRecipient(
      nombreCompleto: name,
      direccion: fullStreet,
      codigoPostal: postal,
      ciudad: city,
      telefono: phone,
      necesitaRevision: postalWarning != null || fullStreet != originalStreet || name.isEmpty || postal.isEmpty || !postalNearRecipient || best < 35,
    );
  }

  /// Solo geocodifica y guarda después de que la persona confirme los datos.
  static Future<ScanRecord?> createRecord(GlsRecipient data) async {
    final name = _clean(data.nombreCompleto);
    final street = AddressCorrector.correct(_clean(data.direccion), data.codigoPostal.trim());
    final postal = _clean(data.codigoPostal);
    const city = 'Sevilla';
    final phone = data.telefono.replaceAll(RegExp(r'\D'), '');
    if (name.isEmpty || street.isEmpty || !_cp.hasMatch(postal)) return null;
    final fullAddress = '$street, $postal, $city, España';
    // Para obtener coordenadas, eliminamos solo los complementos que
    // añadimos tras una coma. El registro conserva la dirección íntegra.
    final streetForGeocoding = AddressCorrector.forGeocoding(street);
    final geocodingAddress = '$streetForGeocoding, $postal, $city, España';
    print('🌍 GLS: geocodificando $geocodingAddress');
    final coords = await DirectionsService.geocodeAddress(geocodingAddress);
    print('🌍 GLS: coordenadas = $coords');
    if (coords == null || coords['lat'] == null || coords['lng'] == null) return null;
    final parts = name.split(RegExp(r'\s+'));
    return ScanRecord(
      nombre: parts.first,
      apellido: parts.skip(1).join(' '),
      telefono: phone,
      direccion: fullAddress,
      lat: coords['lat']!,
      lng: coords['lng']!,
      fecha: DateTime.now().toIso8601String().substring(0, 10),
    );
  }

  static Future<ScanRecord?> processOcrText(String rawText, [String barcode = '']) async {
    final candidate = extractFromText(rawText);
    if (candidate == null || candidate.necesitaRevision) return null;
    return createRecord(candidate);
  }
}
