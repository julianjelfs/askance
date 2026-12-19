import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'blocks.dart';
import 'crop.dart';
import 'lstar.dart';
import 'regions.dart';

/// How the quantised image is presented.
/// In the order the view selector offers them: the photograph first, since
/// it is what every other view is cut from. Stored by name, so the order is
/// free to change.
enum ViewMode {
  photo('Photo', 'Photograph'),
  value('Values', 'Value map'),

  /// The value map painted in arbitrary hues of the correct values. Tapping
  /// it again deals another palette: the colours keep changing, the values
  /// never do, which is the point.
  random('Random', 'Random hues'),
  skeleton('Edges', 'Edges');

  const ViewMode(this.railLabel, this.longLabel);

  /// The modes whose picture is nothing but the palette, so the palette
  /// swatch has something to say and a band can be isolated.
  bool get paintsOnlyPalette => this == value || this == random;

  /// The word in the view selector, which has a fifth of a phone to fit in.
  final String railLabel;

  /// The fuller name, where there is room for it.
  final String longLabel;
}

/// How the photograph is simplified before it is quantised.
///
/// Stored by name, so the labels can be reworded without stranding studies.
enum Smoothing {
  /// A Gaussian in screen space: everything softens equally and small shapes
  /// dissolve, the way squinting loses detail. Boundaries drift as it deepens,
  /// and what it leaves behind is smooth.
  gaussian('Smooth'),

  /// The same blur, followed by a Kuwahara pass that turns the gradients it
  /// left back into flat patches with definite edges. The blur decides what
  /// merges; this only decides how the result reads.
  kuwahara('Rough'),

  /// The same blur, then every boundary between values traced and pulled
  /// straight: flat blocks with straight edges, the way a drawing is begun.
  /// Worked on the CPU, so it lands a beat after the others.
  block('Block');

  const Smoothing(this.label);

  final String label;
}

/// Half-width of the Kuwahara quadrant, in output pixels.
///
/// The window is a square per quadrant, so the tap count goes with the square
/// of this. It has to be wide enough to span the gradients the blur leaves or
/// there is nothing for it to snap to an edge; beyond that it only costs.
/// Measured full-screen on a Pixel 9a, this is around 50ms.
///
/// Must not exceed KUWAHARA_MAX in the shader, which bounds the loop.
const double kKuwaharaRadius = 12;

/// Narrowest the window is allowed to get, before the fade below.
///
/// Tied to the sigma alone it vanished as soon as the detail control was
/// raised, and with it every trace of what distinguishes this mode: above
/// about half way the two were indistinguishable.
const double kKuwaharaMinRadius = 5;

/// How much of the top of the detail control the floor fades away over.
///
/// At full detail nothing is being simplified — the picture is the photograph
/// quantised and no more — so there is nothing left for a style to apply to,
/// and the two modes ought to arrive at the same image. Holding the floor up
/// to the end kept ROUGH about five points short of that for no reason the
/// picture could show. The separation belongs in the middle, where the
/// simplifying happens, and should run out as the work does.
const double kKuwaharaFloorFade = 0.25;

/// Widest window the shader itself will run, in the pixels it is handed.
/// Matches KUWAHARA_MAX there; anything wider is had by shrinking the picture
/// the pass runs on, which is far cheaper than widening the window — the tap
/// count goes with the square of the window and with the area of the picture
/// at once. Measured full-screen on a Pixel 9a, at detail 30:
///
///     window      12     6      4
///     cost      74ms   33ms   19ms
///
/// 4 is fast enough to be free but reduces so far at the coarse end that the
/// bands come back visibly stair-stepped, which is what this whole approach
/// exists to avoid. 6 keeps them clean.
const double kKuwaharaWindow = 6;

/// Times the smoothing pass to logcat. For measuring the dial above; the
/// integration test is what actually reads it.
const bool kMeasureSmoothing = false;

/// The width the blur and line-weight constants were tuned at.
const double kReferenceWidth = 480;

/// Sigma for the "detail" control. The renderWidth term keeps shapes the same
/// size at any output resolution.
///
/// The ramp is geometric because blur reads logarithmically — twice the sigma
/// is not twice the effect. Ramped linearly, the first half of the slider did
/// nothing perceptible: the portrait below held 93% of its detail at setting 0
/// and 95% at 45.
///
/// The result stays strictly proportional to the render width. computeRegions
/// runs the whole pipeline small and relies on getting the shapes the screen
/// has, so a sigma that drifted with resolution would put the numbers on
/// regions that are not there.
///
/// The ramp alone never reaches zero, and what it left at the top was a
/// pixel or two of blur over a picture the control called fully detailed:
/// soft enough to see beside the original. So the last [kSharpFade] of the
/// control takes the sigma the rest of the way down, and at full detail the
/// picture is the photograph, untouched.
double blurSigma(double detail, double renderWidth) {
  const ceiling = 16.4, floor = 0.4;
  return ceiling *
      math.pow(floor / ceiling, detail) *
      ((1 - detail) / kSharpFade).clamp(0.0, 1.0) *
      (renderWidth / kReferenceWidth);
}

/// How much of the top of the detail control the blur runs out over. Short
/// of every stage, so none of them moves.
const double kSharpFade = 0.1;

/// A sigma below this blurs nothing a screen can show, and is not asked for.
const double kNoBlur = 0.05;

/// Skeleton stroke weight, in output pixels.
double skeletonLineWidth(double renderWidth) =>
    math.max(1, (renderWidth / kReferenceWidth).roundToDouble());

/// Where the source image lands in an [output]-sized frame at 1x zoom: whole,
/// centred, with the ground showing on whichever pair of edges is short.
///
/// The handoff notes describe a cover crop aligned 32% from the top, which
/// keeps a head in frame on a portrait but hides most of a landscape. Starting
/// from the whole photograph makes no decision on the artist's behalf: zoom is
/// how you choose a passage, and it now remembers the one you chose.
Rect containRect(Size source, Size output) {
  final scale = math.min(
    output.width / source.width,
    output.height / source.height,
  );
  final w = source.width * scale;
  final h = source.height * scale;
  return Rect.fromLTWH((output.width - w) / 2, (output.height - h) / 2, w, h);
}

/// Pan/zoom over the cover-cropped frame.
///
/// [offset] is a *fraction* of the output size, not a pixel count, so the same
/// transform describes the same crop at any resolution. That matters because
/// the same view is applied at three different scales at once: the photograph
/// is drawn in logical pixels, the blur pass renders in device pixels, and an
/// export renders at 1200 or 2480 wide. A pixel offset would make those three
/// disagree the moment you panned or zoomed.
class ViewTransform {
  const ViewTransform({
    this.zoom = 1,
    this.offset = Offset.zero,
    this.bleed = false,
  });

  final double zoom;

  /// Pan, as a fraction of the picture's width and height shown whole: how
  /// far the zoomed picture's top left sits from where it sits at 1x.
  ///
  /// Measured against the picture rather than the room it is shown in, so
  /// the same passage stays in the same place when that room changes shape:
  /// the controls sliding away, a window resized.
  final Offset offset;

  /// Whether zooming may grow the picture past its own frame to fill the
  /// whole output. A study never does: its frame is the photograph, or the
  /// board it is cropped to, and zooming magnifies the passage inside that
  /// frame without changing its shape. A thumbnail or a backdrop does, since
  /// it reads better filling its space.
  final bool bleed;

  static const double minZoom = 1;
  static const double maxZoom = 6;

  /// The rect the picture is held inside: where it sits whole, or the whole
  /// output for a view that [bleed]s.
  Rect frame(Size source, Size output) =>
      bleed ? Offset.zero & output : containRect(source, output);

  /// Destination rect for the source image. Once zoomed past the point where
  /// the image covers its [frame] it is clamped so the ground cannot show;
  /// below that it stays centred in the frame.
  Rect destination(Size source, Size output) {
    final base = containRect(source, output);
    final scaled = Rect.fromLTWH(
      base.left + offset.dx * base.width,
      base.top + offset.dy * base.height,
      base.width * zoom,
      base.height * zoom,
    );
    return _clampToCover(scaled, frame(source, output));
  }

  /// The offset that [destination] actually used, after clamping.
  Offset clampedOffset(Size source, Size output) {
    if (output.isEmpty || source.isEmpty) return offset;
    final base = containRect(source, output);
    final dest = destination(source, output);
    return Offset(
      (dest.left - base.left) / base.width,
      (dest.top - base.top) / base.height,
    );
  }

  /// The part of the output the photograph actually occupies: its [frame],
  /// or less than that while a view that bleeds is not zoomed far enough to
  /// cover the output.
  Rect visible(Size source, Size output) =>
      destination(source, output).intersect(frame(source, output));

  /// The part of the picture on screen, as a fraction of each side: the
  /// whole of it at 1x, a passage of it once zoomed.
  Rect shown(Size source, Size output) {
    final dest = destination(source, output);
    if (dest.isEmpty) return const Rect.fromLTRB(0, 0, 1, 1);
    final area = visible(source, output);
    return Rect.fromLTRB(
      (area.left - dest.left) / dest.width,
      (area.top - dest.top) / dest.height,
      (area.right - dest.left) / dest.width,
      (area.bottom - dest.top) / dest.height,
    );
  }

  static Rect _clampToCover(Rect r, Rect frame) {
    var dx = 0.0, dy = 0.0;
    if (r.width >= frame.width) {
      if (r.left > frame.left) dx = frame.left - r.left;
      if (r.right + dx < frame.right) dx = frame.right - r.right;
    } else {
      dx = frame.center.dx - r.center.dx;
    }
    if (r.height >= frame.height) {
      if (r.top > frame.top) dy = frame.top - r.top;
      if (r.bottom + dy < frame.bottom) dy = frame.bottom - r.bottom;
    } else {
      dy = frame.center.dy - r.center.dy;
    }
    return r.shift(Offset(dx, dy));
  }

  ViewTransform copyWith({double? zoom, Offset? offset}) => ViewTransform(
    zoom: zoom ?? this.zoom,
    offset: offset ?? this.offset,
    bleed: bleed,
  );

  /// Zoom to [target] keeping the point under the finger fixed. [focus] is in
  /// output-space pixels, matching the size the gesture was measured in.
  ViewTransform zoomedAt(
    Offset focus,
    double target,
    Size source,
    Size output,
  ) {
    if (output.isEmpty || source.isEmpty) return this;
    final next = target.clamp(minZoom, maxZoom);
    final k = next / zoom;
    // The focal point has to be a fraction of the picture too, or it is
    // compared against an offset in different units.
    final base = containRect(source, output);
    final f = Offset(
      (focus.dx - base.left) / base.width,
      (focus.dy - base.top) / base.height,
    );
    final candidate = copyWith(
      zoom: next,
      offset: Offset(
        f.dx - (f.dx - offset.dx) * k,
        f.dy - (f.dy - offset.dy) * k,
      ),
    );
    return candidate.copyWith(offset: candidate.clampedOffset(source, output));
  }

  @override
  bool operator ==(Object other) =>
      other is ViewTransform &&
      other.zoom == zoom &&
      other.offset == offset &&
      other.bleed == bleed;

  @override
  int get hashCode => Object.hash(zoom, offset, bleed);
}

/// How far one scroll event zooms: a factor to multiply the zoom by, in
/// proportion to the distance scrolled, so a scroll that arrives as many
/// small events zooms exactly as far as the same scroll in one.
///
/// A fixed step per event made a trackpad, which sends dozens of tiny events
/// for one gentle swipe, many times as sensitive as a mouse wheel, which sends
/// one per notch. At this rate a wheel notch (100 logical pixels) zooms
/// about 1.2×. Scrolling down zooms out.
double scrollZoomFactor(double scrollDy) => math.exp(-scrollDy / 550);

/// [base] zoomed just far enough that the photograph covers [output].
///
/// A study is shown whole, but a thumbnail or a backdrop is an indication of
/// a picture rather than the picture itself, and reads better filling its
/// space than sitting in it with the ground showing. The pan is kept, so a
/// card still shows roughly the passage that was last being worked on.
ViewTransform coveringView(ViewTransform base, Size source, Size output) {
  if (output.isEmpty || source.isEmpty) return base;
  final whole = containRect(source, output);
  if (whole.isEmpty) return base;
  final bleeding = ViewTransform(
    zoom: base.zoom,
    offset: base.offset,
    bleed: true,
  );
  final needed = math.max(
    output.width / whole.width,
    output.height / whole.height,
  );
  if (needed <= base.zoom) {
    return bleeding.copyWith(offset: bleeding.clampedOffset(source, output));
  }

  // Grown about the middle of the frame, not about its origin. A landscape
  // shown whole already meets the sides, so scaling it up from the origin
  // pins its left edge and the card ends up showing the left of the
  // photograph — rarely where anything worth looking at is.
  //
  // Deliberately not capped at maxZoom: covering is the point, and a very
  // wide photograph in a tall card can need more than a hand could pinch.
  const centre = Offset(0.5, 0.5);
  final k = needed / base.zoom;
  final candidate = bleeding.copyWith(
    zoom: needed,
    offset: Offset(
      centre.dx - (centre.dx - base.offset.dx) * k,
      centre.dy - (centre.dy - base.offset.dy) * k,
    ),
  );
  return candidate.copyWith(offset: candidate.clampedOffset(source, output));
}

/// Renders the blurred, cropped source at output resolution.
///
/// This is the input to the shader. The blur has to happen in screen space —
/// that is what makes shapes simplify uniformly however far you have zoomed —
/// so it cannot be folded into the fragment pass at sigma 16.
///
/// Deliberately asynchronous: `Picture.toImageSync` hands back an image whose
/// backing texture may not have been rasterised yet, and binding that as a
/// shader sampler intermittently samples an empty texture. `toImage` waits for
/// the raster thread, at the cost of the result landing a frame later.
/// The Kuwahara program, compiled once on first use.
///
/// Held here rather than behind a provider because the pass that needs it is a
/// plain function, reached from the canvas, the shelf and an export alike.
Future<ui.FragmentProgram>? _kuwaharaProgram;

Future<ui.Image> renderBlurredSource({
  required ui.Image source,
  required Size outputPx,
  required double detail,
  required ViewTransform view,
  Smoothing smoothing = Smoothing.gaussian,
  bool lockDetail = false,
  Rect crop = kWholeImage,
  int steps = 3,
  double bias = 0,
  double contrast = 0,
  FamilySplit? split,
  double quadrantRadius = kKuwaharaRadius,
}) async {
  if (smoothing == Smoothing.block) {
    return _renderBlocks(
      contrast: contrast,
      split: split,
      source: source,
      outputPx: outputPx,
      detail: detail,
      view: view,
      lockDetail: lockDetail,
      crop: crop,
      steps: steps,
      bias: bias,
    );
  }
  final cropPx = cropPixels(
    Size(source.width.toDouble(), source.height.toDouble()),
    crop,
  );
  final sourceSize = cropPx.size;
  final dest = view.destination(sourceSize, outputPx);
  // Only the part of the frame the photograph occupies. Rendering the whole
  // frame instead would leave transparent margins whenever the image is shown
  // whole, and the blur would pull that transparency inwards as a dark fringe
  // along the edges of the picture.
  final area = view.visible(sourceSize, outputPx);

  // By default the blur is in screen space: zooming in resolves finer
  // shapes, the way leaning closer to a scene does. Locking the detail
  // scales the sigma with the zoom instead, so the blur holds still against
  // the photograph and zooming magnifies the same simplification — the way
  // leaning closer to a painting doesn't add detail the painter left out.
  final zoomHold = lockDetail ? view.zoom : 1.0;
  final sigma = blurSigma(detail, outputPx.width) * zoomHold;

  // How wide a window the flattening pass wants, if it is going to run. Worked
  // out at the reference width and scaled like the sigma: in output pixels it
  // would not survive a change of resolution, and computeRegions runs this
  // whole pipeline small expecting the shapes the screen has.
  final flattenRadius = smoothing == Smoothing.gaussian
      ? 0.0
      : (blurSigma(detail, kReferenceWidth) * zoomHold).clamp(
              // A ceiling below the floor means the ceiling: the floor keeps
              // the mode recognisable, it does not override a set limit.
              math.min(
                kKuwaharaMinRadius *
                    ((1 - detail) / kKuwaharaFloorFade).clamp(0.0, 1.0),
                quadrantRadius,
              ),
              quadrantRadius,
            ) *
            (outputPx.width / kReferenceWidth);

  // A window wider than the shader will run is had by working smaller instead.
  // The whole pass then renders at that size — there is no point blurring at
  // full resolution only to throw most of it away, and every offscreen this
  // pass rasterises is a GPU round trip the gesture has to wait behind.
  //
  // Nothing is lost by it. A reduction only happens when the sigma is at least
  // as large as the window, so the blur has already taken out everything finer
  // than the pixels being dropped.
  final reduction = math.max(1.0, flattenRadius / kKuwaharaWindow);
  final w = math.max(1, (area.width / reduction).round());
  final h = math.max(1, (area.height / reduction).round());

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
  );
  // The offscreen is whole pixels but the area it stands for is not, and the
  // value shader stretches it across that area whatever size it came out. So
  // place the photograph by the scale those rounded dimensions actually imply,
  // per axis, rather than by the nominal reduction.
  //
  // Rounding each axis independently and then scaling both by the same number
  // left the grid a fraction of a percent out of square, which is a few pixels
  // of skew across a frame — and it changes every time the rounding tips over,
  // so a pinch shears the picture back and forth as it goes.
  final scaleX = w / area.width;
  final scaleY = h / area.height;
  final local = dest.shift(-area.topLeft);
  final placed = Rect.fromLTRB(
    local.left * scaleX,
    local.top * scaleY,
    local.right * scaleX,
    local.bottom * scaleY,
  );

  // The blur must run over the *magnified* pixels, in output space, and this
  // has to be spelled out with a layer rather than hung off the paint.
  //
  // Given `drawImageRect` with an imageFilter on its Paint, Skia filters the
  // result in device space, which is what we want, but Impeller filters the
  // source image in the image's own space and magnifies the blurred result
  // afterwards. That makes the effective on-screen sigma scale with the zoom,
  // so zooming in returns the identical shapes at a larger size instead of
  // resolving finer ones — the single behaviour the app exists for, working on
  // web and silently doing nothing on Android, iOS and macOS.
  //
  // Rasterising into a layer first and filtering that layer is unambiguous on
  // both backends: the sigma is pinned to output pixels.
  final sharp = sigma < kNoBlur;
  if (!sharp) {
    canvas.saveLayer(
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()
        // Clamp rather than decal: a decal blur pulls transparency in from
        // outside the layer and leaves a dark rim once premultiplied.
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: sigma * scaleX,
          sigmaY: sigma * scaleY,
          tileMode: TileMode.clamp,
        ),
    );
  }
  canvas.drawImageRect(
    source,
    cropPx,
    placed,
    Paint()..filterQuality = FilterQuality.medium,
  );
  if (!sharp) canvas.restore();

  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  picture.dispose();

  // With nothing blurred there are no gradients for the flattening to turn
  // back into patches.
  if (smoothing == Smoothing.gaussian || sharp) return image;

  // Both modes merge by the same blur, so the detail slider means the same
  // thing in each. All Kuwahara does is decide the character of what is left:
  // it turns the soft gradients the blur produced back into flat patches with
  // definite edges. Giving it the merging to do as well was the mistake — it
  // preserves edges by design, so widening its window coarsened the shapes
  // without ever reducing how many there were.
  final flattened = await _kuwahara(
    blurred: image,
    quadrantRadius: flattenRadius / reduction,
  );
  image.dispose();
  return flattened;
}

/// Width the BLOCK outlines are traced at, in pixels. The blur has already
/// taken out everything much finer than the shapes being kept, so tracing at
/// full resolution only multiplies the work.
const double kBlockTraceWidth = 600;

/// How far, as a share of the blur's sigma, an outline may stray from the
/// straight run that replaces it. Larger is fewer, longer edges.
const double kBlockStraightness = 0.75;

/// BLOCK: the blur, quantised and traced on the CPU, every outline pulled
/// straight, and the result filled in flat greys that the value shader reads
/// back as the bands they came from — so every mode, palette and isolated band
/// works over it unchanged.
Future<ui.Image> _renderBlocks({
  required ui.Image source,
  required Size outputPx,
  required double detail,
  required ViewTransform view,
  required bool lockDetail,
  required Rect crop,
  required int steps,
  required double bias,
  required double contrast,
  required FamilySplit? split,
}) async {
  final sourceSize = croppedSize(
    Size(source.width.toDouble(), source.height.toDouble()),
    crop,
  );
  final area = view.visible(sourceSize, outputPx);
  final w = math.max(1, area.width.round());
  final h = math.max(1, area.height.round());

  // The same blur, smaller. The sigma follows the output width, so the shapes
  // are the ones the full-size pass would have made.
  final f = math.min(1.0, kBlockTraceWidth / outputPx.width);
  final traced = await renderBlurredSource(
    source: source,
    outputPx: outputPx * f,
    detail: detail,
    view: view,
    lockDetail: lockDetail,
    crop: crop,
  );
  final rgba = (await traced.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!.buffer.asUint8List();
  final tw = traced.width, th = traced.height;
  traced.dispose();

  final sigma =
      blurSigma(detail, outputPx.width * f) * (lockDetail ? view.zoom : 1);
  final shapes = await compute(blockShapes, (
    rgba: rgba,
    width: tw,
    height: th,
    steps: steps,
    bias: bias,
    contrast: contrast,
    split: split,
    tolerance: math.max(1.0, sigma * kBlockStraightness),
  ));

  Color grey(int band) {
    final v = clampChannel8(
      luminanceOfLstar(
        bandCentreLstar(band, steps, bias, contrast: contrast, split: split),
      ),
    );
    return Color.fromARGB(255, v, v, v);
  }

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
  );
  // Aliased: a softened edge would be an in-between grey, and the shader
  // would read it as a sliver of some other value along every boundary.
  canvas.drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()
      ..color = grey(steps - 1)
      ..isAntiAlias = false,
  );
  canvas.scale(w / shapes.width, h / shapes.height);
  // Lightest first, each darker mask over the last.
  for (var k = shapes.masks.length - 1; k >= 0; k--) {
    final loops = shapes.masks[k];
    if (loops.isEmpty) continue;
    final path = Path()..fillType = PathFillType.evenOdd;
    for (final loop in loops) {
      path.addPolygon(loop, true);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = grey(k)
        ..isAntiAlias = false,
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  picture.dispose();
  return image;
}

/// Turns the soft gradients a blur leaves into flat patches with definite
/// edges, by replacing each pixel with the mean of whichever of four
/// overlapping quadrants around it is flattest.
///
/// Runs over the already-blurred image, so it inherits whatever the detail
/// setting merged and only decides how the result reads. The window can stay
/// narrow because it is no longer being asked to reach across features.
///
/// The caller has already rendered that image small enough for the window to
/// fit inside [kKuwaharaWindow], so this is a single pass over what it is
/// given.
Future<ui.Image> _kuwahara({
  required ui.Image blurred,
  required double quadrantRadius,
}) async {
  final program = await (_kuwaharaProgram ??= ui.FragmentProgram.fromAsset(
    'shaders/kuwahara.frag',
  ));
  final clock = Stopwatch()..start();
  final width = blurred.width;
  final height = blurred.height;
  final size = Size(width.toDouble(), height.toDouble());
  final radius = math.min(quadrantRadius, kKuwaharaWindow);

  final shader = program.fragmentShader()
    ..setFloat(0, size.width)
    ..setFloat(1, size.height)
    ..setFloat(2, radius)
    ..setImageSampler(0, blurred);

  final recorder = ui.PictureRecorder();
  ui.Canvas(
    recorder,
    Offset.zero & size,
  ).drawRect(Offset.zero & size, Paint()..shader = shader);
  final picture = recorder.endRecording();
  final flattened = await picture.toImage(width, height);
  picture.dispose();
  shader.dispose();

  if (kMeasureSmoothing) {
    final taps = 4 * math.pow(radius + 1, 2) * width * height;
    debugPrint(
      '[askance] ROUGH ${width}x$height '
      'r=${radius.toStringAsFixed(1)} '
      '${(taps / 1e6).toStringAsFixed(0)}M taps ${clock.elapsedMilliseconds}ms',
    );
  }
  return flattened;
}

/// Identifies a blur result, so it is recomputed only when it has to be.
Object blurKeyFor({
  required ui.Image source,
  required Size outputPx,
  required double detail,
  required ViewTransform view,
  required Smoothing smoothing,
  required bool lockDetail,
  Rect crop = kWholeImage,
  int steps = 3,
  double bias = 0,
  double contrast = 0,
  FamilySplit? split,
}) => Object.hash(
  // The pass belongs to a particular photograph. Without this a new image
  // loaded under identical settings collided with the old key, and the
  // canvas kept showing the previous picture's pass.
  identityHashCode(source),
  outputPx.width,
  outputPx.height,
  detail,
  view.zoom,
  view.offset,
  smoothing,
  lockDetail,
  crop,
  // Only BLOCK draws the bands into the pass itself; for the others a change
  // of values is the shader's business and must not cost a new blur.
  smoothing == Smoothing.block ? steps : 0,
  smoothing == Smoothing.block ? bias : 0,
  smoothing == Smoothing.block ? contrast : 0,
  smoothing == Smoothing.block ? split : null,
);

/// Wraps the compiled fragment program and knows how to set its uniforms.
class ValueShader {
  ValueShader(this._program, this._photo);

  final ui.FragmentProgram _program;

  /// PHOTO's own program: black and white, brightness and contrast.
  final ui.FragmentProgram _photo;

  static Future<ValueShader> load() async => ValueShader(
    await ui.FragmentProgram.fromAsset('shaders/askance.frag'),
    await ui.FragmentProgram.fromAsset('shaders/photo.frag'),
  );

  /// The photograph drawn into [dest], toned: [crop] is the part of [source]
  /// it stands for, as fractions of each side.
  ui.FragmentShader buildPhoto({
    required ui.Image source,
    required Rect dest,
    required Rect crop,
    required bool mono,
    required double shift,
    required double contrast,
  }) => _photo.fragmentShader()
    ..setFloat(0, dest.left)
    ..setFloat(1, dest.top)
    ..setFloat(2, dest.width)
    ..setFloat(3, dest.height)
    ..setFloat(4, crop.left)
    ..setFloat(5, crop.top)
    ..setFloat(6, crop.right)
    ..setFloat(7, crop.bottom)
    ..setFloat(8, mono ? 1 : 0)
    ..setFloat(9, shift)
    ..setFloat(10, contrast)
    ..setImageSampler(0, source);

  ui.FragmentShader build({
    required Rect area,
    required Size devicePx,
    required int steps,
    required List<Color> ramp,
    required bool skeleton,
    required int skeletonFill,
    required double bias,
    required double contrast,
    int shadowBands = 0,
    FamilySplit? split,
    Color outline = const Color(0xFF000000),
    bool familyOutline = false,
    double softness = 0,
  }) {
    final shader = _program.fragmentShader();
    shader
      ..setFloat(0, area.width)
      ..setFloat(1, area.height)
      ..setFloat(2, area.left)
      ..setFloat(3, area.top)
      ..setFloat(4, devicePx.width)
      ..setFloat(5, devicePx.height)
      ..setFloat(6, steps.toDouble())
      ..setFloat(
        7,
        familyOutline
            ? 2
            : skeleton
            ? 1
            : 0,
      )
      ..setFloat(8, skeletonLineWidth(devicePx.width))
      ..setFloat(9, bias);

    for (var i = 0; i < 7; i++) {
      final c = ramp[math.min(i, ramp.length - 1)];
      shader
        ..setFloat(10 + i * 3, c.r)
        ..setFloat(11 + i * 3, c.g)
        ..setFloat(12 + i * 3, c.b);
    }
    shader
      ..setFloat(31, skeletonFill.toDouble())
      ..setFloat(32, contrast)
      ..setFloat(33, (split?.shadow ?? shadowBands).toDouble())
      ..setFloat(34, outline.r)
      ..setFloat(35, outline.g)
      ..setFloat(36, outline.b)
      ..setFloat(37, split?.at ?? 0)
      ..setFloat(38, softness);
    return shader;
  }
}
