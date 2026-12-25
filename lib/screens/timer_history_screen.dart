import 'package:flutter/material.dart';
import '../db/database_helper.dart';
import '../models/route_timer.dart';
import '../services/daily_report_service.dart';

class TimerHistoryScreen extends StatefulWidget {
  const TimerHistoryScreen({super.key});
  @override State<TimerHistoryScreen> createState()=>_TimerHistoryScreenState();
}
class _TimerHistoryScreenState extends State<TimerHistoryScreen> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const months=['Enero','Febrero','Marzo','Abril','Mayo','Junio','Julio','Agosto','Septiembre','Octubre','Noviembre','Diciembre'];
  late int year; late TabController tabs;
  List<RouteTimer> routes=[]; List<Map<String,Object?>> packages=[];
  bool loading=true, exporting=false, deleting=false; String? error; int request=0;
  final db=DatabaseHelper.instance;
  @override void initState(){super.initState(); final now=DateTime.now();year=now.year;tabs=TabController(length:12,vsync:this,initialIndex:now.month-1);tabs.addListener(changed);WidgetsBinding.instance.addObserver(this);load();}
  void changed(){if(mounted)setState((){});}
  @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.resumed)load();}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);tabs.removeListener(changed);tabs.dispose();super.dispose();}
  Future<void> load() async {final n=++request;try{final r=await db.getAllReportRoutes();final p=await db.getAllPackageHistory();if(mounted&&n==request)setState((){routes=r;packages=p;loading=false;error=null;});}catch(e){if(mounted&&n==request)setState((){error='$e';loading=false;});}}
  String dur(Duration d)=>RouteTimer.formatDuration(d);
  DateTime dayOf(Map<String,Object?> p)=>DateUtils.dateOnly(DateTime.fromMillisecondsSinceEpoch(p['completed_at'] as int));
  Future<void> export(DateTime day,bool share) async {
    if(exporting || deleting)return;
    final personal=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Datos del informe'),content:const Text('¿Incluir nombre, dirección y teléfono? Comparte estos datos solo con personas autorizadas.'),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Cancelar')),TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Sin datos personales')),TextButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Incluir datos'))]));
    if(personal==null||!mounted)return;setState(()=>exporting=true);
    try{if(share){await DailyReportService.share(day,personal:personal);}else{final path=await DailyReportService.save(day,personal:personal);if(mounted&&path!=null)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Informe guardado')));}}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Error al generar PDF: $e')));}finally{if(mounted)setState(()=>exporting=false);}
  }
  Future<void> clearDay(DateTime day) async {
    if (deleting || exporting) return;
    setState(() => deleting = true);
    try {
      final confirmed = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
        title: const Text('¿Eliminar historial del día?'),
        content: Text('Se eliminarán las rutas finalizadas iniciadas el ${DailyReportService.date(day)}, todos sus paquetes y descansos, y los paquetes sin ruta finalizados ese día. No se borrarán rutas activas ni paquetes pendientes. Esta acción no se puede deshacer.'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Eliminar', style: TextStyle(color: Colors.red)))],
      ));
      if (confirmed != true || !mounted) return;
      await db.clearDayHistory(day);
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Historial del día eliminado')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error al eliminar: $e')));
    } finally {
      if (mounted) setState(() => deleting = false);
    }
  }
  Widget metric(IconData icon, String label, String value, Color color) => Expanded(
    child: Column(children: [Icon(icon, color: color), const SizedBox(height: 5),
      FittedBox(child: Text(value, style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.bold))),
      FittedBox(child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)))]));
  Widget summary(List<RouteTimer> r) => Container(
    width: double.infinity, padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: const Color(0xff142638), borderRadius: BorderRadius.circular(16)),
    child: Column(children: [
      const Text('TRABAJO ACUMULADO', style: TextStyle(color: Colors.white70, fontSize: 12)),
      FittedBox(child: Text(dur(r.fold(Duration.zero,(a,b)=>a+b.workDuration)), style: const TextStyle(color: Colors.greenAccent, fontSize: 32, fontWeight: FontWeight.bold))),
      const SizedBox(height: 14), Row(children: [
        metric(Icons.local_shipping, 'Entregas', '${r.fold<int>(0,(a,b)=>a+b.deliveredPackages)}', Colors.greenAccent),
        metric(Icons.inventory_2, 'Recogidas', '${r.fold<int>(0,(a,b)=>a+b.collectedPackages)}', Colors.lightBlueAccent),
        metric(Icons.coffee, 'Descanso', dur(r.fold(Duration.zero,(a,b)=>a+b.restDuration)), Colors.orangeAccent),
        metric(Icons.route, 'Rutas', '${r.length}', Colors.white),
      ])]));
  Widget detail(Map<String,Object?> p)=>ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8), isThreeLine: true, leading:Icon(p['tipo']=='R'?Icons.inventory_2:Icons.local_shipping),title:Text(DailyReportService.name(p)),subtitle:Text('${p['direccion']??''}\n${p['telefono']??''}\nInicio: ${DailyReportService.stamp(p['started_at'])}\nFin: ${DailyReportService.stamp(p['completed_at'])}\nTrabajo: ${DailyReportService.duration(p['work_ms'])}${(p['batch_size'] as int? ?? 1)>1?' · Lote':''}'));
  Widget session(RouteTimer t){final rows=packages.where((p)=>p['route_id']==t.id).toList();return Card(margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)), child:ExpansionTile(leading: Icon(t.tipo=='R'?Icons.inventory_2:Icons.local_shipping, color: t.tipo=='R'?Colors.blue:Colors.green), title:Text('Ruta ${t.id} · ${t.tipo=='R'?'Recogidas':'Entregas'}'),subtitle:Text('${t.isFinished?'Finalizada':t.isPaused?'En pausa':'En curso'} · ${dur(t.workDuration)}'),children:[Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Inicio: ${DailyReportService.time(t.startedAt)}'),Text('Fin: ${DailyReportService.time(t.endedAt)}'),Text('Iniciales: ${t.initialPackages} · Finalizados: ${t.deletedPackages}'),Text('Entregas: ${t.deliveredPackages} · Recogidas: ${t.collectedPackages}'),Text('Descanso: ${dur(t.restDuration)}'),Text('Motivo: ${t.finishReason??'—'}'),if(rows.length<t.deletedPackages)const Text('Algunos paquetes antiguos no tienen detalle.') ])),for(final p in rows)detail(p),FutureBuilder<List<Map<String,Object?>>>(future:db.getPauses(t.id!),builder:(c,s){if(s.hasError)return Text('Error al cargar descansos: ${s.error}');if(!s.hasData)return const LinearProgressIndicator();return Column(children:[for(final p in s.data!)ListTile(leading:const Icon(Icons.coffee),title:const Text('Descanso'),subtitle:Text('${DailyReportService.stamp(p['started_at'])} — ${DailyReportService.stamp(p['ended_at'])}'))]);})]));}
  @override Widget build(BuildContext context){final month=tabs.index+1;bool selected(DateTime d)=>d.year==year&&d.month==month;final r=routes.where((t)=>selected(t.startedAt)).toList();final days=<DateTime>{for(final t in r)DateUtils.dateOnly(t.startedAt),for(final p in packages)if(selected(dayOf(p)))dayOf(p)}.toList()..sort((a,b)=>b.compareTo(a));return Column(children:[Row(mainAxisAlignment:MainAxisAlignment.center,children:[IconButton(onPressed:year>1?()=>setState(()=>year--):null,icon:const Icon(Icons.chevron_left)),Text('$year',style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold)),IconButton(onPressed:year<DateTime.now().year?()=>setState(()=>year++):null,icon:const Icon(Icons.chevron_right)),IconButton(onPressed:load,icon:const Icon(Icons.refresh))]),TabBar(controller:tabs,isScrollable:true,tabs:[for(final m in months)Tab(text:m)]),if(exporting || deleting)const LinearProgressIndicator(),Expanded(child:loading?const Center(child:CircularProgressIndicator()):error!=null?Center(child:TextButton(onPressed:load,child:Text('Error: $error · Reintentar'))):RefreshIndicator(onRefresh:load,child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(12),children:[Card(child:Padding(padding:const EdgeInsets.all(16),child:summary(r))),if(days.isEmpty)const Center(child:Text('No hay historial en este mes.')),for(final day in days)Card(margin: const EdgeInsets.only(bottom: 12), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)), clipBehavior: Clip.antiAlias, child:ExpansionTile(key:PageStorageKey(day.toIso8601String()), leading: const Icon(Icons.calendar_today), title:Row(children:[Expanded(child:Text('${DailyReportService.date(day)}${DateUtils.isSameDay(day,DateTime.now())?' · HOY':''}')),IconButton(tooltip:'Eliminar historial del día',color:Colors.red,onPressed:deleting || exporting || !(r.any((t)=>t.isFinished && DateUtils.isSameDay(t.startedAt,day)) || packages.any((p)=>p['route_id']==null && dayOf(p)==day))?null:()=>clearDay(day),icon:const Icon(Icons.delete_outline))]),subtitle:summary(r.where((t)=>DateUtils.isSameDay(t.startedAt,day)).toList()),children:[Wrap(spacing:8,children:[FilledButton.icon(onPressed:exporting || deleting?null:()=>export(day,false),icon:const Icon(Icons.download),label:const Text('Guardar PDF')),OutlinedButton.icon(onPressed:exporting || deleting?null:()=>export(day,true),icon:const Icon(Icons.share),label:const Text('Compartir PDF'))]),for(final t in r.where((t)=>DateUtils.isSameDay(t.startedAt,day)))session(t),for(final p in packages.where((p)=>dayOf(p)==day&&!r.any((t)=>t.id==p['route_id']&&DateUtils.isSameDay(t.startedAt,day))))detail(p)]))])))]);}
}
