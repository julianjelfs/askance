import 'package:flutter/foundation.dart';

import 'reencode_stub.dart' if (dart.library.js_interop) 'reencode_web.dart';

/// Picture bytes and the file extension they are stored under.
typedef ImageBytes = ({Uint8List bytes, String extension});

/// Whether [bytes] open with an ISO base media `ftyp` box, the container
/// AVIF and HEIC share.
bool isIsoMediaImage(Uint8List bytes) =>
    bytes.length >= 12 &&
    bytes[4] == 0x66 && // f
    bytes[5] == 0x74 && // t
    bytes[6] == 0x79 && // y
    bytes[7] == 0x70; // p

/// A picture in a form this build can decode, for anything coming in from
/// outside: a picked file, a photo, a paste.
///
/// Flutter's web engine cannot open a still AVIF in Chrome: it asks the
/// browser's `ImageDecoder` to prefer an animated track, and Chrome then
/// fails with "Failed to retrieve track metadata". The browser itself
/// decodes the file fine, so on the web an AVIF or HEIC is drawn by the
/// browser and kept as a JPEG. The stored picture is then one every device
/// can open, which matters once it travels to another one. Where the
/// browser cannot decode it either (HEIC in Chrome) the bytes come back
/// untouched, and fail as before.
Future<ImageBytes> decodableImage(ImageBytes picked) async {
  if (!kIsWeb || !isIsoMediaImage(picked.bytes)) return picked;
  final jpeg = await reencodeAsJpeg(picked.bytes);
  return jpeg == null ? picked : (bytes: jpeg, extension: 'jpg');
}
