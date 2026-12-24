import 'dart:typed_data';
import 'dart:ui' as ui;

Future<Uint8List> imageRgba(ui.Image image) async =>
    (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();

Future<({Uint8List png, Uint8List pixels})> imageFixture(int w, int h,
    {List<int>? xs, List<int>? ys}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final paint = ui.Paint()..isAntiAlias = false;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      paint.color = ui.Color.fromARGB(255, xs?[x] ?? x, ys?[y] ?? y, 123);
      canvas.drawRect(
          ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1), paint);
    }
  }
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(w, h);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return (png: png!.buffer.asUint8List(), pixels: await imageRgba(image));
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
