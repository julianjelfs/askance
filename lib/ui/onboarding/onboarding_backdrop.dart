import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../engine/blur_pass.dart';
import '../../engine/deferred_disposer.dart';
import '../../engine/engine.dart';
import '../../engine/landmarks.dart';
import '../../engine/lines.dart';
import '../../engine/sketch.dart';
import '../../engine/value_painter.dart';
import '../../model/study.dart';
import '../../state/providers.dart';
import '../../theme.dart';
import '../canvas/points_compare.dart';

/// The photograph the tour runs on, which the empty shelf also offers as a
/// study to try.
const kSamplePortrait = 'assets/onboarding-portrait.jpg';

/// A drawing of [kSamplePortrait], for the panel on checking a sketch.
const kSampleSketch = 'assets/onboarding-sketch.jpg';

/// The photograph the onboarding panels are drawn over, decoded once.
final onboardingImageProvider = _assetImage(kSamplePortrait);

/// The drawing laid over it, decoded once.
final onboardingSketchProvider = _assetImage(kSampleSketch);

FutureProvider<ui.Image?> _assetImage(String asset) =>
    FutureProvider((ref) async {
      try {
        final data = await rootBundle.load(asset);
        final image = await decodeImage(data.buffer.asUint8List());
        ref.onDispose(image.dispose);
        return image;
      } catch (e) {
        // Onboarding without a backdrop is still perfectly readable.
        return null;
      }
    });

Size _sizeOf(ui.Image image) =>
    Size(image.width.toDouble(), image.height.toDouble());

/// The tour's drawing compared with its photograph, exactly as the sketch
/// check compares any other. Null when [settings] hold too few points.
LandmarkFit? tourFit(StudySettings settings, Size photo, Size drawing) {
  final marks = settings.sketch?.marks ?? const <Offset?>[];
  final pairs = [
    for (final (i, l) in settings.landmarks.indexed)
      if (i < marks.length)
        if (marks[i] case final mark?) (l, mark),
  ];
  return fitLandmarks(
    [
      for (final (l, _) in pairs)
        Offset(l.at.dx * photo.width, l.at.dy * photo.height),
    ],
    [
      for (final (_, m) in pairs)
        Offset(m.dx * drawing.width, m.dy * drawing.height),
    ],
    names: [for (final (l, _) in pairs) l.name],
  );
}

/// Runs the real engine behind the onboarding copy, so each panel shows the
/// thing it is describing rather than illustrating it.
///
/// Held behind a scrim that goes to solid ink at the bottom, where the title,
/// body and call to action sit.
class OnboardingBackdrop extends ConsumerStatefulWidget {
  const OnboardingBackdrop({
    super.key,
    required this.settings,
    this.onSettled,
    this.sketchFade = kAlwaysCompleteAnimation,
  });

  final StudySettings settings;

  /// How far the drawing in [settings], if any, has faded in, from none of it
  /// to its own opacity.
  final Animation<double> sketchFade;

  /// Fires once each time the pass for the *current* settings has rendered —
  /// the moment this backdrop is actually showing what it was asked for. The
  /// onboarding crossfade waits for it: fading in a backdrop that is still
  /// showing the raw photograph defeats the point.
  final void Function(StudySettings settled)? onSettled;

  @override
  ConsumerState<OnboardingBackdrop> createState() => _OnboardingBackdropState();
}

class _OnboardingBackdropState extends ConsumerState<OnboardingBackdrop> {
  final _disposer = DeferredDisposer();
  final _blur = BlurPass();
  StudySettings? _settled;

  @override
  void dispose() {
    _disposer.disposeAll();
    _blur.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = ref.watch(onboardingImageProvider).valueOrNull;
    final shader = ref.watch(shaderProvider).valueOrNull;
    final sketch = widget.settings.sketch == null
        ? null
        : ref.watch(onboardingSketchProvider).valueOrNull;
    if (image == null || shader == null) {
      return const ColoredBox(color: AskanceColors.graphite);
    }

    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size.isEmpty) {
          return const ColoredBox(color: AskanceColors.graphite);
        }

        // A study is shown whole; a backdrop is not a study. Fill the screen,
        // or it hangs in the middle as a panel.
        final view = coveringView(
          const ViewTransform(),
          Size(image.width.toDouble(), image.height.toDouble()),
          size,
        );

        _blur.request(
          source: image,
          outputPx: size * dpr,
          detail: widget.settings.detail,
          view: view,
          smoothing: widget.settings.smoothing,
          steps: widget.settings.steps,
          bias: widget.settings.bias,
        );

        return ListenableBuilder(
          listenable: _blur,
          builder: (context, _) {
            if (_blur.isCurrent &&
                _blur.image != null &&
                _settled != widget.settings) {
              _settled = widget.settings;
              final settings = widget.settings;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) widget.onSettled?.call(settings);
              });
            }
            return CustomPaint(
              size: Size.infinite,
              painter: ValuePainter(
                shader: shader,
                source: image,
                blurred: _blur.image,
                settings: widget.settings,
                view: view,
                devicePixelRatio: dpr,
                peeking: false,
                disposer: _disposer,
                drawGrid: true,
              ),
              foregroundPainter: sketch == null
                  ? null
                  : _SketchPainter(
                      image: sketch,
                      settings: widget.settings,
                      photo: _sizeOf(image),
                      picture: view.destination(_sizeOf(image), size),
                      fade: widget.sketchFade,
                    ),
            );
          },
        );
      },
    );
  }
}

/// The drawing in [settings] laid over the photograph where its landmarks
/// put it.
class _SketchPainter extends CustomPainter {
  _SketchPainter({
    required this.image,
    required this.settings,
    required this.photo,
    required this.picture,
    required this.fade,
  }) : super(repaint: fade);

  final Animation<double> fade;

  final ui.Image image;
  final StudySettings settings;
  final Size photo;

  /// Where the whole photograph is drawn.
  final Rect picture;

  @override
  void paint(Canvas canvas, Size size) {
    final sketch = settings.sketch;
    final fit = tourFit(settings, photo, _sizeOf(image));
    if (sketch == null || fit == null || fade.value == 0) return;
    paintSketch(
      canvas,
      image,
      fit.overlay(
        sketch.copyWith(opacity: sketch.opacity * fade.value),
        photo,
        _sizeOf(image),
      ),
      settings.crop,
      picture,
      picture.intersect(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_SketchPainter old) =>
      old.image != image ||
      old.settings != settings ||
      old.photo != photo ||
      old.picture != picture ||
      old.fade != fade;
}

/// The landmarks in [settings], placed where [OnboardingBackdrop] draws the
/// drawing. Its own layer so it can lie over the scrim: under it, the marks
/// are too dim to make out.
class OnboardingLandmarks extends ConsumerWidget {
  const OnboardingLandmarks({super.key, required this.settings});

  final StudySettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = ref.watch(onboardingImageProvider).valueOrNull;
    final sketch = ref.watch(onboardingSketchProvider).valueOrNull;
    if (image == null || sketch == null) return const SizedBox.expand();
    final photo = _sizeOf(image);
    final fit = tourFit(settings, photo, _sizeOf(sketch));
    if (fit == null) return const SizedBox.expand();
    final s = DesignScale.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return CustomPaint(
          size: Size.infinite,
          painter: _LandmarksPainter(
            fit: fit,
            photo: photo,
            picture: coveringView(
              const ViewTransform(),
              photo,
              size,
            ).destination(photo, size),
            bottom:
                size.height -
                MediaQuery.paddingOf(context).bottom -
                _copyHeight * s,
            scale: s,
          ),
        );
      },
    );
  }
}

/// The landmarks as the sketch check shows them: a ring where each was
/// drawn, and an arrow to where it belongs for any that is out. The label of
/// one that is out is picked out too, as the arrow alone can be short.
class _LandmarksPainter extends CustomPainter {
  _LandmarksPainter({
    required this.fit,
    required this.photo,
    required this.picture,
    required this.bottom,
    required this.scale,
  });

  final LandmarkFit fit;
  final Size photo;

  /// Where the whole photograph is drawn.
  final Rect picture;

  /// Marks that would reach below this, or off the top, are left out whole.
  final double bottom;
  final double scale;

  Offset _place(Offset at) => lineToScreen(
    Offset(at.dx / photo.width, at.dy / photo.height),
    const Rect.fromLTWH(0, 0, 1, 1),
    picture,
  );

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < fit.picture.length; i++) {
      final drawn = _place(fit.fitted(i));
      if (drawn.dy < 30 * scale || drawn.dy + 8 * scale > bottom) continue;
      final out = fit.error(i).distance >= kPointTolerance;
      if (out) {
        paintPointArrow(canvas, drawn, _place(fit.picture[i]), scale);
      }
      paintPointRing(canvas, drawn, scale);
      paintPointLabel(
        canvas,
        drawn,
        fit.names[i] ?? '${i + 1}',
        scale,
        on: out,
      );
    }
  }

  @override
  bool shouldRepaint(_LandmarksPainter old) =>
      old.fit != fit ||
      old.photo != photo ||
      old.picture != picture ||
      old.bottom != bottom ||
      old.scale != scale;
}

/// The room the tour's copy and button take at the foot of the screen.
const double _copyHeight = 345;

/// Darkens the backdrop into the ink ground the copy needs to sit on.
class OnboardingScrim extends StatelessWidget {
  const OnboardingScrim({super.key, this.light = false});

  /// Leaves the picture nearly as it is down to the copy: pencil over a
  /// photograph is too faint to read through the usual scrim.
  final bool light;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final height = constraints.maxHeight;
      final s = DesignScale.of(context);
      final copy =
          height - MediaQuery.paddingOf(context).bottom - _copyHeight * s;
      double at(double y) => (y / height).clamp(0.0, 1.0);
      return AnimatedContainer(
        duration: const Duration(milliseconds: 320),
        curve: AskanceMotion.slide,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            // Darker at the very top either way, for Skip to show against.
            colors: light
                ? const [
                    Color(0x991C1B1A),
                    Color(0x261C1B1A),
                    Color(0x331C1B1A),
                    Color(0xD91C1B1A),
                    AskanceColors.graphite,
                  ]
                : const [
                    Color(0x591C1B1A),
                    Color(0x921C1B1A),
                    Color(0xCC1C1B1A),
                    AskanceColors.graphite,
                    AskanceColors.graphite,
                  ],
            stops: light
                ? [
                    0,
                    at(80 * s),
                    at(copy - 130 * s),
                    at(copy + 10 * s),
                    at(copy + 90 * s),
                  ]
                : const [0, 0.21, 0.42, 0.68, 1],
          ),
        ),
        child: const SizedBox.expand(),
      );
    },
  );
}
