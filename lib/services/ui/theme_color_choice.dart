import 'package:flutter/material.dart';

/// Batch 297 (#18): theme accent color choice.
///
/// The stored setting is either 'default' (the
/// signature color) or an ARGB hex string. Presets
/// existed; this adds parsing hardening plus the
/// custom-color encode/decode the picker uses.
/// The immersive home keeps its own scoped palette —
/// this only drives the global seed color.

/// Parses the stored theme-color setting. Returns
/// null for 'default', empty or malformed values
/// (callers fall back to the signature color instead
/// of crashing on int.parse).
Color? parseThemeColorSetting(String? raw) {
  final value = raw?.trim() ?? '';
  if (value.isEmpty || value == 'default') return null;
  final parsed = int.tryParse(value, radix: 16);
  if (parsed == null) return null;
  // Stored values are ARGB; a bare RRGGBB gets an
  // opaque alpha so hand-edited values still work.
  return Color(parsed <= 0xFFFFFF ? parsed | 0xFF000000 : parsed);
}

/// Encodes a picked color for storage (ARGB hex,
/// matching what the preset path already wrote).
String encodeThemeColorSetting(Color color) =>
    color.toARGB32().toRadixString(16);

/// Parses user-typed hex (`#RRGGBB`, `RRGGBB` or
/// `AARRGGBB`) from the custom picker. Null when the
/// text is not a color.
Color? parseHexColorInput(String raw) {
  var value = raw.trim();
  if (value.startsWith('#')) value = value.substring(1);
  if (value.length != 6 && value.length != 8) return null;
  final parsed = int.tryParse(value, radix: 16);
  if (parsed == null) return null;
  return Color(value.length == 6 ? parsed | 0xFF000000 : parsed);
}

/// `#RRGGBB` display form for the picker text field.
String hexColorInput(Color color) {
  final rgb = color.toARGB32() & 0xFFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// True when [stored] is a custom color (not the
/// default and not one of the preset ARGB values) —
/// drives the "custom" selected state in the palette.
bool isCustomThemeColor(String? stored, Iterable<Color> presets) {
  final color = parseThemeColorSetting(stored);
  if (color == null) return false;
  return !presets.any((p) => p.toARGB32() == color.toARGB32());
}
