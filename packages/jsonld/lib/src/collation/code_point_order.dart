/// Unicode scalar code-point comparator for W3C JSON-LD 1.1 deterministic key
/// and `@type` ordering.
///
/// This Tier 0 leaf module has zero dependencies so both Tier 1A (`fromRdf`)
/// and Tier 1B (`ContextProcessingStepper`, `ExpansionStepper`) can sort strings
/// identically across VM, JavaScript, and WebAssembly.
library;

/// Compares [a] and [b] by Unicode scalar value (code-point order) rather than
/// UTF-16 code-unit order, sorting BMP `U+E000..U+FFFF` before supplementary
/// planes `U+10000..U+10FFFF` (matching `Iri.compareTo` in `package:iri`).
///
/// Pass directly to `List.sort(compareCodePoints)` for W3C JSON-LD 1.1
/// `ordered: true` map/subject ordering and `@type` scoped-context ordering.
int compareCodePoints(String a, String b) {
  if (identical(a, b)) {
    return 0;
  }
  final minLen = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < minLen; i++) {
    var ca = a.codeUnitAt(i);
    var cb = b.codeUnitAt(i);
    if (ca == cb) {
      continue;
    }
    // In UTF-16, supplementary scalars (`U+10000..U+10FFFF`) begin with
    // surrogates `0xD800..0xDBFF`, which compare numerically below BMP
    // `U+E000..U+FFFF`. Shifting `0xD800..0xDFFF` up by `0x2000` (into
    // `0xF800..0xFFFF`) and `0xE000..0xFFFF` down by `0x0800` (into
    // `0xD800..0xF7FF`) restores true Unicode scalar order at the first
    // differing UTF-16 code unit.
    if (ca >= 0xD800 || cb >= 0xD800) {
      if (ca >= 0xD800) {
        ca += ca <= 0xDFFF ? 0x2000 : -0x0800;
      }
      if (cb >= 0xD800) {
        cb += cb <= 0xDFFF ? 0x2000 : -0x0800;
      }
    }
    return ca < cb ? -1 : 1;
  }
  return a.length.compareTo(b.length);
}
