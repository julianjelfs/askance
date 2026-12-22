// Straightens a photograph of the tour's drawing to its page, through the
// same page finder a sketch in the app goes through.
//
// Run with:
//   SKETCH=/path/to/photo.jpg flutter test tool/generate_tour_sketch.dart
//   sips -s format jpeg -s formatOptions 80 build/tour-sketch.png \
//     --out assets/onboarding-sketch.jpg

import 'dart:io';
import 'dart:ui' as ui;

import 'package:askance/engine/sketch_page.dart';
import 'package:askance/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('straighten the tour sketch', () async {
    final photo = await decodeImage(
      File(Platform.environment['SKETCH']!).readAsBytesSync(),
    );
    final page = await findPage(photo);
    expect(page, isNotNull, reason: 'no page found in the photograph');
    final straight = await straightenPage(photo, page!, maxSide: 1350);
    final png = await straight.toByteData(format: ui.ImageByteFormat.png);
    File('build/tour-sketch.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}
