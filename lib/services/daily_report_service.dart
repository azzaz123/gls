import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:file_picker/file_picker.dart';
import '../db/database_helper.dart';
import '../models/route_timer.dart';

class DailyReportService {
  static String two(int n) => n.toString().padLeft(2, '0');
  static String date(DateTime d) => '${two(d.day)}/${two(d.month)}/${d.year}';
  static String time(DateTime? d) => d == null ? '-' : '${date(d)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  static String stamp(Object? v) => time(v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null);
  static String duration(Object? ms) => ms is int ? RouteTimer.formatDuration(Duration(milliseconds: ms)) : '-';
  static String name(Map<String,Object?> p) => '${p['nombre'] ?? ''} ${p['apellido'] ?? ''}'.trim();
  static String filename(DateTime d) => 'AZIZ_GLS_${d.year}-${two(d.month)}-${two(d.day)}.pdf';
  static Future<Uint8List> generate(DateTime day, {bool personal = true}) async {
    final db = DatabaseHelper.instance;
    final routes = (await db.getAllReportRoutes()).where((t) => date(t.startedAt) == date(day)).toList();
    final daily = await db.getPackageHistory(day);
    final other = daily.where((p) => !routes.any((t) => t.id == p['route_id'])).toList();
    final doc = pw.Document();
    final font = pw.Font.helvetica();
    final bold = pw.Font.helveticaBold();
    final content = <pw.Widget>[];
    pw.Widget heading(String s) => pw.Padding(padding: const pw.EdgeInsets.only(top: 12,bottom: 5), child: pw.Text(s, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 13,color: PdfColors.blue900)));
    pw.Widget table(List<Map<String,Object?>> rows) => pw.TableHelper.fromTextArray(headers: ['Nº','Tipo',if(personal) 'Destinatario / teléfono','Dirección','Inicio','Finalización','Trabajo'], data: [for(var i=0;i<rows.length;i++) [ '${i+1}',rows[i]['tipo']=='R'?'R':'E',if(personal) '${name(rows[i])}\n${rows[i]['telefono'] ?? ''}',personal?'${rows[i]['direccion'] ?? ''}':'Oculta',stamp(rows[i]['started_at']),stamp(rows[i]['completed_at']),duration(rows[i]['work_ms'])]], headerDecoration: const pw.BoxDecoration(color: PdfColors.blue900),headerStyle: pw.TextStyle(color: PdfColors.white,fontWeight: pw.FontWeight.bold,fontSize: 8),cellStyle: const pw.TextStyle(fontSize: 8),cellPadding: const pw.EdgeInsets.all(4));
    final work = routes.fold(Duration.zero,(a,b)=>a+b.workDuration);
    final rest = routes.fold(Duration.zero,(a,b)=>a+b.restDuration);
    content.addAll([heading('INFORME DIARIO · ${date(day)}'),pw.Text('Rutas iniciadas: ${routes.length} | Entregas: ${routes.fold<int>(0,(a,b)=>a+b.deliveredPackages)} | Recogidas: ${routes.fold<int>(0,(a,b)=>a+b.collectedPackages)}'),pw.Text('Trabajo acumulado: ${RouteTimer.formatDuration(work)} | Descanso acumulado: ${RouteTimer.formatDuration(rest)}'),pw.Text('Los tiempos de rutas simultáneas se suman. Las rutas se agrupan por fecha de inicio.',style: const pw.TextStyle(fontSize: 9))]);
    for(final t in routes){
      final rows = await db.getRoutePackages(t.id!);
      final pauses = await db.getPauses(t.id!);
      final measured = rows.where((p)=>p['work_ms'] is int).toList();
      final sum = measured.fold<int>(0,(a,p)=>a+(p['work_ms'] as int));
      content.addAll([heading('RUTA ${t.id} · ${t.tipo=='R'?'RECOGIDAS':'ENTREGAS'}'),pw.Text('Inicio: ${time(t.startedAt)} | Fin: ${time(t.endedAt)}'),pw.Text('Estado: ${t.isFinished?'Finalizada':t.isPaused?'En pausa':'En curso'} | Motivo: ${t.finishReason ?? '-'}'),pw.Text('Iniciales: ${t.initialPackages} | Finalizados: ${t.deletedPackages} | Entregas: ${t.deliveredPackages} | Recogidas: ${t.collectedPackages}'),pw.Text('Trabajo: ${RouteTimer.formatDuration(t.workDuration)} | Descanso: ${RouteTimer.formatDuration(t.restDuration)}'),pw.Text('Media de intervalos medidos: ${measured.isEmpty?'-':duration(sum ~/ measured.length)} (${measured.length} registros)'),if(rows.isNotEmpty) table(rows),if(rows.length<t.deletedPackages) pw.Text('Hay paquetes anteriores a la actualización sin detalle disponible.'),if(pauses.isNotEmpty) heading('Descansos registrados'),for(final p in pauses) pw.Text('${stamp(p['started_at'])} - ${stamp(p['ended_at'])} | ${duration(p['ended_at'] is int ? (p['ended_at'] as int)-(p['started_at'] as int):null)}'),if(t.restDuration>Duration.zero && pauses.isEmpty) pw.Text('No se conservaron las horas individuales de estos descansos.')]);
    }
    if(other.isNotEmpty) content.addAll([heading('Paquetes finalizados hoy fuera de las rutas iniciadas hoy'),table(other)]);
    content.add(pw.Padding(padding: const pw.EdgeInsets.only(top: 10),child: pw.Text('- = dato no disponible. La hora de finalización corresponde a la retirada del paquete de la lista; no acredita por sí sola la entrega. Los lotes no tienen tiempos individuales fiables.',style: const pw.TextStyle(fontSize: 9))));
    doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4.landscape, maxPages: 1000,theme: pw.ThemeData.withFont(base:font,bold:bold),header: (c)=>pw.Text('AZIZ GLS',style: pw.TextStyle(fontSize: 19,fontWeight: pw.FontWeight.bold,color: PdfColors.blue900)),footer:(c)=>pw.Align(alignment:pw.Alignment.centerRight,child:pw.Text('${c.pageNumber} / ${c.pagesCount}')),build:(c)=>content));
    return doc.save();
  }
  static Future<void> share(DateTime day,{bool personal=true}) async { await Printing.sharePdf(bytes:await generate(day,personal:personal),filename:filename(day)); }
  static Future<Future<Uri?>> save(DateTime day,{bool personal=true}) async => FilePicker.saveFile(dialogTitle:'Guardar informe diario',fileName:filename(day),type:FileType.custom,allowedExtensions:['pdf'],bytes:await generate(day,personal:personal));
}
