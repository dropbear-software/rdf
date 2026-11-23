/// Compares [a] and [b] in Unicode scalar value (code-point) order rather than
/// UTF-16 code-unit order.
///
/// In UTF-16, surrogate code units (`0xD800..0xDFFF`, encoding supplementary
/// code points `U+10000..U+10FFFF`) have smaller numeric values than Basic
/// Multilingual Plane code points `U+E000..U+FFFF`. Shifting surrogates up by
/// `0x2000` and `0xE000..0xFFFF` down by `0x0800` at the first differing code
/// unit restores Unicode scalar order (`U+E000..U+FFFF` before
/// `U+10000..U+10FFFF`) in `O(min(a.length, b.length))` time with zero heap
/// allocations.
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

/// Sorts [values] in place in ascending Unicode scalar code-point order.
void sortStringsByCodePoints(List<String> values) {
  values.sort(compareCodePoints);
}
