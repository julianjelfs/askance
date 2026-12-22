import 'dart:ui' show Color, Offset, Rect;

import 'package:flutter/foundation.dart' show listEquals;

import '../engine/boxes.dart';
import '../engine/crop.dart';
import '../engine/engine.dart';
import '../engine/families.dart';
import '../engine/landmarks.dart' show Landmark, kMaxLandmarks;
import '../engine/lines.dart';
import '../engine/polygons.dart';
import '../engine/random_ramp.dart';
import '../engine/regions.dart';
import '../engine/sketch.dart';
import '../engine/tone.dart';
import '../engine/value_scale.dart';

export '../engine/tone.dart' show PhotoTone;

/// The grid divides the photograph, not the view: at every level each cell is
/// halved both ways, so the cells are always the picture's own shape. LINES
/// is the verticals and horizontals alone; DIAGONALS adds both diagonals of
/// every cell as it is halved, which chain corner to corner into rules across
/// the whole picture.
enum GridMode {
  off('Off'),
  lines('Lines'),
  diagonals('Diagonals');

  const GridMode(this.label);
  final String label;

  /// Manifests written before the grid was a division of the whole.
  static GridMode fromLegacyName(Object? name) => switch (name) {
    'square' => lines,
    'diamond' => diagonals,
    _ => off,
  };
}

/// Everything a study remembers. Zoom, pan, peek, chrome visibility and the
/// open tool are deliberately absent: they are view state, not the study.
class StudySettings {
  const StudySettings({
    this.steps = 3,
    this.scale = ValueScale.grey,
    this.detail = 0.5,
    this.mode = ViewMode.value,
    this.grid = GridMode.off,
    this.gridLevel = 2,
    this.skeletonFill = 0,
    this.smoothing = Smoothing.gaussian,
    this.lockDetail = false,
    this.bias = 0,
    this.contrast = 0,
    this.softness = 0,
    this.randomSeed = 0,
    this.skeletonBase = ViewMode.value,
    this.view = const ViewTransform(),
    this.crop = kWholeImage,
    this.gridFrame = kWholeImage,
    this.tone = const PhotoTone(),
    this.lines = const [],
    this.boxes = const [],
    this.polygons = const [],
    this.landmarks = const [],
    this.sketch,
    this.shadowSteps,
    this.familyLine,
    this.familyGap = false,
  });

  final int steps;
  final ValueScale scale;
  final double detail;
  final ViewMode mode;
  final GridMode grid;

  /// How many times the picture has been halved at 1×: level 1 is the four
  /// quadrants, level 2 halves each of those, and so on. Zooming in halves
  /// further on its own, so this is a density rather than a fixed grid.
  final int gridLevel;

  /// The part of the picture the grid divides, as a fraction of each side of
  /// the crop. The whole of it until the grid is reset to a zoomed view: the
  /// passage framed there is what goes on the board, and zooming further only
  /// magnifies the grid with the picture.
  final Rect gridFrame;

  /// Cells across (and down) at the current level.
  int get gridDivisions => divisionsAt(gridLevel);
  static int divisionsAt(int level) => 1 << level;

  /// Skeleton only: how many bands, darkest first, are blocked in with their
  /// ramp colour over the white ground — the way a painting is actually
  /// begun. 0 is edges alone; [steps] is every value placed.
  final int skeletonFill;

  /// How the photograph is simplified before it is quantised.
  final Smoothing smoothing;

  /// Whether the detail is locked against the zoom. Unlocked, the blur is
  /// in screen space — zooming in resolves finer shapes, the way leaning
  /// closer to a scene does. Locked, the simplification holds still against
  /// the photograph and zooming magnifies the same shapes instead.
  final bool lockDetail;

  /// Slides every threshold together, in fractions of the L* range.
  ///
  /// The steps stay evenly spaced, so a value still means what it always did;
  /// this only decides which side of a boundary a borderline passage falls
  /// on, which is what an under- or over-exposed photograph needs.
  final double bias;

  /// Spreads the steps apart, -1..1, or squeezes them together, about the
  /// middle of the range. Up, the middle values split into more of the
  /// steps and the darks and lights merge; down, the reverse. With [bias],
  /// the picture's tone curve: the value map bands the photograph through
  /// it, and PHOTO shows the photograph through it.
  final double contrast;

  /// How far the border between two neighbouring values is softened on the
  /// value map, 0..1. Zero cuts each value hard against the next. Up, one
  /// runs into the next wherever the photograph changes slowly, and at 1
  /// the map is continuous tone.
  final double softness;

  /// Which deal of colours the RANDOM mode is showing. Kept with the study so
  /// a palette that sparked something survives closing it; tapping RANDOM
  /// again moves the seed on.
  final int randomSeed;

  /// What the skeleton lays its colours over: the scale's ramp or the random
  /// palette, whichever was on screen when the mode was entered, for its
  /// fill to block in. Only [ViewMode.value] or [ViewMode.random]. Stored
  /// as `splitBase`, from when a split view shared it.
  final ViewMode skeletonBase;

  /// Where the study was left: zoom, and pan as a fraction of the frame.
  ///
  /// The handoff notes list zoom and pan as view-only state, but a study you
  /// come back to should look like the one you left, and the shelf thumbnail
  /// should show the passage you were actually working on.
  final ViewTransform view;

  /// The part of the photograph the study is of, as a fraction of each side.
  /// Everything else — the framing, the zoom, the grid, the exports — treats
  /// the crop as the photograph, so a grid laid over an A4 crop divides an A4
  /// board.
  final Rect crop;

  /// How PHOTO draws the photograph.
  final PhotoTone tone;

  /// Lines ruled over the picture. Part of the board, like the grid: shown
  /// and exported with it, and hidden while it is off.
  final List<BoardLine> lines;

  /// Boxes drawn round things on the picture to read their proportions by.
  /// Part of the board, like [lines], and shown and exported with them.
  final List<BoardBox> boxes;

  /// Closed outlines drawn round things on the picture, to copy as one
  /// simple shape. Part of the board, like [lines].
  final List<BoardPolygon> polygons;

  /// Points picked on the picture to check the drawing's proportions by,
  /// placed on the whole photograph like [lines]. The drawing's half of
  /// each is [SketchOverlay.marks].
  final List<Landmark> landmarks;

  /// A photograph of the drawing, laid over the picture to check it against
  /// the reference. Null until one is added.
  final SketchOverlay? sketch;

  /// How many of the steps, darkest first, are the shadow family; the rest
  /// are the light. Null when the picture is not split into families. Kept
  /// as chosen and clamped by [shadowBands], so a trip down to fewer values
  /// and back finds the line where it was left.
  final int? shadowSteps;

  /// [shadowSteps] as the current steps allow: each family at least one.
  int? get shadowBands => shadowSteps?.clamp(1, steps - 1);

  /// Where the line between the families falls, in toned lightness 0..1,
  /// when it is free of the band boundaries; null keeps it on one. Set once
  /// from the photograph and then by hand, never from what is on screen.
  final double? familyLine;

  /// How far [familyLine] can go: each family keeps some lightness to band.
  static const double minLine = 0.05;
  static const double maxLine = 0.95;

  /// Whether the palette leaves a value out between the families, as a
  /// drawing leaves a step of the scale unused to keep them apart.
  final bool familyGap;

  /// The free family line, as the engine bands by it; null for the even
  /// ladder, with or without families.
  FamilySplit? get split => switch ((shadowBands, familyLine)) {
    (final shadow?, final at?) => (
      shadow: shadow,
      at: at.clamp(minLine, maxLine),
    ),
    _ => null,
  };

  /// Whether PHOTO's blurred photograph needs a pass of its own. Smooth's
  /// pass is already the photograph blurred by the detail; ROUGH and BLOCK
  /// shape theirs further.
  bool get photoNeedsOwnPass => smoothing != Smoothing.gaussian;

  /// Whether the tone curve leaves the photograph as it is.
  bool get keepsTone => bias == 0 && contrast == 0;

  /// The colours the processed image is painted in, darkest first: the
  /// scale's ramp, or the random deal when RANDOM is showing or is what the
  /// skeleton is laid over. The painter and the palette swatch both read
  /// this, so the swatch can never show a colour the picture doesn't use.
  List<Color> get palette =>
      mode == ViewMode.random ||
          (mode == ViewMode.skeleton && skeletonBase == ViewMode.random)
      ? randomRamp(scale: scale, steps: steps, seed: randomSeed)
      : switch (shadowBands) {
          final shadow? => familyRamp(scale, steps, shadow, gap: familyGap),
          null => scale.ramp(steps),
        };

  /// The stages a drawing is built up through, coarsest first: at each one
  /// the picture gains a value and its shapes get finer together, the way a
  /// study is blocked in with two values and a few big shapes and then
  /// refined. Edit freely; nothing is stored against a stage's position.
  static const List<({int steps, double detail})> stages = [
    (steps: 2, detail: 0.3),
    (steps: 3, detail: 0.4),
    (steps: 4, detail: 0.5),
    (steps: 5, detail: 0.6),
    (steps: 6, detail: 0.7),
    (steps: 7, detail: 0.8),
  ];

  /// Which of [stages] the values and detail are at, or null once either has
  /// been moved by hand.
  int? get stage {
    final index = stages.indexWhere(
      (s) => s.steps == steps && s.detail == detail,
    );
    return index < 0 ? null : index;
  }

  static const int minSteps = 2;
  static const int maxSteps = 7;
  static const int minGridLevel = 1;
  static const int maxGridLevel = 4;

  /// A quarter of the L* range in either direction is far more than anyone
  /// needs and still leaves every step reachable.
  static const double maxBias = 0.25;

  StudySettings copyWith({
    int? steps,
    ValueScale? scale,
    double? detail,
    ViewMode? mode,
    GridMode? grid,
    int? gridLevel,
    int? skeletonFill,
    Smoothing? smoothing,
    bool? lockDetail,
    double? bias,
    double? contrast,
    double? softness,
    int? randomSeed,
    ViewMode? skeletonBase,
    ViewTransform? view,
    Rect? crop,
    Rect? gridFrame,
    PhotoTone? tone,
    List<BoardLine>? lines,
    List<BoardBox>? boxes,
    List<BoardPolygon>? polygons,
    List<Landmark>? landmarks,
    SketchOverlay? sketch,
    bool removeSketch = false,
    int? shadowSteps,
    bool removeFamilies = false,
    double? familyLine,
    bool? familyGap,
  }) => StudySettings(
    steps: steps ?? this.steps,
    scale: scale ?? this.scale,
    detail: detail ?? this.detail,
    mode: mode ?? this.mode,
    grid: grid ?? this.grid,
    gridLevel: gridLevel ?? this.gridLevel,
    skeletonFill: skeletonFill ?? this.skeletonFill,
    smoothing: smoothing ?? this.smoothing,
    lockDetail: lockDetail ?? this.lockDetail,
    bias: bias ?? this.bias,
    contrast: contrast ?? this.contrast,
    softness: softness ?? this.softness,
    randomSeed: randomSeed ?? this.randomSeed,
    skeletonBase: skeletonBase ?? this.skeletonBase,
    view: view ?? this.view,
    crop: crop ?? this.crop,
    gridFrame: gridFrame ?? this.gridFrame,
    tone: tone ?? this.tone,
    lines: lines ?? this.lines,
    boxes: boxes ?? this.boxes,
    polygons: polygons ?? this.polygons,
    landmarks: landmarks ?? this.landmarks,
    sketch: removeSketch ? null : sketch ?? this.sketch,
    shadowSteps: removeFamilies ? null : shadowSteps ?? this.shadowSteps,
    familyLine: removeFamilies ? null : familyLine ?? this.familyLine,
    familyGap: familyGap ?? this.familyGap,
  );

  Map<String, Object?> toJson() => {
    'steps': steps,
    'scale': scale.toJson(),
    'detail': detail,
    'mode': mode.name,
    'grid': grid.name,
    'gridLevel': gridLevel,
    'skeletonFill': skeletonFill,
    'smoothing': smoothing.name,
    'lockDetail': lockDetail,
    'bias': bias,
    'contrast': contrast,
    'softness': softness,
    'randomSeed': randomSeed,
    'splitBase': skeletonBase.name,
    'zoom': view.zoom,
    'panX': view.offset.dx,
    'panY': view.offset.dy,
    'crop': cropToJson(crop),
    'gridFrame': cropToJson(gridFrame),
    'tone': tone.toJson(),
    'lines': [for (final line in lines) line.toJson()],
    if (boxes.isNotEmpty) 'boxes': [for (final box in boxes) box.toJson()],
    if (polygons.isNotEmpty) 'polygons': [for (final p in polygons) p.toJson()],
    if (landmarks.isNotEmpty)
      'landmarks': [for (final p in landmarks) p.toJson()],
    if (sketch case final sketch?) 'sketch': sketch.toJson(),
    'shadowSteps': ?shadowSteps,
    'familyLine': ?familyLine,
    if (familyGap) 'familyGap': true,
  };

  /// Tolerant by design: a manifest written by an older build, or one that has
  /// been hand-edited, should cost the affected field rather than the shelf.
  static StudySettings fromJson(Map<String, Object?> json) => StudySettings(
    steps: _int(json['steps'], 3).clamp(minSteps, maxSteps),
    scale: ValueScale.fromJson(json['scale']),
    detail: _double(json['detail'], 0.5).clamp(0.0, 1.0),
    mode: _enumByName(ViewMode.values, json['mode'], ViewMode.value),
    grid: _enumByName(
      GridMode.values,
      json['grid'],
      GridMode.fromLegacyName(json['grid']),
    ),
    gridLevel: _gridLevel(json),
    skeletonFill: _int(json['skeletonFill'], 0).clamp(0, maxSteps),
    smoothing: _enumByName(
      Smoothing.values,
      json['smoothing'],
      Smoothing.gaussian,
    ),
    lockDetail: json['lockDetail'] is bool
        ? json['lockDetail']! as bool
        // One build persisted this inverted, as adaptiveDetail.
        : json['adaptiveDetail'] is bool
        ? !(json['adaptiveDetail']! as bool)
        : false,
    bias: _double(json['bias'], 0).clamp(-maxBias, maxBias),
    // Contrast was once PHOTO's alone, kept with the rest of its tone.
    contrast: _double(
      json['contrast'] ??
          (json['tone'] is Map ? (json['tone'] as Map)['contrast'] : null),
      0,
    ).clamp(-1.0, 1.0),
    softness: _double(json['softness'], 0).clamp(0.0, 1.0),
    randomSeed: _int(json['randomSeed'], 0),
    skeletonBase:
        _enumByName(ViewMode.values, json['splitBase'], ViewMode.value) ==
            ViewMode.random
        ? ViewMode.random
        : ViewMode.value,
    view: ViewTransform(
      zoom: _double(
        json['zoom'],
        1,
      ).clamp(ViewTransform.minZoom, ViewTransform.maxZoom),
      offset: Offset(_double(json['panX'], 0), _double(json['panY'], 0)),
    ),
    crop: cropFromJson(json['crop']),
    // Stored and checked the same way as the crop: a rect inside the picture.
    gridFrame: cropFromJson(json['gridFrame']),
    tone: PhotoTone.fromJson(json['tone']),
    // A damaged line costs that line, not the rest.
    lines: [
      if (json['lines'] case final List<Object?> lines)
        for (final line in lines) ?BoardLine.fromJson(line),
    ],
    // A damaged box costs that box.
    boxes: [
      if (json['boxes'] case final List<Object?> boxes)
        for (final box in boxes) ?BoardBox.fromJson(box),
    ],
    // A damaged polygon costs that polygon.
    polygons: [
      if (json['polygons'] case final List<Object?> polygons)
        for (final p in polygons) ?BoardPolygon.fromJson(p),
    ],
    // A damaged point costs that point.
    landmarks: [
      if (json['landmarks'] case final List<Object?> points)
        for (final p in points) ?Landmark.fromJson(p),
    ].take(kMaxLandmarks).toList(),
    // A damaged sketch costs the sketch, not the study.
    sketch: SketchOverlay.fromJson(json['sketch']),
    shadowSteps: json['shadowSteps'] is num
        ? _int(json['shadowSteps'], 1).clamp(1, maxSteps - 1)
        : null,
    familyLine: json['familyLine'] is num
        ? _double(json['familyLine'], 0.5).clamp(minLine, maxLine)
        : null,
    familyGap: json['familyGap'] == true,
  );

  @override
  bool operator ==(Object other) =>
      other is StudySettings &&
      other.steps == steps &&
      other.scale == scale &&
      other.detail == detail &&
      other.mode == mode &&
      other.grid == grid &&
      other.gridLevel == gridLevel &&
      other.skeletonFill == skeletonFill &&
      other.smoothing == smoothing &&
      other.lockDetail == lockDetail &&
      other.bias == bias &&
      other.contrast == contrast &&
      other.softness == softness &&
      other.randomSeed == randomSeed &&
      other.skeletonBase == skeletonBase &&
      other.view == view &&
      other.crop == crop &&
      other.gridFrame == gridFrame &&
      other.tone == tone &&
      listEquals(other.lines, lines) &&
      listEquals(other.boxes, boxes) &&
      listEquals(other.polygons, polygons) &&
      listEquals(other.landmarks, landmarks) &&
      other.sketch == sketch &&
      other.shadowSteps == shadowSteps &&
      other.familyLine == familyLine &&
      other.familyGap == familyGap;

  @override
  int get hashCode => Object.hash(
    steps,
    scale,
    detail,
    mode,
    grid,
    gridLevel,
    skeletonFill,
    smoothing,
    lockDetail,
    bias,
    contrast,
    softness,
    randomSeed,
    skeletonBase,
    view,
    crop,
    gridFrame,
    tone,
    Object.hashAll(lines),
    // Object.hash takes at most twenty.
    Object.hash(
      sketch,
      shadowSteps,
      familyLine,
      familyGap,
      Object.hashAll(landmarks),
      Object.hashAll(boxes),
      Object.hashAll(polygons),
    ),
  );
}

/// A study on the shelf. [imageKey] names a copy of the source image held in
/// app storage rather than a photo-library reference, which can be revoked.
class Study {
  const Study({
    required this.id,
    required this.name,
    required this.date,
    required this.imageKey,
    required this.settings,
  });

  final String id;
  final String name;
  final DateTime date;
  final String imageKey;
  final StudySettings settings;

  Study copyWith({String? name, DateTime? date, StudySettings? settings}) =>
      Study(
        id: id,
        name: name ?? this.name,
        date: date ?? this.date,
        imageKey: imageKey,
        settings: settings ?? this.settings,
      );

  /// The shelf caption: "3 values · grey · 8 Aug".
  String get caption =>
      '${settings.steps} values · ${settings.scale.shortName} · $formattedDate';

  String get formattedDate => '${date.day} ${_months[date.month - 1]}';

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'date': date.toIso8601String(),
    'imageKey': imageKey,
    'settings': settings.toJson(),
  };

  /// Returns null for an entry too damaged to be a study — one with no id or
  /// no source image. The shelf drops those rather than failing to load.
  static Study? fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final imageKey = json['imageKey'];
    if (id is! String || id.isEmpty) return null;
    if (imageKey is! String || imageKey.isEmpty) return null;
    final name = json['name'];
    final date = json['date'];
    return Study(
      id: id,
      name: name is String && name.trim().isNotEmpty ? name : 'Untitled study',
      date: (date is String ? DateTime.tryParse(date) : null) ?? DateTime.now(),
      imageKey: imageKey,
      settings: StudySettings.fromJson(
        (json['settings'] as Map?)?.cast<String, Object?>() ?? const {},
      ),
    );
  }
}

int _int(Object? value, int fallback) =>
    value is num ? value.toInt() : fallback;

double _double(Object? value, double fallback) =>
    value is num ? value.toDouble() : fallback;

/// The level, or the nearest level to a legacy division count: 2–10 cells
/// across becomes 1, 2 or 3 halvings.
int _gridLevel(Map<String, Object?> json) {
  if (json['gridLevel'] is num) {
    return _int(
      json['gridLevel'],
      2,
    ).clamp(StudySettings.minGridLevel, StudySettings.maxGridLevel);
  }
  final divisions = _int(json['gridDivisions'], 4);
  var level = StudySettings.minGridLevel;
  while (level < StudySettings.maxGridLevel &&
      StudySettings.divisionsAt(level + 1) - divisions <
          divisions - StudySettings.divisionsAt(level)) {
    level++;
  }
  return level;
}

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

/// Slugified for an export filename: "portrait-yellow-wall-1200x1800.png".
String slugify(String name) {
  final slug = name
      .toLowerCase()
      .replaceAll(RegExp(r"[^a-z0-9]+"), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'study' : slug;
}
