import 'paste_image.dart';

/// Only the web build reads pictures off the clipboard.
bool get canPasteImage => false;

Future<PastedImage> readClipboardImage() async =>
    (bytes: null, extension: '', message: 'Paste is not available here');
