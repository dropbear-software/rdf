/// Sorts [items] stably in place by unsigned 16-bit UTF-16 code-unit order of
/// [keyOf] per IETF RFC 8785 Section 3.2.3.
///
/// Executes an iterative bottom-up merge sort in worst-case `O(K log K)` UTF-16
/// key comparisons using `O(1)` native call-stack space.
void sortPropertiesByUtf16<T>(List<T> items, String Function(T) keyOf) {
  final count = items.length;
  if (count <= 1) {
    return;
  }

  var src = items;
  var dst = List<T>.filled(count, items[0]);

  for (var width = 1; width < count; width += width) {
    final step = width + width;
    for (var left = 0; left < count; left += step) {
      final mid = left + width < count ? left + width : count;
      final right = left + step < count ? left + step : count;
      var p = left;
      var q = mid;
      var out = left;
      while (p < mid && q < right) {
        if (keyOf(src[p]).compareTo(keyOf(src[q])) <= 0) {
          dst[out] = src[p];
          p++;
        } else {
          dst[out] = src[q];
          q++;
        }
        out++;
      }
      while (p < mid) {
        dst[out] = src[p];
        p++;
        out++;
      }
      while (q < right) {
        dst[out] = src[q];
        q++;
        out++;
      }
    }
    final tmp = src;
    src = dst;
    dst = tmp;
  }

  if (!identical(src, items)) {
    items.setRange(0, count, src);
  }
}
