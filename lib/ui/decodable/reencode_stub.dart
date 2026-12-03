import 'dart:typed_data';

/// Only the web build has a browser to decode with.
Future<Uint8List?> reencodeAsJpeg(Uint8List bytes) async => null;
