import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show listEquals;

import 'lines.dart';

/// A closed shape of straight sides drawn round something on the picture: the
/// simple outline to copy first, before the detail inside it.
///
/// Placed on the whole photograph, as a [BoardLine] is, so re-cropping
/// leaves it round the thing it was drawn round.
class BoardPolygon {
  const BoardPolygon(this.corners);

  /// The fewest corners that enclose anything.
  static const int minCorners = 3;

  /// Fractions of each side of the photograph, in the order they were
  /// placed. The last joins back to the first.
  final List<Offset> corners;

  BoardPolygon withCorner(int index, Offset to) =>
      BoardPolygon([...corners]..[index] = to);

  /// The polygon without corner [index], its neighbours joined up. Null when
  /// what is left would enclose nothing.
  BoardPolygon? withoutCorner(int index) => corners.length <= minCorners
      ? null
      : BoardPolygon([...corners]..removeAt(index));

  /// The polygon with a new corner in the middle of [side], the one from
  /// corner [side] to the next.
  BoardPolygon withMiddleOf(int side) => BoardPolygon(
    [...corners]..insert(
      side + 1,
      (corners[side] + corners[(side + 1) % corners.length]) / 2,
    ),
  );

  /// The polygon moved by [by], kept inside the photograph without changing
  /// its shape.
  BoardPolygon movedBy(Offset by) {
    final xs = corners.map((c) => c.dx);
    final ys = corners.map((c) => c.dy);
    final shift = Offset(
      by.dx.clamp(-xs.reduce(math.min), 1 - xs.reduce(math.max)),
      by.dy.clamp(-ys.reduce(math.min), 1 - ys.reduce(math.max)),
    );
    return BoardPolygon([for (final c in corners) c + shift]);
  }

  /// Across then down for each corner in turn.
  List<double> toJson() => [
    for (final c in corners) ...[c.dx, c.dy],
  ];

  /// Null for anything that is not a pair of numbers for each of at least
  /// [minCorners]. Held inside the photograph, which is where it was drawn.
  static BoardPolygon? fromJson(Object? json) {
    if (json is! List || json.length.isOdd || json.length < minCorners * 2) {
      return null;
    }
    if (json.any((v) => v is! num || !v.isFinite)) return null;
    double at(int i) => (json[i] as num).toDouble().clamp(0.0, 1.0);
    return BoardPolygon([
      for (var i = 0; i < json.length; i += 2) Offset(at(i), at(i + 1)),
    ]);
  }

  @override
  bool operator ==(Object other) =>
      other is BoardPolygon && listEquals(other.corners, corners);

  @override
  int get hashCode => Object.hashAll(corners);
}

/// The corner of one of [polygons] nearest [screen] and within [kLineReach]
/// of it. Later polygons win a tie, since they are drawn on top.
({int polygon, int corner})? polygonCornerAt(
  List<BoardPolygon> polygons,
  Offset screen,
  Rect crop,
  Rect picture,
) {
  ({int polygon, int corner})? found;
  var best = kLineReach;
  for (var i = 0; i < polygons.length; i++) {
    final corners = polygonToScreen(polygons[i], crop, picture);
    for (var c = 0; c < corners.length; c++) {
      final d = (corners[c] - screen).distance;
      if (d <= best) {
        best = d;
        found = (polygon: i, corner: c);
      }
    }
  }
  return found;
}

/// The one of [polygons] with a side nearest [screen] and within
/// [kLineReach] of it, and which side, numbered by the corner it leaves
/// from. Only the sides, as for a box: inside is free to draw in.
({int polygon, int side})? polygonEdgeAt(
  List<BoardPolygon> polygons,
  Offset screen,
  Rect crop,
  Rect picture,
) {
  ({int polygon, int side})? found;
  var best = kLineReach;
  for (var i = 0; i < polygons.length; i++) {
    final corners = polygonToScreen(polygons[i], crop, picture);
    for (var c = 0; c < corners.length; c++) {
      final d = distanceToSegment(
        screen,
        corners[c],
        corners[(c + 1) % corners.length],
      );
      if (d <= best) {
        best = d;
        found = (polygon: i, side: c);
      }
    }
  }
  return found;
}

/// Where the corners of [polygon] land on screen when the [crop] of the
/// photograph is drawn into [picture].
List<Offset> polygonToScreen(BoardPolygon polygon, Rect crop, Rect picture) => [
  for (final c in polygon.corners) lineToScreen(c, crop, picture),
];

/// Draws [polygons] over the picture drawn into [picture] from [crop] of the
/// photograph, clipped to [visible], each side ticked like a ruled line.
/// Screen space, like the lines.
void paintPolygons(
  Canvas canvas,
  List<BoardPolygon> polygons,
  Rect crop,
  Rect picture,
  Rect visible, {
  required Paint paint,
}) {
  if (polygons.isEmpty || visible.isEmpty || picture.isEmpty) return;
  canvas.save();
  canvas.clipRect(visible);
  for (final polygon in polygons) {
    final corners = polygonToScreen(polygon, crop, picture);
    for (var i = 0; i < corners.length; i++) {
      final a = corners[i];
      final b = corners[(i + 1) % corners.length];
      canvas.drawLine(a, b, paint);
      paintTicks(canvas, a, b, paint);
    }
  }
  canvas.restore();
}
