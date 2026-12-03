import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Has the browser decode [bytes] and encode them again as a JPEG, or null
/// when it cannot read them.
Future<Uint8List?> reencodeAsJpeg(Uint8List bytes) async {
  try {
    final bitmap = await web.window
        .createImageBitmap(web.Blob([bytes.toJS].toJS))
        .toDart;
    final canvas = web.OffscreenCanvas(bitmap.width, bitmap.height);
    final context =
        canvas.getContext('2d')! as web.OffscreenCanvasRenderingContext2D;
    // JPEG has no transparency: paper white is what shows through.
    context.fillStyle = 'white'.toJS;
    context.fillRect(0, 0, bitmap.width, bitmap.height);
    context.drawImage(bitmap, 0, 0);
    bitmap.close();
    final blob = await canvas
        .convertToBlob(
          web.ImageEncodeOptions(type: 'image/jpeg', quality: 0.92),
        )
        .toDart;
    return (await blob.arrayBuffer().toDart).toDart.asUint8List();
  } catch (_) {
    return null;
  }
}
