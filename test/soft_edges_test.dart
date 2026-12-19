import 'dart:ui' as ui;

import 'package:askance/engine/deferred_disposer.dart';
import 'package:askance/engine/engine.dart';
import 'package:askance/engine/value_painter.dart';
import 'package:askance/engine/value_scale.dart';
import 'package:askance/model/study.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// Softness blends one value into the next either side of a threshold, on
/// the value map, through the real shader. The middle of a band keeps its
/// value, so the map still says which value a passage is.
void main() {
  /// The value map of a picture [paint] draws, [width] by 64.
  Future<ui.Image> render(
    void Function(Canvas canvas, Rect area) paint, {
    required StudySettings settings,
    int width = 64,
  }) async {
    final shader = await ValueShader.load();
    final area = Rect.fromLTWH(0, 0, width.toDouble(), 64);
    final sourceRecorder = ui.PictureRecorder();
    paint(Canvas(sourceRecorder, area), area);
    final sourcePicture = sourceRecorder.endRecording();
    final source = await sourcePicture.toImage(width, 64);
    sourcePicture.dispose();
    const view = ViewTransform();

    final blurred = await renderBlurredSource(
      source: source,
      outputPx: area.size,
      detail: 1,
      view: view,
    );
    final disposer = DeferredDisposer();
    final recorder = ui.PictureRecorder();
    final painter = ValuePainter(
      shader: shader,
      source: source,
      blurred: blurred,
      settings: settings,
      view: view,
      devicePixelRatio: 1,
      peeking: false,
      disposer: disposer,
      drawGrid: false,
    )..paint(Canvas(recorder, area), area.size);
    final picture = recorder.endRecording();
    final rendered = await picture.toImage(width, 64);
    picture.dispose();
    painter.disposeResources();
    disposer.disposeAll();
    blurred.dispose();
    source.dispose();
    return rendered;
  }

  /// The red channel a flat [grey] is painted in. The ramp is grey, so one
  /// channel tells the value.
  Future<int> painted(int grey, {required double softness}) async {
    final image = await render(
      (canvas, area) => canvas.drawRect(
        area,
        Paint()..color = Color.fromARGB(255, grey, grey, grey),
      ),
      settings: StudySettings(steps: 3, softness: softness),
    );
    final bytes = (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!.buffer.asUint8List();
    image.dispose();
    return bytes[(32 * 64 + 32) * 4];
  }

  int ramp(int band) => (ValueScale.grey.ramp(3)[band].r * 255).round();

  test('softness blends a passage beside a threshold into the value across '
      'it, and leaves the middle of a band its own value', () async {
    // Grey 85 is L* 36.1, just over the 33.3 threshold into the middle band.
    expect(await painted(85, softness: 0), ramp(1));
    final blended = await painted(85, softness: 0.5);
    expect(blended, greaterThan(ramp(0)));
    expect(blended, lessThan(ramp(1)));
    // Grey 128 is L* 53.6, near the middle of the middle band.
    expect(await painted(128, softness: 0.5), ramp(1));
  });
}
