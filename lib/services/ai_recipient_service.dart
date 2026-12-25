import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'barcode_parser.dart';

/// La clave de OpenAI NUNCA se guarda en Flutter.
/// Configura la URL de tu servidor con --dart-define=GLS_AI_URL=...
class AiRecipientService {
  static const String _url = String.fromEnvironment('GLS_AI_URL');
  static bool get isConfigured => _url.trim().isNotEmpty;

  /// Reglas conservadoras: solo consulta IA cuando faltan datos o hay dudas.
  static bool needsAi(GlsRecipient? r, String ocrText) {
    if (r == null || r.necesitaRevision) return true;
    if (r.nombreCompleto.trim().isEmpty || r.direccion.trim().isEmpty) return true;
    if (!RegExp(r'^\d{5}$').hasMatch(r.codigoPostal.trim())) return true;
    if (!RegExp(r'\d').hasMatch(r.direccion)) return true;

    // Posibles confusiones de planta al final de la dirección.
    // No se modifica ningún número automáticamente.
    if (RegExp(r'[,;]\s*[1-9][09](?:\s*[A-Za-z])?\s*$')
        .hasMatch(r.direccion)) return true;
    if (RegExp(r'[,;]\s*[1-9][09](?:\s*[A-Za-z])?\s*(?:\n|$)').hasMatch(ocrText)) return true;
    if (RegExp(r'\b(?:piso|planta|pta\.?|puerta)\s*[1-9][09]\b',
        caseSensitive: false).hasMatch(ocrText)) return true;
    return false;
  }

  static Future<GlsRecipient?> analyze({
    required File imageFile,
    required String ocrText,
  }) async {
    if (!isConfigured) return null;
    final bytes = await imageFile.readAsBytes();
    final response = await http.post(
      Uri.parse(_url),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'image_base64': base64Encode(bytes),
        'ocr_text': ocrText,
      }),
    ).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('Error del servidor IA: ${response.statusCode}');
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map<String, dynamic>) return null;
    String field(String key) => (data[key] ?? '').toString().trim();
    final address = field('direccion');
    final name = field('nombreCompleto');
    final postal = field('codigoPostal');
    if (address.isEmpty && name.isEmpty) return null;
    return GlsRecipient(
      nombreCompleto: name,
      direccion: address,
      codigoPostal: postal,
      ciudad: 'Sevilla',
      telefono: field('telefono'),
      // Se revisa SIEMPRE antes de guardar.
      necesitaRevision: true,
    );
  }
}
