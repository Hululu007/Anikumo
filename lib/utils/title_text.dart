/// Batch 302: source sites sometimes ship titles with
/// inline HTML in them (「冰之城墙</em>婚后故事」 on the
/// device). Titles are plain text everywhere in the
/// app, so strip tags and decode the common entities
/// at parse/display time. Pure.
String cleanTitleText(String raw) {
  if (raw.isEmpty) return raw;
  var s = raw;
  // Drop script/style bodies whole, then every tag.
  s = s.replaceAll(
    RegExp(
      r'<(script|style)\b[^>]*>.*?</\1>',
      caseSensitive: false,
      dotAll: true,
    ),
    ' ',
  );
  s = s.replaceAll(RegExp(r'<[^>]*>'), '');
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");
  // Numeric entities (decimal and hex).
  s = s.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
    final code = int.tryParse(m.group(1)!);
    return code == null ? m.group(0)! : String.fromCharCode(code);
  });
  s = s.replaceAllMapped(RegExp(r'&#[xX]([0-9a-fA-F]+);'), (m) {
    final code = int.tryParse(m.group(1)!, radix: 16);
    return code == null ? m.group(0)! : String.fromCharCode(code);
  });
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}
