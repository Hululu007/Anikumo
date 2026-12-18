/// Batch 284 (#30): wide-screen layout breakpoints.
///
/// Pure functions/constants so the shell, the list pages
/// and the tests all share one definition of "wide".
/// At or above [kWideLayoutMinWidth] the shell switches
/// from the portrait masthead to the left navigation rail
/// and caps the content width instead of stretching the
/// phone layout edge to edge.
///
/// Batch 306 (#26): foldable support. An unfolded
/// foldable is ~690dp wide — below the wide breakpoint,
/// so it used to get the phone masthead with the capsule
/// nav stretched across the hinge. The hinge-aware
/// helpers below let the shell and list pages switch to
/// two panes (list + detail) and keep controls off the
/// hinge. Narrow phones are untouched.
library;

import 'dart:ui' show DisplayFeature, DisplayFeatureType;

import 'package:flutter/material.dart';

/// Window width (dp) at or above which the layout is wide.
const double kWideLayoutMinWidth = 900;

/// Content is never wider than this on wide screens; the
/// remaining space becomes side margin.
const double kWideContentMaxWidth = 1280;

bool isWideLayout(double width) => width >= kWideLayoutMinWidth;

/// Horizontal margin to apply on each side of the content
/// area so it stays centered at [kWideContentMaxWidth].
double wideContentSideMargin(double width) {
  if (!isWideLayout(width) || width <= kWideContentMaxWidth) return 0;
  return (width - kWideContentMaxWidth) / 2;
}

/// Poster-grid column count for a [contentWidth]-wide
/// area: one column per [minCardWidth], clamped to
/// [min]..[max]. Used by grids that size by formula
/// instead of fixed breakpoints.
int wideGridColumns(
  double contentWidth, {
  double minCardWidth = 190,
  int min = 3,
  int max = 10,
}) {
  if (contentWidth <= 0) return min;
  final raw = (contentWidth / minCardWidth).floor();
  return raw.clamp(min, max);
}

/// Minimum width for a list + detail two-pane layout
/// when a vertical hinge is present (unfolded foldable).
const double kTwoPaneMinWidthWithHinge = 640;

/// Minimum width for two panes without a hinge
/// (tablet / desktop window).
const double kTwoPaneMinWidth = 900;

/// The vertical hinge bounds in [features], if any.
/// A hinge counts when it is taller than wide and does
/// not span the full width (a horizontal fold across
/// the middle is a tabletop posture, handled by the
/// normal layout).
Rect? verticalHingeBounds(List<DisplayFeature> features, Size size) {
  for (final feature in features) {
    if (feature.type != DisplayFeatureType.hinge &&
        feature.type != DisplayFeatureType.fold) {
      continue;
    }
    final bounds = feature.bounds;
    if (bounds.height > bounds.width &&
        bounds.left > 0 &&
        bounds.right < size.width) {
      return bounds;
    }
  }
  return null;
}

/// Whether a list + detail two-pane layout fits:
/// wide enough outright, or an unfolded foldable with
/// a vertical hinge to split on. Pure.
bool shouldUseTwoPane({
  required double width,
  Rect? hinge,
}) {
  if (width >= kTwoPaneMinWidth) return true;
  return hinge != null && width >= kTwoPaneMinWidthWithHinge;
}

/// Pane widths for a two-pane split of [width]. With a
/// hinge, the split lands on the hinge so neither pane
/// crosses it: the left pane ends at the hinge's left
/// edge and the right pane starts at its right edge.
/// Without a hinge the list pane takes [listFraction],
/// clamped so both panes stay usable. Pure.
({double listWidth, double detailWidth, double hingeGap}) twoPaneWidths({
  required double width,
  Rect? hinge,
  double listFraction = 0.42,
}) {
  if (hinge != null && hinge.left > 0 && hinge.right < width) {
    return (
      listWidth: hinge.left,
      detailWidth: width - hinge.right,
      hingeGap: hinge.width,
    );
  }
  final list = (width * listFraction).clamp(320.0, width - 360.0);
  return (listWidth: list, detailWidth: width - list, hingeGap: 0);
}

/// List + detail two-pane layout for foldables and
/// wide windows. Falls back to [list] alone on narrow
/// screens (the detail opens as its own route there,
/// exactly as before). When a hinge is present the
/// panes split on it so no control sits under the fold.
/// State lives in the caller's widgets, so folding /
/// unfolding only re-lays-out — nothing is rebuilt from
/// scratch or lost.
class AdaptiveTwoPane extends StatelessWidget {
  const AdaptiveTwoPane({
    super.key,
    required this.list,
    required this.detail,
    this.listFraction = 0.42,
  });

  final Widget list;
  final Widget detail;
  final double listFraction;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final hinge = verticalHingeBounds(
          media.displayFeatures,
          media.size,
        );
        if (!shouldUseTwoPane(width: width, hinge: hinge)) {
          return list;
        }
        final panes = twoPaneWidths(
          width: width,
          hinge: hinge,
          listFraction: listFraction,
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: panes.listWidth, child: list),
            if (panes.hingeGap > 0)
              SizedBox(width: panes.hingeGap)
            else
              const VerticalDivider(width: 1),
            Expanded(child: detail),
          ],
        );
      },
    );
  }
}

/// Whether the shell should use the side-rail layout:
/// wide windows always did; an unfolded foldable now
/// does too, so the capsule nav never stretches across
/// the hinge. Pure.
bool shellUsesSideRail({
  required double width,
  required bool portrait,
  Rect? hinge,
}) {
  if (isWideLayout(width)) return true;
  if (!portrait) return true;
  return hinge != null && width >= kTwoPaneMinWidthWithHinge;
}
