import 'dart:ui' as ui;

import 'package:askance/engine/engine.dart';
import 'package:askance/engine/polygons.dart';
import 'package:askance/model/study.dart';
import 'package:askance/state/canvas_session.dart';
import 'package:askance/ui/canvas/canvas_surface.dart';
import 'package:askance/ui/study_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('polygons are kept with the study; a damaged one costs only itself, '
      'and a study saved before them opens with none', () {
    const triangle = BoardPolygon([
      Offset(0.1, 0.2),
      Offset(0.8, 0.3),
      Offset(0.4, 0.9),
    ]);
    const settings = StudySettings(polygons: [triangle]);
    final json = settings.toJson();
    expect(StudySettings.fromJson(json), settings);

    json['polygons'] = [
      [0.1, 0.2, 0.8, 0.3],
      [0.1, 0.2, 0.8, 'x', 0.4, 0.9],
      triangle.toJson(),
    ];
    expect(StudySettings.fromJson(json).polygons, const [triangle]);
    expect(StudySettings.fromJson(json..remove('polygons')).polygons, isEmpty);
  });

  testWidgets('on the desktop, in polygon mode, clicks place corners and a '
      'click on the first closes it; then a corner or a side can be dragged', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    late ValueShader shader;
    late ui.Image image;
    await tester.runAsync(() async {
      shader = await ValueShader.load();
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xFF808080), BlendMode.src);
      image = await recorder.endRecording().toImage(400, 600);
    });
    final session = CanvasSession()
      ..image = image
      ..settings = const StudySettings(grid: GridMode.off)
      ..drawingLines = true
      ..guideShape = GuideShape.polygon;

    await tester.pumpWidget(
      MaterialApp(
        home: StudyKeys(
          session: session,
          child: ListenableBuilder(
            listenable: session,
            builder: (_, _) => CanvasSurface(
              session: session,
              shader: shader,
              editLines: true,
            ),
          ),
        ),
      ),
    );

    Future<void> click(double x, double y) async {
      await tester.tapAt(Offset(x, y), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> drag(Offset from, Offset by) async {
      final gesture = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(by / 2);
      await tester.pump();
      await gesture.moveBy(by / 2);
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(seconds: 1));
    }

    void expectCorners(List<Offset> screen) {
      final corners = session.settings.polygons.single.corners;
      expect(corners, hasLength(screen.length));
      for (var i = 0; i < screen.length; i++) {
        final at = Offset(corners[i].dx * 400, corners[i].dy * 600);
        expect((at - screen[i]).distance, lessThan(1e-6), reason: 'corner $i');
      }
    }

    await click(100, 150);
    await click(300, 150);
    // With two placed there is nothing to close yet.
    await click(100, 150);
    expect(session.settings.polygons, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(session.draftPolygon, hasLength(2));

    // A click that slips into a drag still places a corner, where it ends.
    await drag(const Offset(290, 390), const Offset(10, 10));
    // A few pixels off the first corner closes it, adding none; closing
    // with a double click takes nothing out again.
    await tester.tapAt(const Offset(103, 152), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 100));
    await click(103, 152);
    session.selectPolygon(0);
    expect(session.draftPolygon, isEmpty);
    expectCorners(const [Offset(100, 150), Offset(300, 150), Offset(300, 400)]);
    expect(session.selectedPolygon, 0);

    // Taken a little off the corner, it moves with the pointer.
    await drag(const Offset(302, 401), const Offset(-60, 50));
    expectCorners(const [Offset(100, 150), Offset(300, 150), Offset(240, 450)]);
    // By a side, the whole of it moves.
    await drag(const Offset(200, 150), const Offset(20, 30));
    expectCorners(const [Offset(120, 180), Offset(320, 180), Offset(260, 480)]);
    expect(session.view, const ViewTransform(), reason: 'no pan');

    Future<void> doubleClick(double x, double y) async {
      await tester.tapAt(Offset(x, y), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 100));
      await click(x, y);
    }

    // Double clicked anywhere along it, the side that joins the last corner
    // to the first gains one in its middle.
    await doubleClick(155, 255);
    expectCorners(const [
      Offset(120, 180),
      Offset(320, 180),
      Offset(260, 480),
      Offset(190, 330),
    ]);
    // Two slow clicks on a corner only select; a double takes it out.
    await click(320, 180);
    await click(320, 180);
    expect(session.settings.polygons.single.corners, hasLength(4));
    await doubleClick(320, 180);
    expectCorners(const [Offset(120, 180), Offset(260, 480), Offset(190, 330)]);
    // A triangle has none to spare.
    await doubleClick(120, 180);
    expect(session.settings.polygons.single.corners, hasLength(3));

    // Escape gives up a polygon part way without ending the mode or
    // touching the finished one.
    await click(50, 500);
    await click(90, 550);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(session.draftPolygon, isEmpty);
    expect(session.drawingLines, isTrue);
    expect(session.settings.polygons, hasLength(1));

    await tester.pumpWidget(const SizedBox());
    session.image = null;
    session.dispose();
    image.dispose();
  });

  test('finishing with Done keeps a polygon that encloses something, and '
      'delete then removes it', () {
    final session = CanvasSession()
      ..setGuideShape(GuideShape.polygon)
      ..setDrawingLines(true)
      ..addPolygonCorner(const Offset(0.1, 0.1))
      ..addPolygonCorner(const Offset(0.9, 0.1))
      ..addPolygonCorner(const Offset(0.5, 0.9))
      ..setDrawingLines(false);
    addTearDown(session.dispose);
    expect(session.settings.polygons, hasLength(1));
    session.selectPolygon(0);
    expect(session.deleteSelectedGuide(), isTrue);
    expect(session.settings.polygons, isEmpty);
  });
}
