import 'package:flutter/material.dart';
import 'package:anikumo/services/ui/home_sections.dart';

/// Batch 290: scheme-1 「沉浸海报流」 home + navigation.
/// Batch 292 extends the same language to the anime
/// detail page and the My page (and aligns the
/// manga / novel / film detail pages' palette).
///
/// The immersive dark treatment is scoped to those
/// pages and the floating capsule nav — it is NOT a
/// global theme change. This file carries the palette
/// (from the approved demo) and the pure layout logic
/// so both can be unit-tested without widgets.

abstract final class ImmersivePalette {
  /// Page background behind the hero and rails.
  static const Color background = Color(0xFF0B0B10);

  /// Card / soft surface on the dark home.
  static const Color soft = Color(0xFF1B1B23);

  /// Warm sand accent (selected nav, primary button,
  /// progress bars, rank numerals).
  static const Color accent = Color(0xFFDCBFA0);

  /// Text on the accent fill.
  static const Color onAccent = Color(0xFF211A13);

  static const Color ink = Color(0xFFF2EEEE);
  static const Color muted = Color(0xFF96939D);

  /// Floating capsule fill (alpha applied at use site
  /// so the BackdropFilter frost shows through).
  static const Color capsule = Color(0xFF25242B);
}

/// What the hero's primary button does, by source.
enum ImmersiveHeroAction {
  /// Anime continue entry: 「继续播放 第N集」.
  resumeEpisode,

  /// Film continue entry: 「继续播放」.
  resume,

  /// Manga / novel continue entry: 「继续阅读」.
  read,

  /// No continue entry; hero is the trending pick:
  /// 「立即播放」.
  playNow,
}

/// Picks the hero action. [zone] is the continue
/// entry's zone ('anime' | 'manga' | 'novel' |
/// 'film'), or null when the hero falls back to the
/// trending list. Pure.
ImmersiveHeroAction immersiveHeroAction(String? zone) {
  return switch (zone) {
    'anime' => ImmersiveHeroAction.resumeEpisode,
    'film' => ImmersiveHeroAction.resume,
    'manga' || 'novel' => ImmersiveHeroAction.read,
    _ => ImmersiveHeroAction.playNow,
  };
}

/// Whether the hero renders at all: the B289 section
/// config still governs visibility, but the hero's
/// position is pinned to the top (see
/// [immersiveRailOrder]). Pure.
bool immersiveHeroShown(List<String> visibleSectionIds) =>
    visibleSectionIds.contains(kHomeSectionHero);

/// The rails below the hero, in the user's configured
/// order. The hero id is removed wherever the config
/// placed it — in the immersive layout the hero is
/// always the top block, and the remaining sections
/// (continue / ranking / feed) map to horizontal
/// rails in config order. Pure.
List<String> immersiveRailOrder(List<String> visibleSectionIds) => [
  for (final id in visibleSectionIds)
    if (id != kHomeSectionHero) id,
];

/// Normalises a continue-entry progress fraction for
/// the rail's progress bar. Entries whose zone stores
/// no total (anime episode position, novel chapter
/// index) carry null and render no bar — never a
/// fabricated fraction. Pure.
double? clampImmersiveProgress(double? progress) {
  if (progress == null || progress.isNaN) return null;
  if (progress <= 0) return 0;
  if (progress >= 1) return 1;
  return progress;
}

/// Hero height for a viewport [width]: a tall poster
/// block on phones, capped on wide windows so the
/// rails stay reachable without a long scroll. Pure.
double immersiveHeroHeight(double width) {
  if (width <= 0) return 400;
  return (width * 1.05).clamp(360.0, 480.0);
}

/// Batch 292: the detail page's primary play action,
/// from the latest online history's last watched
/// episode. A positive episode resumes there
/// (「继续播放 第N集」); no history (null / 0) starts
/// fresh (「立即播放」). Pure.
ImmersiveHeroAction immersiveDetailAction(int? lastWatchEpisode) =>
    (lastWatchEpisode ?? 0) > 0
    ? ImmersiveHeroAction.resumeEpisode
    : ImmersiveHeroAction.playNow;

/// Batch 292: detail hero (full-bleed cover) height
/// for a viewport [width]: tall on phones so the
/// cover owns the first screen, capped on wide
/// windows. Pure.
double immersiveDetailHeroHeight(double width) {
  if (width <= 0) return 420;
  return (width * 1.08).clamp(380.0, 460.0);
}

/// Floating capsule geometry (portrait shell).
const double kCapsuleHeight = 60;
const double kCapsuleBottomMargin = 14;
const double kCapsuleSideMargin = 12;

/// Bottom inset scrollable content needs so its tail
/// can clear the floating capsule. Pure.
double capsuleContentInset(double safeBottom) =>
    safeBottom + kCapsuleBottomMargin + kCapsuleHeight + 16;

/// A dark [ThemeData] derived from [base] for the
/// home subtree only: same fonts and component shapes,
/// immersive palette. Other pages keep the app theme.
ThemeData immersiveHomeTheme(ThemeData base) {
  const scheme = ColorScheme.dark(
    primary: ImmersivePalette.accent,
    onPrimary: ImmersivePalette.onAccent,
    secondary: ImmersivePalette.accent,
    onSecondary: ImmersivePalette.onAccent,
    surface: ImmersivePalette.background,
    onSurface: ImmersivePalette.ink,
    onSurfaceVariant: ImmersivePalette.muted,
    surfaceContainerLowest: Color(0xFF08080C),
    surfaceContainerLow: Color(0xFF121218),
    surfaceContainer: Color(0xFF17171F),
    surfaceContainerHigh: ImmersivePalette.soft,
    surfaceContainerHighest: Color(0xFF23232D),
    outline: Color(0xFF5A5866),
    outlineVariant: Color(0xFF2C2C36),
  );
  return base.copyWith(
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: ImmersivePalette.background,
    cardColor: ImmersivePalette.soft,
  );
}
