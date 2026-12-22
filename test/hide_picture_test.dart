import 'dart:ui' as ui;

import 'package:askance/engine/deferred_disposer.dart';
import 'package:askance/engine/engine.dart';
import 'package:askance/engine/lines.dart';
import 'package:askance/engine/value_painter.dart';
import 'package:askance/model/study.dart';
import 'package:askance/state/canvas_session.dart';
import 'package:askance/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _line = BoardLine(Offset(0, 0.5), Offset(1, 0.5));

void main() {
  test('the picture hides only while there are guides to show, and comes '
      'back for the dropper, which reads it', () {
    final session = CanvasSession();
    addTearDown(session.dispose);
    session.setPictureHidden(true);
    expect(session.pictureHidden, isFalse, reason: 'nothing else to show');

    session
      ..addLine(_line)
      ..setPictureHidden(true);
    expect(session.pictureHidden, isTrue);
    session.deleteSelectedGuide();
    session.addLine(_line);
    expect(
      session.pictureHidden,
      isFalse,
      reason: 'a line drawn after the last was deleted hides nothing',
    );

    session
      ..setPictureHidden(true)
      ..setProbing(true);
    expect(session.pictureHidden, isFalse);
  });

  test('hidden, the picture is blank paper with the guides still over it; a '
      'peek shows the picture', () async {
    final shader = await ValueShader.load();
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xFF808080), BlendMode.src);
    final source = await recorder.endRecording().toImage(100, 100);
    addTearDown(source.dispose);

    /// The colour clear of the line, and on it.
    Future<(int, int)> paint({required bool peeking}) async {
      final disposer = DeferredDisposer();
      final recorder = ui.PictureRecorder();
      ValuePainter(
        shader: shader,
        source: source,
        blurred: null,
        settings: const StudySettings(grid: GridMode.off, lines: [_line]),
        view: const ViewTransform(),
        devicePixelRatio: 1,
        peeking: peeking,
        disposer: disposer,
        drawGrid: true,
        hidePicture: true,
      ).paint(Canvas(recorder), const Size(100, 100));
      final image = await recorder.endRecording().toImage(100, 100);
      final bytes = (await image.toByteData())!;
      image.dispose();
      disposer.disposeAll();
      int at(int x, int y) {
        final rgba = bytes.getUint32((y * 100 + x) * 4);
        return (rgba >> 8) | ((rgba & 0xFF) << 24);
      }

      return (at(40, 20), at(40, 50));
    }

    final accent = AskanceColors.accent.toARGB32();
    expect(await paint(peeking: false), (
      AskanceColors.paper.toARGB32(),
      accent,
    ));
    expect(await paint(peeking: true), (0xFF808080, accent));
  });
}
