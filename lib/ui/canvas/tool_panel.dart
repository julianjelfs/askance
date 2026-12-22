import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../engine/blocks.dart';
import '../../engine/crop.dart';
import '../../engine/engine.dart';
import '../../engine/families.dart';
import '../../engine/landmarks.dart' show kMaxLandmarks;
import '../../engine/value_scale.dart';
import '../../model/study.dart';
import '../../state/canvas_session.dart';
import '../../state/providers.dart';
import '../../state/sketch_link.dart';
import '../../theme.dart';
import '../paste/paste_image.dart';
import '../pick_image.dart';
import '../sketch_link/sketch_link_dialog.dart';
import '../widgets/controls.dart';

/// What the next tap does while marking points, for the panel and for the
/// bar floating over the picture on the phone.
String pointsPrompt(CanvasSession session) {
  final count = session.settings.landmarks.length;
  if (count == 0) {
    return 'Tap a point on the picture you can find on the sketch: the top '
        'of the head, the chin, the corner of an eye.';
  }
  if (session.nextMark case final i?) {
    return 'Tap point ${i + 1} on the sketch.';
  }
  if (count >= kMaxLandmarks) {
    return 'That is as many points as a study holds.';
  }
  if (count < 3) return 'Tap point ${count + 1} on the picture.';
  return 'Add another point on the picture, or press Done.';
}

/// The control groups. Shared verbatim between the phone's tool panel and the
/// desktop rail — only the surrounding chrome differs.

/// The Munsell value a band is painted at: L* / 10, which is what an artist's
/// printed value scale is numbered in.
String munsellLabel(StudySettings settings, int band) {
  final lstar = bandCentreLstar(
    band,
    settings.steps,
    settings.bias,
    split: settings.split,
  );
  return 'V${(lstar / 10).round()}';
}

/// A name and, flush right, its readout.
class ControlLabelRow extends StatelessWidget {
  const ControlLabelRow({super.key, required this.label, this.value});

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: 8 * s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          // Gives way to the readout rather than overflowing the panel.
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AskanceText.label(14.5).by(s),
            ),
          ),
          if (value != null)
            Text(value!, style: AskanceText.number(13.5).by(s)),
        ],
      ),
    );
  }
}

/// Two quiet words under either end of a slider, saying what the ends mean.
class SliderEnds extends StatelessWidget {
  const SliderEnds(this.start, this.end, {super.key});

  final String start;
  final String end;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final style = AskanceText.caption(12).by(s);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(child: Text(start, style: style)),
        const SizedBox(width: 12),
        Flexible(
          child: Text(end, textAlign: TextAlign.end, style: style),
        ),
      ],
    );
  }
}

/// Values and detail together, as six quick picks. Each is drawn as the
/// ramp it would paint, so the choice is made by looking rather than by
/// number. Picks nothing once either has been set by hand; nothing else
/// depends on it.
class StageControl extends StatelessWidget {
  const StageControl({super.key, required this.session, this.height = 44});
  final CanvasSession session;
  final double height;

  static String readout(StudySettings settings) => switch (settings.stage) {
    final stage? => '${stage + 1} of ${StudySettings.stages.length}',
    null => 'By hand',
  };

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final current = session.settings.stage;
    final scale = session.settings.scale;
    return Row(
      children: [
        for (var i = 0; i < StudySettings.stages.length; i++) ...[
          if (i > 0) SizedBox(width: 6 * s),
          Expanded(
            child: Semantics(
              button: true,
              selected: current == i,
              label: 'Stage ${i + 1}, ${StudySettings.stages[i].steps} values',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => session.setStage(i),
                child: Container(
                  height: height * s,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9 * s),
                    boxShadow: current == i
                        ? [
                            BoxShadow(
                              color: AskanceColors.gesso,
                              spreadRadius: 2 * s,
                            ),
                            BoxShadow(
                              color: AskanceColors.accent,
                              spreadRadius: 4 * s,
                            ),
                          ]
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9 * s),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      // Lightest at the top, as a value scale stands.
                      children: [
                        for (final colour
                            in scale
                                .ramp(StudySettings.stages[i].steps)
                                .reversed)
                          Expanded(child: ColoredBox(color: colour)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class ValuesControl extends StatelessWidget {
  const ValuesControl({super.key, required this.session});
  final CanvasSession session;

  @override
  Widget build(BuildContext context) => RuleStepper(
    value: session.settings.steps,
    min: StudySettings.minSteps,
    max: StudySettings.maxSteps,
    onChanged: session.setSteps,
  );
}

/// Slides every threshold together, so a borderline passage can be pushed to
/// one side of a boundary or the other.
class BiasControl extends StatelessWidget {
  const BiasControl({super.key, required this.session});
  final CanvasSession session;

  static String readout(double bias) {
    final steps = (bias / StudySettings.maxBias * 50).round();
    return steps == 0 ? '0' : (steps > 0 ? '+$steps' : '$steps');
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      RuleSlider(
        // Nothing in the middle, and equal room either side of it.
        origin: 0.5,
        shaded: true,
        value: session.settings.bias / (StudySettings.maxBias * 2) + 0.5,
        onChanged: (v) =>
            session.setBias((v - 0.5) * StudySettings.maxBias * 2),
      ),
      // A positive bias lifts every pixel's lightness before it is banded.
      const SliderEnds('Darker', 'Lighter'),
    ],
  );
}

/// Spreads the steps apart or squeezes them together about the middle.
class ContrastControl extends StatelessWidget {
  const ContrastControl({super.key, required this.session});
  final CanvasSession session;

  static String readout(double contrast) {
    final n = (contrast * 50).round();
    return n == 0 ? '0' : (n > 0 ? '+$n' : '$n');
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      RuleSlider(
        origin: 0.5,
        value: session.settings.contrast / 2 + 0.5,
        onChanged: (v) => session.setContrast(v * 2 - 1),
      ),
      const SliderEnds('Flatter', 'Punchier'),
    ],
  );
}

/// Softens the border between neighbouring values on the value map.
class SoftnessControl extends StatelessWidget {
  const SoftnessControl({super.key, required this.session});
  final CanvasSession session;

  static String readout(double softness) => '${(softness * 100).round()}';

  /// BLOCK cuts its flat shapes before the values are painted, so there is
  /// no tone left between them to blend.
  static bool applies(StudySettings settings) =>
      settings.smoothing != Smoothing.block;

  @override
  Widget build(BuildContext context) {
    final enabled = applies(session.settings);
    return IgnorePointer(
      ignoring: !enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.35,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RuleSlider(
              value: session.settings.softness,
              onChanged: session.setSoftness,
            ),
            const SliderEnds('Hard', 'Blended'),
          ],
        ),
      ),
    );
  }
}

class DetailControl extends StatelessWidget {
  const DetailControl({super.key, required this.session});
  final CanvasSession session;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      RuleSlider(value: session.settings.detail, onChanged: session.setDetail),
      const SliderEnds('Squint', 'Look closely'),
    ],
  );
}

/// Whether the detail is locked against the zoom. Unticked, the blur lives
/// in screen space and zooming in resolves finer shapes; ticked, the
/// simplification holds still against the photograph and zooming only
/// magnifies it.
class LockDetailControl extends StatelessWidget {
  const LockDetailControl({super.key, required this.session});
  final CanvasSession session;

  @override
  Widget build(BuildContext context) => RuleCheckbox(
    label: 'Keep the detail fixed when zooming',
    value: session.settings.lockDetail,
    onChanged: session.setLockDetail,
  );
}

/// Which way the photograph is simplified before it is quantised, each choice
/// drawn as the kind of edge it leaves.
class SmoothingControl extends StatelessWidget {
  const SmoothingControl({super.key, required this.session, this.height = 60});
  final CanvasSession session;
  final double height;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    return Row(
      children: [
        for (final smoothing in Smoothing.values) ...[
          if (smoothing.index > 0) SizedBox(width: 8 * s),
          Expanded(
            child: _Tile(
              selected: session.settings.smoothing == smoothing,
              onTap: () => session.setSmoothing(smoothing),
              height: height,
              label: smoothing.label,
              icon: (colour) => CustomPaint(
                size: Size(30 * s, 18 * s),
                painter: _EdgePainter(smoothing, colour),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// A choice drawn as a small card: selected, it turns graphite.
class _Tile extends StatelessWidget {
  const _Tile({
    required this.selected,
    required this.onTap,
    required this.height,
    required this.label,
    required this.icon,
  });

  final bool selected;
  final VoidCallback onTap;
  final double height;
  final String label;
  final Widget Function(Color) icon;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final ink = selected ? AskanceColors.gesso : AskanceColors.graphite;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: AskanceMotion.chromeFade,
          height: height * s,
          decoration: BoxDecoration(
            color: selected ? AskanceColors.graphite : AskanceColors.paper,
            borderRadius: BorderRadius.circular(12 * s),
            border: selected
                ? null
                : Border.all(color: AskanceColors.rule, width: kRule),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              icon(ink),
              SizedBox(height: 4 * s),
              Text(label, style: AskanceText.control(13, color: ink).by(s)),
            ],
          ),
        ),
      ),
    );
  }
}

class _EdgePainter extends CustomPainter {
  _EdgePainter(this.smoothing, this.colour);
  final Smoothing smoothing;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / 30, h = size.height / 20;
    Offset p(double x, double y) => Offset(x * w, y * h);
    final path = switch (smoothing) {
      Smoothing.gaussian =>
        Path()
          ..moveTo(p(3, 17).dx, p(3, 17).dy)
          ..cubicTo(5 * w, 4 * h, 13 * w, 2 * h, 17 * w, 7 * h)
          ..cubicTo(21 * w, 12 * h, 26 * w, 9 * h, 27 * w, 17 * h)
          ..close(),
      Smoothing.kuwahara =>
        Path()..addPolygon([
          p(3, 17), p(5, 11), p(8, 12), p(10, 5), p(14, 7), p(17, 5), //
          p(19, 9), p(23, 8), p(24, 12), p(27, 17),
        ], true),
      Smoothing.block =>
        Path()..addPolygon([p(3, 17), p(9, 4), p(18, 6), p(27, 17)], true),
    };
    canvas.drawPath(path, Paint()..color = colour);
  }

  @override
  bool shouldRepaint(covariant _EdgePainter old) =>
      old.smoothing != smoothing || old.colour != colour;
}

class ScaleControl extends StatelessWidget {
  const ScaleControl({super.key, required this.session});
  final CanvasSession session;

  /// The strip shows the tint each hue actually produces — the mid band of
  /// its own three-step ramp — not a saturated spectrum. A rainbow would
  /// promise colours the scale never paints; vivid is RANDOM's job.
  static final List<Color> _stripTints = [
    for (var h = 0; h <= 360; h += 15)
      ValueScale.tinted(h.toDouble()).ramp(3)[1],
  ];

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final selected = session.settings.scale;
    final radius = BorderRadius.circular(8 * s);
    final ring = [
      BoxShadow(color: AskanceColors.gesso, spreadRadius: 2 * s),
      BoxShadow(color: AskanceColors.graphite, spreadRadius: 3.5 * s),
    ];
    return SizedBox(
      height: 34 * s,
      child: Row(
        // Without this a swatch sizes to its bands, which have no height of
        // their own, and collapses to a hairline.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Grey is not a hue, it is the absence of one, so it gets its own
          // cell rather than a point on the strip.
          Semantics(
            button: true,
            selected: selected.hue == null,
            label: 'Neutral grey',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => session.setScale(ValueScale.grey),
              child: Container(
                width: 52 * s,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  boxShadow: selected.hue == null ? ring : null,
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final band in ValueScale.grey.swatchBands)
                        Expanded(child: ColoredBox(color: band)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SizedBox(width: 10 * s),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                void report(Offset local) => session.setScale(
                  ValueScale.tinted((local.dx / width).clamp(0.0, 1.0) * 360),
                );
                final hue = selected.hue;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => report(d.localPosition),
                  onHorizontalDragStart: (d) => report(d.localPosition),
                  onHorizontalDragUpdate: (d) => report(d.localPosition),
                  child: Stack(
                    clipBehavior: Clip.none,
                    fit: StackFit.expand,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: radius,
                          gradient: LinearGradient(colors: _stripTints),
                        ),
                      ),
                      if (hue != null)
                        // A ring around the chosen hue, the slider thumb's
                        // shape standing on the strip.
                        Positioned(
                          left: (hue / 360 * width - 11 * s).clamp(
                            -4 * s,
                            width - 18 * s,
                          ),
                          top: -3 * s,
                          bottom: -3 * s,
                          width: 22 * s,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8 * s),
                              border: Border.all(
                                color: AskanceColors.paper,
                                width: 3 * s,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x40000000),
                                  blurRadius: 3,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Every colour the picture is painted in, each on its own: the palette to
/// mix, easier to judge in isolation than scattered across the image, and
/// numbered in the Munsell values a printed value scale uses. Tap a colour to
/// see only where it falls; tap it again to see them all. Shown in the modes
/// where the picture is nothing but these colours.
///
/// A column of chips, lightest at the top, for the side of a large picture.
class PaletteSwatch extends StatelessWidget {
  const PaletteSwatch({
    super.key,
    required this.session,
    required this.chipHeight,
  });

  final CanvasSession session;

  /// Before the design scale. Each chip takes the full width it is given.
  final double chipHeight;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final palette = session.settings.palette;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Lightest at the top, as a value scale stands.
        for (var band = palette.length - 1; band >= 0; band--) ...[
          if (band < palette.length - 1) SizedBox(height: 8 * s),
          _PaletteChip(
            session: session,
            band: band,
            child: Container(
              height: chipHeight * s,
              alignment: Alignment.bottomRight,
              padding: EdgeInsets.fromLTRB(6 * s, 4 * s, 8 * s, 6 * s),
              decoration: BoxDecoration(
                color: palette[band],
                borderRadius: BorderRadius.circular(12 * s),
                border: Border.all(
                  color: session.isolatedBand == band
                      ? AskanceColors.accent
                      : const Color(0x1A000000),
                  width: session.isolatedBand == band ? 3 * s : kRule,
                ),
              ),
              child: Text(
                munsellLabel(session.settings, band),
                style: AskanceText.number(
                  13,
                  color: _onColour(palette[band]),
                ).by(s),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The same palette as a row of pills under the picture, lightest first.
class PaletteChips extends StatelessWidget {
  const PaletteChips({super.key, required this.session});

  final CanvasSession session;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final palette = session.settings.palette;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 6 * s,
      runSpacing: 6 * s,
      children: [
        for (var band = palette.length - 1; band >= 0; band--)
          _PaletteChip(
            session: session,
            band: band,
            child: Container(
              height: 30 * s,
              padding: EdgeInsets.fromLTRB(4 * s, 0, 11 * s, 0),
              decoration: BoxDecoration(
                color: AskanceColors.graphiteRaised,
                borderRadius: BorderRadius.circular(15 * s),
                border: session.isolatedBand == band
                    ? Border.all(color: AskanceColors.accent, width: 2 * s)
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 22 * s,
                    height: 22 * s,
                    decoration: BoxDecoration(
                      color: palette[band],
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0x33FFFFFF),
                        width: kRule,
                      ),
                    ),
                  ),
                  SizedBox(width: 7 * s),
                  Text(
                    munsellLabel(session.settings, band),
                    style: AskanceText.number(
                      12.5,
                      color: AskanceColors.gesso,
                    ).by(s),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _PaletteChip extends StatelessWidget {
  const _PaletteChip({
    required this.session,
    required this.band,
    required this.child,
  });

  final CanvasSession session;
  final int band;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: session.isolatedBand == band,
    label: 'Show ${munsellLabel(session.settings, band)} alone',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => session.toggleIsolatedBand(band),
      child: child,
    ),
  );
}

/// Graphite or gesso, whichever reads on [colour].
Color _onColour(Color colour) => colour.computeLuminance() > 0.25
    ? AskanceColors.graphite
    : AskanceColors.gesso;

/// How PHOTO shows the photograph: colour or black and white, brightness and
/// contrast. Shared by the phone's tone panel and the desktop rail.
/// PHOTO: the photograph in colour or black and white.
class ToneControl extends StatelessWidget {
  const ToneControl({super.key, required this.session});
  final CanvasSession session;

  @override
  Widget build(BuildContext context) {
    final tone = session.settings.tone;
    return SegmentedControl<bool>(
      values: const [false, true],
      selected: tone.mono,
      labelOf: (v) => v ? 'Black & white' : 'Colour',
      onChanged: (v) => session.setTone(tone.copyWith(mono: v)),
    );
  }
}

/// The picture's qualities: how much detail it keeps, and its brightness
/// and contrast, and a turn upside down to see it afresh. Every view shows the picture through them, PHOTO included,
/// and the values are cut from it.
class PictureControl extends StatelessWidget {
  const PictureControl({super.key, required this.session});
  final CanvasSession session;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final settings = session.settings;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ControlLabelRow(
          label: 'Detail',
          value: '${(settings.detail * 100).round()}',
        ),
        DetailControl(session: session),
        SizedBox(height: 6 * s),
        LockDetailControl(session: session),
        SizedBox(height: 14 * s),
        ControlLabelRow(
          label: 'Brightness',
          value: BiasControl.readout(settings.bias),
        ),
        BiasControl(session: session),
        SizedBox(height: 10 * s),
        ControlLabelRow(
          label: 'Contrast',
          value: ContrastControl.readout(settings.contrast),
        ),
        ContrastControl(session: session),
        if (settings.mode == ViewMode.value) ...[
          SizedBox(height: 10 * s),
          ControlLabelRow(
            label: 'Blend',
            value: SoftnessControl.readout(settings.softness),
          ),
          SoftnessControl(session: session),
        ],
        SizedBox(height: 14 * s),
        FlipControl(session: session),
      ],
    );
  }
}

/// Turns the picture upside down, as a painter turns the paper, so its shapes
/// and proportions can be seen without knowing what they are.
class FlipControl extends StatelessWidget {
  const FlipControl({super.key, required this.session});
  final CanvasSession session;

  @override
  Widget build(BuildContext context) => RuleCheckbox(
    label: 'Turn upside down',
    value: session.flipped,
    onChanged: session.setFlipped,
  );
}

/// EDGES only: how many values, darkest first, are blocked in under the
/// lines.
class FillControl extends StatelessWidget {
  const FillControl({super.key, required this.session});
  final CanvasSession session;

  @override
  Widget build(BuildContext context) => SegmentedControl<int>(
    values: [for (var i = 0; i <= session.settings.steps; i++) i],
    selected: session.settings.skeletonFill.clamp(0, session.settings.steps),
    labelOf: (v) => v == 0 ? 'Lines' : '$v',
    onChanged: session.setSkeletonFill,
  );
}

class GridControl extends StatelessWidget {
  const GridControl({super.key, required this.session});
  final CanvasSession session;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final on = session.settings.grid != GridMode.off;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedControl<GridMode>(
          values: GridMode.values,
          selected: session.settings.grid,
          labelOf: (v) => v.label,
          onChanged: session.setGrid,
        ),
        SizedBox(height: 8 * s),
        // Each level halves every cell both ways, so the choice is how many
        // cells across at 1×: 2, 4, 8 or 16 — never a count that leaves a
        // partial cell at one edge. Zooming in halves further by itself.
        Opacity(
          opacity: on ? 1 : 0.45,
          child: SegmentedControl<int>(
            values: [
              for (
                var level = StudySettings.minGridLevel;
                level <= StudySettings.maxGridLevel;
                level++
              )
                level,
            ],
            selected: session.settings.gridLevel,
            labelOf: (level) {
              final n = StudySettings.divisionsAt(level);
              return '$n × $n';
            },
            onChanged: session.setGridLevel,
          ),
        ),
      ],
    );
  }
}

/// Drawing guides over the picture: straight lines, boxes that say
/// their proportions, and polygons. Desktop only: see [CanvasSurface.editLines].
class GuidesControl extends StatelessWidget {
  const GuidesControl({super.key, required this.session});
  final CanvasSession session;

  @override
  Widget build(BuildContext context) {
    final drawing = session.drawingLines;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedControl<GuideShape>(
          values: GuideShape.values,
          selected: session.guideShape,
          labelOf: (shape) => shape.label,
          // Picking a shape is asking to draw it.
          onChanged: (shape) => session
            ..setGuideShape(shape)
            ..setDrawingLines(true),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: ActionButton(
                label: drawing ? 'Done' : 'Draw',
                solid: drawing,
                height: 38,
                fontSize: 13.5,
                centred: true,
                onPressed: () => session.setDrawingLines(!drawing),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ActionButton(
                label: 'Clear all',
                solid: false,
                height: 38,
                fontSize: 13.5,
                centred: true,
                enabled: session.hasGuides || session.draftPolygon.isNotEmpty,
                onPressed: session.clearGuides,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(switch ((drawing, session.guideShape)) {
          (true, GuideShape.line) =>
            'Drag to draw a line. Drag an end to change it, or the line '
                'to move it. Hold Shift to keep it level, plumb or at 15° '
                'steps. Click a line, then press Delete to remove it.',
          (true, GuideShape.box) =>
            'Drag to draw a box. Drag a corner to resize it, or a side to '
                'move it. Hold Shift to keep it square. Click a box, then '
                'press Delete to remove it.',
          (true, GuideShape.polygon) =>
            'Click each corner in turn, then the first again to close it. '
                'Backspace takes back the last corner. Drag a corner to '
                'change it, or a side to move it. Double click a corner to '
                'remove it, or a side to add a corner in its middle. Hold '
                'Shift to keep a side level, plumb or at 15° steps. Click a '
                'side, then press Delete to remove the polygon.',
          (false, _) =>
            'Lines, boxes and polygons over the picture, saved and exported with '
                'the study. Each box is labelled width to height.',
        }, style: AskanceText.caption(12.5)),
        if (session.hasGuides) ...[
          const SizedBox(height: 8),
          HidePictureControl(session: session),
        ],
      ],
    );
  }
}

/// Leaves only the guides showing. For a study that has some: see
/// [CanvasSession.pictureHidden].
class HidePictureControl extends StatelessWidget {
  const HidePictureControl({super.key, required this.session});
  final CanvasSession session;

  @override
  Widget build(BuildContext context) => RuleCheckbox(
    label: 'Hide the picture, show only guides',
    value: session.pictureHidden,
    onChanged: session.setPictureHidden,
  );
}

/// A photograph of the drawing made from the study, laid over the picture
/// and faded against it, so its key points can be checked against the
/// reference. Moved, turned and scaled into place by hand, nothing more.
class SketchControl extends ConsumerStatefulWidget {
  const SketchControl({super.key, required this.session});
  final CanvasSession session;

  @override
  ConsumerState<SketchControl> createState() => _SketchControlState();
}

class _SketchControlState extends ConsumerState<SketchControl> {
  bool _busy = false;
  bool _failed = false;

  /// Why the last paste laid nothing down: no picture on the clipboard, or
  /// the browser refused.
  String? _pasteProblem;

  /// Whether the proportions are spelled out point by point, not only
  /// summed up in a line.
  bool _showReport = false;

  /// A mouse and a keyboard, where the wheel scales and shift turns.
  static bool get _pointer => !canTakePhoto;

  Future<void> _add({required bool fromCamera}) async {
    if (_busy) return;
    final picked = fromCamera ? await takePhoto() : await pickFromLibrary();
    if (picked == null || !mounted) return;
    await _lay(picked.bytes, extension: picked.extension, lookForPage: true);
  }

  /// A drawing copied from a drawing app, such as a Procreate canvas, laid
  /// over the picture without passing through the camera roll. The read
  /// starts inside the tap, as Safari requires: see [readClipboardImage].
  Future<void> _paste() async {
    if (_busy) return;
    final pasted = await readClipboardImage();
    if (!mounted) return;
    final bytes = pasted.bytes;
    if (bytes == null) {
      setState(() => _pasteProblem = pasted.message);
      return;
    }
    await _lay(bytes, extension: pasted.extension, lookForPage: false);
  }

  Future<void> _lay(
    Uint8List bytes, {
    required String extension,
    required bool lookForPage,
  }) async {
    setState(() {
      _busy = true;
      _failed = false;
      _pasteProblem = null;
    });
    var failed = false;
    try {
      await ref
          .read(studiesProvider.notifier)
          .addSketch(
            widget.session,
            bytes,
            extension: extension,
            lookForPage: lookForPage,
          );
    } on Exception {
      // Most likely a format this platform cannot decode, a browser handed
      // an iPhone's HEIC.
      failed = true;
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _failed = failed;
      });
    }
  }

  Future<void> _straighten(bool straighten) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(studiesProvider.notifier)
          .straightenSketch(widget.session, straighten);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final session = widget.session;
    final sketch = session.settings.sketch;
    final link = ref.watch(sketchLinkProvider);
    // A phone sends the photo to a laptop, not to itself.
    final fromPhone = !canTakePhoto;
    final phoneConnected = fromPhone && link.connected;
    void sendFromPhone() => showSketchLinkDialog(context, link);

    Widget button(
      String label,
      VoidCallback onPressed, {
      bool solid = false,
      bool enabled = true,
    }) => ActionButton(
      label: label,
      solid: solid,
      height: 38,
      fontSize: 13.5,
      centred: true,
      enabled: enabled && !_busy,
      onPressed: onPressed,
    );

    Widget row(List<Widget> buttons) => Row(
      children: [
        for (var i = 0; i < buttons.length; i++) ...[
          if (i > 0) SizedBox(width: 8 * s),
          Expanded(child: buttons[i]),
        ],
      ],
    );

    final failure = _failed || link.photoFailed
        ? 'That photo could not be opened here. Try a JPEG or PNG.'
        : _pasteProblem;

    /// The connected phone: what it is doing, and the way to let it go.
    Widget phone({required bool hasSketch}) => Padding(
      padding: EdgeInsets.only(top: 12 * s),
      child: Row(
        children: [
          Expanded(
            child: Text(
              link.stage == SketchLinkStage.receiving
                  ? 'Receiving from your phone… '
                        '${(link.fraction * 100).round()}%'
                  : hasSketch
                  ? 'Your phone is connected. Take another photo there to '
                        'replace this one.'
                  : 'Your phone is connected. Take the photo there.',
              style: AskanceText.caption(12.5).by(s),
            ),
          ),
          SizedBox(width: 8 * s),
          ActionButton(
            label: 'Disconnect',
            solid: false,
            height: 32,
            fontSize: 12.5,
            onPressed: link.close,
          ),
        ],
      ),
    );

    if (sketch == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (phoneConnected)
            phone(hasSketch: false)
          else ...[
            if (fromPhone) ...[
              // Stacked: side by side, the rail cuts the labels short.
              button('Send from your phone', sendFromPhone, solid: true),
              SizedBox(height: 8 * s),
              button('Choose a file', () => _add(fromCamera: false)),
            ] else
              row([
                button(
                  'Take a photo',
                  () => _add(fromCamera: true),
                  solid: true,
                ),
                button('Choose a photo', () => _add(fromCamera: false)),
              ]),
            // Its own row: a third button beside those two cuts their
            // labels short on a phone.
            if (canPasteImage) ...[
              SizedBox(height: 8 * s),
              button('Paste', _paste),
            ],
            SizedBox(height: 8 * s),
            Text(
              failure ??
                  'Photograph the sketch you are making from this study, '
                      'lay it over the picture, and fade between the two to '
                      'check where it has drifted. Shot on a darker surface, '
                      'the page is straightened and cropped for you.',
              style: AskanceText.caption(12.5).by(s),
            ),
          ],
        ],
      );
    }

    final aligning = session.aligningSketch;
    final marking = session.markingPoints;
    final landmarks = session.settings.landmarks;
    final fit = session.landmarkFit;
    final marked = [
      for (var i = 0; i < landmarks.length; i++)
        if (session.isMarked(i)) i,
    ].length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ControlLabelRow(
          label: 'Opacity',
          value: '${(sketch.opacity * 100).round()}%',
        ),
        RuleSlider(value: sketch.opacity, onChanged: session.setSketchOpacity),
        const SliderEnds('Picture', 'Sketch'),
        SizedBox(height: 12 * s),
        row([
          button(
            aligning ? 'Done' : 'Line up',
            () => session.setAligningSketch(!aligning),
            solid: aligning,
            enabled: session.sketchImage != null,
          ),
          button('Replace', () => _add(fromCamera: canTakePhoto)),
          button(
            'Remove',
            () => ref.read(studiesProvider.notifier).removeSketch(session),
          ),
        ]),
        SizedBox(height: 8 * s),
        button(
          marking ? 'Done' : 'Landmarks',
          () => session.setMarkingPoints(!marking),
          solid: marking,
          enabled: session.sketchImage != null,
        ),
        SizedBox(height: 8 * s),
        if (marking)
          Text(pointsPrompt(session), style: AskanceText.caption(12.5).by(s)),
        if (fit != null) ...[
          // The verdict in a line; what is out, point by point, waits
          // behind it. Once read, it is mostly in the way.
          SizedBox(height: 2 * s),
          Row(
            children: [
              Expanded(
                child: Text(
                  fit.describe().first,
                  style: AskanceText.caption(12.5).by(s),
                ),
              ),
              // Nothing out means nothing more to tell.
              if (fit.describe().length > 1) ...[
                SizedBox(width: 8 * s),
                ActionButton(
                  label: _showReport ? 'Hide' : 'Details',
                  solid: false,
                  height: 30,
                  fontSize: 12.5,
                  onPressed: () => setState(() => _showReport = !_showReport),
                ),
              ],
            ],
          ),
        ],
        if (fit != null && _showReport) ...[
          for (final line in fit.describe().skip(1)) ...[
            SizedBox(height: 6 * s),
            Text(line, style: AskanceText.caption(12.5).by(s)),
          ],
        ] else if (fit == null && landmarks.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: 6 * s),
            child: Text(
              '$marked of ${landmarks.length} points marked on both. '
              'Three are needed to compare.',
              style: AskanceText.caption(12.5).by(s),
            ),
          )
        else if (fit == null && !marking)
          Text(
            'Pick points on the picture and the same points on the sketch '
            'to check the proportions between them.',
            style: AskanceText.caption(12.5).by(s),
          ),
        // Only offered when a page was found: straightened is the default,
        // and this is the way back if the page was found wrongly.
        if (sketch.page != null) ...[
          SizedBox(height: 8 * s),
          button(
            sketch.straighten
                ? 'Use the whole photo'
                : 'Straighten to the page',
            () => _straighten(!sketch.straighten),
            enabled: session.sketchImage != null,
          ),
        ] else if (session.sketchImage != null) ...[
          SizedBox(height: 8 * s),
          Text(
            'No sketchbook page stood out in this photo, so it is shown '
            'whole. A darker surface around the page helps.',
            style: AskanceText.caption(12.5).by(s),
          ),
        ],
        SizedBox(height: 8 * s),
        Text(
          failure ??
              (session.sketchImage == null
                  ? 'The photo of this sketch is missing. Replace it or '
                        'remove it.'
                  : aligning
                  ? (_pointer
                        ? 'Drag to move the sketch. Scroll to scale it, '
                              'and hold shift while scrolling to turn it. '
                              'On a trackpad, pinch and twist.'
                        : 'Drag to move the sketch. Pinch to scale it and '
                              'twist to turn it.')
                  : 'Hold the picture to see it without the sketch.'),
          style: AskanceText.caption(12.5).by(s),
        ),
        if (phoneConnected)
          phone(hasSketch: true)
        else if (fromPhone) ...[
          SizedBox(height: 10 * s),
          button('Send a new photo from your phone', sendFromPhone),
        ],
      ],
    );
  }
}

/// What the study is cropped to, in words.
String cropSummary(CanvasSession session) {
  final image = session.image;
  if (image == null) return 'Whole photograph';
  final found = cropShapeOf(
    Size(image.width.toDouble(), image.height.toDouble()),
    session.settings.crop,
  );
  return switch (found) {
    null => 'Custom crop',
    (shape: CropShape.whole, landscape: _) => 'Whole photograph',
    (shape: CropShape.square, landscape: _) => 'Square crop',
    (:final shape, :final landscape) =>
      '${shape.label} ${landscape ? 'landscape' : 'portrait'}',
  };
}

/// The board: the crop the study is of, and the grid that divides it.
class BoardControl extends StatelessWidget {
  const BoardControl({
    super.key,
    required this.session,
    required this.onEditCrop,
  });

  final CanvasSession session;
  final VoidCallback onEditCrop;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Crop', style: AskanceText.label(14.5).by(s)),
                  SizedBox(height: 2 * s),
                  Text(
                    cropSummary(session),
                    style: AskanceText.caption(13).by(s),
                  ),
                ],
              ),
            ),
            ActionButton(
              label: 'Edit crop',
              solid: false,
              height: 38,
              fontSize: 13.5,
              onPressed: onEditCrop,
            ),
          ],
        ),
        SizedBox(height: 14 * s),
        const ControlLabelRow(label: 'Grid'),
        GridControl(session: session),
        SizedBox(height: 8 * s),
        // Zooming magnifies the grid with the picture. Resetting lays it
        // over what is on screen, for when the zoom is the framing.
        ActionButton(
          label: 'Reset grid to this view',
          solid: false,
          height: 38,
          fontSize: 13.5,
          centred: true,
          enabled:
              session.settings.grid != GridMode.off && !session.gridFitsView,
          onPressed: session.resetGrid,
        ),
      ],
    );
  }
}

/// Light and shadow: splits the steps into the two families, sets where the
/// line between them falls, and offers the dropper that says which side of
/// it a point is on.
class FamiliesControl extends StatelessWidget {
  const FamiliesControl({super.key, required this.session});
  final CanvasSession session;

  /// "2 shadow · 3 light".
  static String? readout(StudySettings settings) =>
      switch (settings.shadowBands) {
        final shadow? => '$shadow shadow · ${settings.steps - shadow} light',
        null => null,
      };

  /// Where the line falls, on the scale an artist's value finder is
  /// numbered in: "V4.6". The toned lightness is L* / 100, so tenfold is the
  /// Munsell value.
  static String lineReadout(StudySettings settings) {
    final shadow = settings.shadowBands ?? 1;
    final at = settings.split?.at ?? shadow / settings.steps;
    return 'V${(at * 10).toStringAsFixed(1)}';
  }

  Widget _stepperRow(double s, String label, Widget stepper) => Row(
    children: [
      Expanded(child: Text(label, style: AskanceText.label(14.5).by(s))),
      stepper,
    ],
  );

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final settings = session.settings;
    final shadow = settings.shadowBands;
    final probing = session.probing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RuleCheckbox(
          label: 'Split into light and shadow',
          value: shadow != null,
          onChanged: session.setFamilies,
        ),
        if (shadow != null) ...[
          SizedBox(height: 14 * s),
          ControlLabelRow(label: 'Line', value: lineReadout(settings)),
          RuleSlider(
            value: settings.split?.at ?? shadow / settings.steps,
            onChanged: session.setFamilyLine,
          ),
          const SliderEnds('Less shadow', 'More shadow'),
          SizedBox(height: 8 * s),
          ActionButton(
            label: 'Find the line',
            height: 34,
            fontSize: 13,
            centred: true,
            onPressed: () => unawaited(session.findFamilyLine()),
          ),
          SizedBox(height: 12 * s),
          _stepperRow(
            s,
            'Shadow values',
            RuleStepper(
              value: shadow,
              min: 1,
              max: settings.familyLine != null
                  ? StudySettings.maxSteps - (settings.steps - shadow)
                  : settings.steps - 1,
              onChanged: session.setShadowSteps,
            ),
          ),
          SizedBox(height: 8 * s),
          _stepperRow(
            s,
            'Light values',
            RuleStepper(
              value: settings.steps - shadow,
              min: 1,
              max: StudySettings.maxSteps - shadow,
              onChanged: session.setLightSteps,
            ),
          ),
          SizedBox(height: 10 * s),
          RuleCheckbox(
            label: 'Leave a value out between them',
            value: settings.familyGap,
            onChanged: session.setFamilyGap,
          ),
          SizedBox(height: 6 * s),
          Text(
            'Shadows are tinted cool and lights warm, at the same values. '
            'Each family is split into its own steps either side of the '
            'line; keep every light above it and every shadow below.',
            style: AskanceText.caption(12.5).by(s),
          ),
        ],
        SizedBox(height: 14 * s),
        ActionButton(
          label: probing ? 'Done' : 'Read a point',
          solid: probing,
          height: 38,
          fontSize: 13.5,
          centred: true,
          onPressed: () => session.setProbing(!probing),
        ),
        SizedBox(height: 8 * s),
        Text(
          probing
              ? switch (session.probePlace) {
                  final place? =>
                    '${place.label} · ${munsellLabel(settings, place.band)}',
                  null => 'Tap the picture to read the value there.',
                }
              : 'Guess first, then tap a point to check which family and '
                    'step it is.',
          style: AskanceText.caption(12.5).by(s),
        ),
      ],
    );
  }
}

/// What the dropper read, as a pill to float over the picture: the band's
/// own colour, its family and step, and its Munsell value. Null until a
/// point has been read.
Widget? probeReadout(CanvasSession session) => switch (session.probePlace) {
  final place? => _ProbeReadout(session: session, place: place),
  null => null,
};

class _ProbeReadout extends StatelessWidget {
  const _ProbeReadout({required this.session, required this.place});

  final CanvasSession session;
  final BandPlace place;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final palette = session.settings.palette;
    return Container(
      height: 30 * s,
      padding: EdgeInsets.fromLTRB(4 * s, 0, 11 * s, 0),
      decoration: BoxDecoration(
        color: AskanceColors.graphite,
        borderRadius: BorderRadius.circular(15 * s),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 22 * s,
            height: 22 * s,
            decoration: BoxDecoration(
              color: palette[place.band.clamp(0, palette.length - 1)],
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0x33FFFFFF), width: kRule),
            ),
          ),
          SizedBox(width: 7 * s),
          Text(
            '${place.label} · ${munsellLabel(session.settings, place.band)}',
            style: AskanceText.number(12.5, color: AskanceColors.gesso).by(s),
          ),
        ],
      ),
    );
  }
}

/// The phone's tool panel: one tool at a time, above the tool bar.
class ToolPanel extends StatelessWidget {
  const ToolPanel({
    super.key,
    required this.session,
    required this.tool,
    required this.onEditCrop,
  });

  final CanvasSession session;
  final CanvasTool tool;
  final VoidCallback onEditCrop;

  @override
  Widget build(BuildContext context) {
    final s = DesignScale.of(context);
    final gap = SizedBox(height: 16 * s);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: switch (tool) {
        CanvasTool.steps => [
          ControlLabelRow(
            label: 'Stages',
            value: StageControl.readout(session.settings),
          ),
          StageControl(session: session),
          gap,
          Row(
            children: [
              Expanded(
                child: Text('Values', style: AskanceText.label(14.5).by(s)),
              ),
              ValuesControl(session: session),
            ],
          ),
        ],
        CanvasTool.picture => [PictureControl(session: session)],
        CanvasTool.shapes => [SmoothingControl(session: session)],
        CanvasTool.scale => [
          const ControlLabelRow(label: 'Root of the scale'),
          ScaleControl(session: session),
        ],
        CanvasTool.grid => [
          BoardControl(session: session, onEditCrop: onEditCrop),
          // Guides are drawn with a mouse, but a study that has them can be
          // drawn from on the phone.
          if (session.hasGuides) ...[
            SizedBox(height: 14 * s),
            HidePictureControl(session: session),
          ],
        ],
        CanvasTool.tone => [ToneControl(session: session)],
        CanvasTool.sketch => [SketchControl(session: session)],
        CanvasTool.families => [FamiliesControl(session: session)],
        CanvasTool.fill => [
          const ControlLabelRow(label: 'Blocked in under the lines'),
          FillControl(session: session),
          SizedBox(height: 6 * s),
          Text(
            'Values fill darkest first, the way a painting is begun.',
            style: AskanceText.caption(12.5).by(s),
          ),
        ],
      },
    );
  }
}
