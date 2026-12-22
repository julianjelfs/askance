import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../engine/engine.dart';
import '../../engine/landmarks.dart';
import '../../engine/sketch.dart';
import '../../engine/value_scale.dart';
import '../../model/study.dart';
import '../../state/providers.dart';
import '../../theme.dart';
import '../widgets/controls.dart';
import 'onboarding_backdrop.dart';

/// Bottom-anchored: content sits at the bottom of the screen, not centred.
///
/// Each panel is drawn over the engine doing the thing that panel describes —
/// the sketch check, then the value map, the edges and the grid — so the tour
/// is the app running rather than a picture of it.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key, this.onDone});

  /// Set when the tour is embedded — the desktop shelf plays it in the pane
  /// beside the rail — so finishing hands control back instead of popping a
  /// route that is not there.
  final VoidCallback? onDone;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

typedef _Panel = ({
  String title,
  String body,
  String cta,
  StudySettings settings,
});

/// The first panel's study: a real drawing of the portrait, with the points
/// its maker marked on both.
const kTourCheck = StudySettings(
  mode: ViewMode.photo,
  detail: 1,
  landmarks: [
    Landmark(Offset(0.4635, 0.2712), 'Hairline'),
    Landmark(Offset(0.3297, 0.4027), 'Right eye'),
    Landmark(Offset(0.4899, 0.4052), 'Left eye'),
    Landmark(Offset(0.3455, 0.4748), 'Nose'),
    Landmark(Offset(0.3901, 0.6134), 'Chin'),
    Landmark(Offset(0.7485, 0.4052), 'Left ear'),
    Landmark(Offset(0.4529, 0.7389), 'Pit of neck'),
  ],
  // Placed by its landmarks, as a drawing is in the app; only the marks
  // and the opacity count here.
  sketch: SketchOverlay(
    imageKey: kSampleSketch,
    center: Offset(0.5, 0.5),
    width: 1,
    opacity: 0.6,
    marks: [
      Offset(0.4804, 0.2621),
      Offset(0.3488, 0.4052),
      Offset(0.5053, 0.4032),
      Offset(0.3701, 0.4662),
      Offset(0.4043, 0.6089),
      Offset(0.7317, 0.3952),
      Offset(0.4562, 0.7208),
    ],
  ),
);

class _OnboardingScreenState extends ConsumerState<OnboardingScreen>
    with SingleTickerProviderStateMixin {
  int _step = 0;

  /// The first panel in the order its copy tells it: the photograph alone,
  /// then the drawing over it, then the landmarks.
  late final _check = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3000),
  );
  late final _sketchFade = CurvedAnimation(
    parent: _check,
    curve: const Interval(0.4, 0.85, curve: Curves.easeInOut),
  );
  late final _marksFade = CurvedAnimation(
    parent: _check,
    curve: const Interval(0.85, 1),
  );
  bool _checkStarted = false;

  /// Waits for everything it shows, so a slow download does not eat the
  /// photograph's moment alone.
  void _startCheck() {
    if (_checkStarted ||
        ref.watch(onboardingImageProvider).valueOrNull == null ||
        ref.watch(onboardingSketchProvider).valueOrNull == null ||
        ref.watch(shaderProvider).valueOrNull == null) {
      return;
    }
    _checkStarted = true;
    final still = MediaQuery.disableAnimationsOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      still ? _check.value = 1 : _check.forward();
    });
  }

  @override
  void dispose() {
    _sketchFade.dispose();
    _marksFade.dispose();
    _check.dispose();
    super.dispose();
  }

  /// The backdrop crossfade, in three acts. [_below] is the pass on screen.
  /// A step change mounts a second backdrop over it, invisible until its own
  /// pass has rendered ([_incomingSettled]), then fades it in. Once faded,
  /// [_below] adopts the same settings and the overlay is dropped only when
  /// the lower pass has caught up — so nothing ever cuts back.
  late StudySettings _below = _panels[0].settings;
  StudySettings? _incoming;
  bool _incomingSettled = false;
  bool _awaitingBelow = false;

  static const _panels = <_Panel>[
    (
      title: 'Draw first. Then check.',
      body:
          'Draw from the photograph by eye. Then bring your sketch in and '
          'mark the same few landmarks on both. Askance lines the two up '
          'and tells you which are out, and by how much.',
      cta: 'Next',
      settings: kTourCheck,
    ),
    (
      title: 'Value before colour.',
      body:
          'Askance flattens a photograph into a handful of values, so you can '
          'see the shapes light actually makes. The steps are spaced the way '
          'the eye reads them, not the way a camera measures them — so they '
          'line up with the value scale on your desk.',
      cta: 'Next',
      settings: StudySettings(steps: 3, detail: 0.45),
    ),
    (
      title: 'Look askance.',
      body:
          'Hold the image to peek at the photo. Strip it back to edges, '
          'then block the values in, darkest first.',
      cta: 'Next',
      settings: StudySettings(
        steps: 4,
        detail: 0.45,
        mode: ViewMode.skeleton,
        skeletonFill: 2,
      ),
    ),
    (
      title: 'Spark your creativity.',
      body:
          'Random mode repaints the study in arbitrary colours of exactly the '
          'right values. Deal palette after palette — the picture holds '
          'together every time, because coherence lives in the values, not '
          'the colours. When one sparks something, paint it.',
      cta: 'Next',
      settings: StudySettings(
        steps: 5,
        detail: 0.45,
        mode: ViewMode.random,
        randomSeed: 7,
      ),
    ),
    (
      title: 'Grid when you want it.',
      body:
          'Halve the picture, then halve again, with the diagonals if you '
          'want them — then get it out of the way with a single tap.',
      cta: 'Start a study',
      settings: StudySettings(
        steps: 3,
        detail: 0.45,
        scale: ValueScale.warm,
        grid: GridMode.diagonals,
        gridLevel: 2,
      ),
    ),
  ];

  static const _fade = Duration(milliseconds: 320);

  void _finish() {
    ref.read(onboardingSeenProvider.notifier).markSeen();
    final onDone = widget.onDone;
    if (onDone != null) {
      onDone();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _next() {
    if (_step >= _panels.length - 1) {
      _finish();
      return;
    }
    setState(() {
      _step += 1;
      final settings = _panels[_step].settings;
      if (settings != _below) {
        _incoming = settings;
        _incomingSettled = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final panel = _panels[_step];
    _startCheck();

    // The whole pane arrives on a fade — it appears inside the desktop
    // shelf as much as it owns a phone screen, and popping into existence
    // reads wrong in a pane.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      // Quicker than the content's slide, so the arrival is watched rather
      // than finished behind the fade.
      duration: const Duration(milliseconds: 200),
      curve: AskanceMotion.slide,
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, child: child!),
      child: ColoredBox(
        color: AskanceColors.graphite,
        child: Stack(
          fit: StackFit.expand,
          children: [
            OnboardingBackdrop(
              key: const ValueKey('backdrop-below'),
              settings: _below,
              sketchFade: _sketchFade,
              onSettled: (settings) {
                if (_awaitingBelow && settings == _below) {
                  setState(() {
                    _incoming = null;
                    _incomingSettled = false;
                    _awaitingBelow = false;
                  });
                }
              },
            ),
            if (_incoming case final incoming?)
              AnimatedOpacity(
                opacity: _incomingSettled ? 1 : 0,
                duration: _fade,
                curve: AskanceMotion.slide,
                onEnd: () {
                  if (_incomingSettled && _incoming != null) {
                    setState(() {
                      _below = _incoming!;
                      _awaitingBelow = true;
                    });
                  }
                },
                child: OnboardingBackdrop(
                  key: const ValueKey('backdrop-incoming'),
                  settings: incoming,
                  onSettled: (settings) {
                    if (settings == _incoming) {
                      setState(() => _incomingSettled = true);
                    }
                  },
                ),
              ),
            OnboardingScrim(light: panel.settings.sketch != null),
            for (final (i, p) in _panels.indexed)
              if (p.settings.landmarks.isNotEmpty)
                IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: i == _step ? 1 : 0,
                    duration: _fade,
                    curve: AskanceMotion.slide,
                    child: FadeTransition(
                      opacity: _marksFade,
                      child: OnboardingLandmarks(settings: p.settings),
                    ),
                  ),
                ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, viewport) => Align(
                  // Full width in the hand; capped and held to the left on a
                  // desk, where rules and a call to action stretched across
                  // the whole pane read wrong.
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1000),
                    // The copy crosses the whole pane, once, from the right
                    // edge to its resting place; steps change with the
                    // quieter fade below.
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 1, end: 0),
                      duration: const Duration(milliseconds: 550),
                      curve: AskanceMotion.slide,
                      builder: (context, t, child) => Transform.translate(
                        offset: Offset(t * viewport.maxWidth, 0),
                        child: child!,
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 18 * s),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: 46 * s,
                              child: Row(
                                children: [
                                  const Spacer(),
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: _finish,
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(
                                        vertical: 12 * s,
                                      ),
                                      child: Text(
                                        'Skip',
                                        style: AskanceText.label(
                                          15,
                                          color: const Color(0xB3F3F1EC),
                                        ).by(s),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Takes the room left over and pins the copy to the bottom
                            // of it, scrolling only if a short screen leaves too little.
                            Expanded(
                              child: SingleChildScrollView(
                                reverse: true,
                                // A quick, quiet crossfade between panels.
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 180),
                                  switchInCurve: AskanceMotion.slide,
                                  switchOutCurve: AskanceMotion.slide,
                                  layoutBuilder: (current, previous) => Stack(
                                    alignment: Alignment.bottomLeft,
                                    children: [...previous, ?current],
                                  ),
                                  child: Column(
                                    key: ValueKey(_step),
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 44 * s,
                                        height: kRule,
                                        color: AskanceColors.accent,
                                      ),
                                      SizedBox(height: 18 * s),
                                      Text(
                                        panel.title,
                                        style: AskanceText.display(
                                          36,
                                          color: AskanceColors.gesso,
                                        ).by(s),
                                      ),
                                      SizedBox(height: 16 * s),
                                      ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxWidth: 250 * s,
                                        ),
                                        child: Text(
                                          panel.body,
                                          style: AskanceText.body(
                                            14,
                                            color: const Color(0xB3F3F2F2),
                                          ).by(s),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(height: 28 * s),
                            Row(
                              children: [
                                for (var i = 0; i < _panels.length; i++) ...[
                                  Expanded(
                                    child: AnimatedContainer(
                                      duration: AskanceMotion.chromeFade,
                                      curve: AskanceMotion.slide,
                                      height: kRule,
                                      color: i <= _step
                                          ? AskanceColors.accent
                                          : const Color(0x40F3F2F2),
                                    ),
                                  ),
                                  if (i < _panels.length - 1)
                                    SizedBox(width: 8 * s),
                                ],
                              ],
                            ),
                            SizedBox(height: 18 * s),
                            // The fill is the same red either side, so only the label
                            // reads as changing.
                            ActionButton(
                              label: panel.cta,
                              trailing: '→',
                              height: 56,
                              onPressed: _next,
                            ),
                            SizedBox(height: 18 * s),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
