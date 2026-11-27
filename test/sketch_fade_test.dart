import 'dart:ui' as ui;

import 'package:askance/engine/engine.dart';
import 'package:askance/state/canvas_session.dart';
import 'package:askance/ui/canvas/canvas_surface.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ValueShader shader;
  late ui.Image picture;

  Future<ui.Image> grey(int w, int h) {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xFF808080), BlendMode.src);
    return recorder.endRecording().toImage(w, h);
  }

  setUp(() {});

  Future<void> load(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    await tester.runAsync(() async {
      shader = await ValueShader.load();
      picture = await grey(400, 600);
    });
  }

  /// A study with a drawing laid over it at half opacity, on the canvas,
  /// lined up and done with.
  Future<CanvasSession> show(
    WidgetTester tester, {
    bool flipped = false,
  }) async {
    final session = CanvasSession()
      ..image = picture
      ..flipped = flipped;
    final drawing = (await tester.runAsync(() => grey(300, 400)))!;
    session
      ..addSketch(drawing, 'sketch.png')
      ..setAligningSketch(false)
      ..setSketchOpacity(0.5);
    addTearDown(() {
      session.image = null;
      session.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: session,
          builder: (_, _) => CanvasSurface(session: session, shader: shader),
        ),
      ),
    );
    return session;
  }

  testWidgets('a finger dragged sideways over the picture fades the drawing: '
      'rightward shows more of it, even with the picture flipped', (
    tester,
  ) async {
    await load(tester);
    for (final flipped in [false, true]) {
      final session = await show(tester, flipped: flipped);
      await tester.dragFrom(const Offset(200, 300), const Offset(80, 0));
      await tester.pump();
      expect(
        session.settings.sketch!.opacity,
        greaterThan(0.5),
        reason: 'flipped: $flipped',
      );
      await tester.dragFrom(const Offset(200, 300), const Offset(-400, 0));
      await tester.pump();
      expect(session.settings.sketch!.opacity, 0, reason: 'flipped: $flipped');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('lining up, the same drag moves the drawing and leaves its '
      'opacity alone; a mouse drag never fades it', (tester) async {
    await load(tester);
    final session = await show(tester);
    session.setAligningSketch(true);
    await tester.pump();
    final placed = session.settings.sketch!;
    await tester.dragFrom(const Offset(200, 300), const Offset(80, 0));
    await tester.pump();
    expect(session.settings.sketch!.opacity, 0.5);
    expect(session.settings.sketch!.center, isNot(placed.center));

    session.setAligningSketch(false);
    await tester.pump();
    await tester.dragFrom(
      const Offset(200, 300),
      const Offset(80, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(session.settings.sketch!.opacity, 0.5);
    await tester.pumpWidget(const SizedBox());
  });
}
