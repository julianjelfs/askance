import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../engine/blur_pass.dart';
import '../../engine/deferred_disposer.dart';
import '../../engine/engine.dart';
import '../../engine/lines.dart';
import '../../engine/value_painter.dart';
import '../../model/study.dart';
import '../../state/providers.dart';
import '../../theme.dart';
import '../canvas/points_compare.dart';

/// The photograph the tour runs on, which the empty shelf also offers as a
/// study to try.
const kSamplePortrait = 'assets/onboarding-portrait.jpg';

/// The photograph the onboarding panels are drawn over, decoded once.
final onboardingImageProvider = FutureProvider<ui.Image?>((ref) async {
  try {
    final data = await rootBundle.load(kSamplePortrait);
    final image = await decodeImage(data.buffer.asUint8List());
    ref.onDispose(image.dispose);
    return image;
  } catch (e) {
    // Onboarding without a backdrop is still perfectly readable.
    return null;
  }
});

/// Runs the real engine behind the onboarding copy, so each panel shows the
/// thing it is describing rather than illustrating it.
///
/// Held behind a scrim that goes to solid ink at the bottom, where the title,
/// body and call to action sit.
class OnboardingBackdrop extends ConsumerStatefulWidget {
  const OnboardingBackdrop({super.key, required this.settings, this.onSettled});

  final StudySettings settings;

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
            );
          },
        );
      },
    );
  }
}

/// The landmarks in [settings], placed where [OnboardingBackdrop] draws the
/// photograph. Its own layer so it can lie over the scrim: under it, the
/// marks are too dim to make out.
class OnboardingLandmarks extends ConsumerWidget {
  const OnboardingLandmarks({super.key, required this.settings});

  final StudySettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = ref.watch(onboardingImageProvider).valueOrNull;
    if (image == null) return const SizedBox.expand();
    final source = Size(image.width.toDouble(), image.height.toDouble());
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return CustomPaint(
          size: Size.infinite,
          painter: _LandmarksPainter(
            settings: settings,
            picture: coveringView(
              const ViewTransform(),
              source,
              size,
            ).destination(source, size),
            scale: DesignScale.of(context),
          ),
        );
      },
    );
  }
}

/// The landmarks as the sketch check shows them: a ring where each was
/// drawn, and an arrow to where it belongs for any that is out. The drawing
/// is taken to lie exactly over the photograph.
class _LandmarksPainter extends CustomPainter {
  _LandmarksPainter({
    required this.settings,
    required this.picture,
    required this.scale,
  });

  final StudySettings settings;

  /// Where the whole photograph is drawn.
  final Rect picture;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final marks = settings.sketch?.marks ?? const <Offset?>[];
    for (final (i, landmark) in settings.landmarks.indexed) {
      final mark = i < marks.length ? marks[i] : null;
      if (mark == null) continue;
      final drawn = lineToScreen(mark, settings.crop, picture);
      if (mark != landmark.at) {
        final belongs = lineToScreen(landmark.at, settings.crop, picture);
        paintPointArrow(canvas, drawn, belongs, scale);
      }
      paintPointRing(canvas, drawn, scale);
      paintPointLabel(canvas, drawn, landmark.name ?? '${i + 1}', scale);
    }
  }

  @override
  bool shouldRepaint(_LandmarksPainter old) =>
      old.settings != settings || old.picture != picture || old.scale != scale;
}

/// Darkens the backdrop into the ink ground the copy needs to sit on.
class OnboardingScrim extends StatelessWidget {
  const OnboardingScrim({super.key});

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0x591C1B1A),
          Color(0xCC1C1B1A),
          AskanceColors.graphite,
          AskanceColors.graphite,
        ],
        stops: [0, 0.42, 0.68, 1],
      ),
    ),
    child: SizedBox.expand(),
  );
}
