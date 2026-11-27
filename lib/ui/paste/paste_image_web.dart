import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'paste_image.dart';

/// Whether this browser lets a page read pictures off the clipboard. Safari
/// has since 13.1, Chrome since 76, Firefox since 127.
bool get canPasteImage {
  final clipboard = (web.window.navigator as JSObject)['clipboard'];
  return clipboard != null && (clipboard as JSObject).has('read');
}

/// Reads the first picture on the clipboard, such as a canvas copied in
/// Procreate. Safari hands over a copied picture as PNG.
///
/// Call it straight from a tap, before any other await: Safari only allows
/// the read inside a user gesture, and shows its own "Paste" button to
/// confirm. Dart runs an async function synchronously up to its first await,
/// so the read below starts inside the tap.
Future<PastedImage> readClipboardImage() async {
  final List<web.ClipboardItem> items;
  try {
    items = (await web.window.navigator.clipboard.read().toDart).toDart;
  } catch (_) {
    // Safari rejects when the "Paste" button is dismissed; Chrome when the
    // permission is denied.
    return (
      bytes: null,
      extension: '',
      message: 'The browser didn\'t allow the paste',
    );
  }
  for (final item in items) {
    final types = [for (final t in item.types.toDart) t.toDart];
    final type = types.contains('image/png')
        ? 'image/png'
        : types.where((t) => t.startsWith('image/')).firstOrNull;
    if (type == null) continue;
    try {
      final blob = await item.getType(type).toDart;
      final buffer = await blob.arrayBuffer().toDart;
      return (
        bytes: buffer.toDart.asUint8List(),
        extension: _extensionFor(type),
        message: '',
      );
    } catch (_) {
      return (
        bytes: null,
        extension: '',
        message: 'Couldn\'t read the picture',
      );
    }
  }
  return (bytes: null, extension: '', message: 'No picture on the clipboard');
}

String _extensionFor(String type) => switch (type) {
  'image/jpeg' => 'jpg',
  'image/png' => 'png',
  final other => other.substring('image/'.length).split('+').first,
};
