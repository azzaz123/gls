import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

class ImageCropScreen extends StatefulWidget {
  final File source;
  const ImageCropScreen({super.key, required this.source});
  @override
  State<ImageCropScreen> createState() => _ImageCropScreenState();
}

class _ImageCropScreenState extends State<ImageCropScreen> {
  ui.Image? _image;
  String? _error;
  bool _saving = false;
  double _zoom = 1;
  Offset _pan = Offset.zero;
  Rect? _selection;
  Size _viewport = Size.zero;
  Rect _base = Rect.zero;
  Rect get _photo => Rect.fromCenter(center: _base.center + _pan,
      width: _base.width * _zoom, height: _base.height * _zoom);
  Rect get _bounds => _photo.intersect(Offset.zero & _viewport);
  static const double _minimum = 20;

  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final codec = await ui.instantiateImageCodec(await widget.source.readAsBytes());
      try {
        final frame = await codec.getNextFrame();
        if (!mounted) { frame.image.dispose(); return; }
        setState(() => _image = frame.image);
      } finally { codec.dispose(); }
    } catch (e) { if (mounted) setState(() => _error = '$e'); }
  }
  @override
  void dispose() { _image?.dispose(); super.dispose(); }

  Rect _fit(Rect r, Rect b) {
    final w = math.min(r.width, b.width);
    final h = math.min(r.height, b.height);
    final x = r.left.clamp(b.left, b.right - w).toDouble();
    final y = r.top.clamp(b.top, b.bottom - h).toDouble();
    return Rect.fromLTWH(x, y, w, h);
  }
  void _reset() {
    setState(() { _zoom = 1; _pan = Offset.zero; _selection = _base.deflate(math.min(_base.width, _base.height) * .08); });
  }
  void _resize(int x, int y, Offset delta) {
    final r = _selection!; final b = _bounds;
    final mw = math.min(_minimum, r.width); final mh = math.min(_minimum, r.height);
    setState(() => _selection = Rect.fromLTRB(
      x == -1 ? (r.left + delta.dx).clamp(b.left, r.right - mw).toDouble() : r.left,
      y == -1 ? (r.top + delta.dy).clamp(b.top, r.bottom - mh).toDouble() : r.top,
      x == 1 ? (r.right + delta.dx).clamp(r.left + mw, b.right).toDouble() : r.right,
      y == 1 ? (r.bottom + delta.dy).clamp(r.top + mh, b.bottom).toDouble() : r.bottom));
  }
  void _changeZoom(double value) {
    setState(() { _zoom = value; _pan = Offset.zero; _selection = _fit(_selection!, _bounds); });
  }
  Future<void> _save() async {
    if (_saving || _image == null || _selection == null) return;
    setState(() => _saving = true);
    final image = _image!; final p = _photo; final r = _selection!;
    ui.Image? output; ui.Picture? picture;
    try {
      final left = ((r.left-p.left)*image.width/p.width).floor().clamp(0,image.width-1).toInt();
      final top = ((r.top-p.top)*image.height/p.height).floor().clamp(0,image.height-1).toInt();
      final right = ((r.right-p.left)*image.width/p.width).ceil().clamp(left+1,image.width).toInt();
      final bottom = ((r.bottom-p.top)*image.height/p.height).ceil().clamp(top+1,image.height).toInt();
      final w = right-left; final h = bottom-top;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(image, Rect.fromLTRB(left.toDouble(),top.toDouble(),right.toDouble(),bottom.toDouble()), Rect.fromLTWH(0,0,w.toDouble(),h.toDouble()), Paint());
      picture = recorder.endRecording();
      output = await picture.toImage(w,h);
      final bytes = await output.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('No se pudo generar la imagen');
      final file = File('${Directory.systemTemp.path}/gls_crop_${DateTime.now().microsecondsSinceEpoch}.png');
      await file.writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes,bytes.lengthInBytes));
      if (mounted) Navigator.pop(context,file);
    } catch(e) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error de recorte: $e'))); }
    finally { output?.dispose(); picture?.dispose(); if(mounted) setState(()=>_saving=false); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(title: const Text('Recorte preciso OCR'), actions: [IconButton(onPressed: _image == null || _saving ? null : _reset, icon: const Icon(Icons.refresh), tooltip: 'Restablecer'), IconButton(onPressed: _image == null || _saving ? null : _save, icon: const Icon(Icons.check), tooltip: 'Confirmar')]),
    body: _error != null ? Center(child: Text(_error!,style: const TextStyle(color: Colors.white))) : _image == null ? const Center(child: CircularProgressIndicator()) : Column(children: [
      const Padding(padding: EdgeInsets.all(8),child: Text('Arrastra los bordes o esquinas. Mueve la foto fuera del recuadro.',textAlign: TextAlign.center,style: TextStyle(color: Colors.white))),
      Expanded(child: LayoutBuilder(builder: (context,c) {
        final size = Size(c.maxWidth,c.maxHeight);
        if (_viewport != size) {
          _viewport = size;
          final scale = math.min(size.width/_image!.width,size.height/_image!.height);
          _base = Rect.fromCenter(center: size.center(Offset.zero),width: _image!.width*scale,height: _image!.height*scale);
          _zoom=1; _pan=Offset.zero; _selection=_base.deflate(math.min(_base.width,_base.height)*.08);
        }
        final r = _selection!;
        return ClipRect(child: Stack(fit: StackFit.expand,children: [
          GestureDetector(behavior: HitTestBehavior.opaque,onPanUpdate: _saving ? null : (d) {setState(() {
            final p = _photo; final dx = d.delta.dx.clamp(r.right-p.right,r.left-p.left).toDouble(); final dy = d.delta.dy.clamp(r.bottom-p.bottom,r.top-p.top).toDouble(); _pan += Offset(dx,dy);
          });},child: CustomPaint(painter: _CropPainter(_image!,_photo,r))),
          Positioned.fromRect(rect: r,child: GestureDetector(behavior: HitTestBehavior.opaque,onPanUpdate: _saving ? null : (d)=>setState(()=>_selection=_fit(r.shift(d.delta),_bounds)))),
          for(final y in [-1,0,1]) for(final x in [-1,0,1]) if(x!=0||y!=0)
            Positioned(left: (x==-1?r.left:x==1?r.right:r.center.dx)-10,top: (y==-1?r.top:y==1?r.bottom:r.center.dy)-10,width:20,height:20,child: GestureDetector(behavior: HitTestBehavior.opaque,onPanUpdate: _saving ? null : (d)=>_resize(x,y,d.delta),child: Center(child: Container(width:8,height:8,decoration: const BoxDecoration(color: Colors.white,shape: BoxShape.circle))))),
        ]));
      })),
      SafeArea(top:false,child: Column(children: [Row(children: [const Padding(padding: EdgeInsets.all(8),child: Icon(Icons.zoom_out,color: Colors.white)),Expanded(child: Slider(value:_zoom,min:1,max:10,onChanged:_saving?null:_changeZoom)),Text('${_zoom.toStringAsFixed(1)}×',style:const TextStyle(color:Colors.white)),const SizedBox(width:12)]),Padding(padding:const EdgeInsets.all(12),child: SizedBox(width:double.infinity,child: FilledButton.icon(onPressed:_saving?null:_save,icon:const Icon(Icons.crop),label:Text(_saving?'Recortando...':'Confirmar recorte'))))]))
    ]));
}
class _CropPainter extends CustomPainter {
  final ui.Image image; final Rect photo; final Rect selection;
  _CropPainter(this.image,this.photo,this.selection);
  @override
  void paint(Canvas canvas,Size size) {
    canvas.drawImageRect(image,Rect.fromLTWH(0,0,image.width.toDouble(),image.height.toDouble()),photo,Paint()..filterQuality=FilterQuality.medium);
    final shade=Path()..fillType=PathFillType.evenOdd..addRect(Offset.zero & size)..addRect(selection);
    canvas.drawPath(shade,Paint()..color=Colors.black54);
    canvas.drawRect(selection,Paint()..color=Colors.greenAccent..style=PaintingStyle.stroke..strokeWidth=2);
  }
  @override
  bool shouldRepaint(covariant _CropPainter oldDelegate)=>true;
}
