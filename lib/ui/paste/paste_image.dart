import 'dart:typed_data';

export 'paste_image_stub.dart'
    if (dart.library.js_interop) 'paste_image_web.dart'
    show canPasteImage, readClipboardImage;

/// What a paste found: the picture's bytes and file extension, or a line
/// saying why there are none.
typedef PastedImage = ({Uint8List? bytes, String extension, String message});
