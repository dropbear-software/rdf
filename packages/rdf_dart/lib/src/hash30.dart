/// Deterministic 30-bit integer mixer safe across 64-bit VM/Wasm and 53-bit JS
/// numbers (`dart2js` bitwise ops truncate to 32 signed bits; masking with
/// `0x3fffffff` keeps values non-negative 30-bit ints on all runtimes).
int mix30(int a, int b) {
  var h =
      ((a & 0x3fffffff) * 0x9e37 + (b & 0x3fffffff) + 0x7f4a7c15) & 0x3fffffff;
  h = ((h ^ (h >> 13)) * 0x5bd1) & 0x3fffffff;
  return (h ^ (h >> 15)) & 0x3fffffff;
}

/// Computes a deterministic runtime-independent 30-bit hash of [s].
int hashString30(String s) {
  var h = 0x1505;
  for (var i = 0; i < s.length; i++) {
    h = ((h * 33) ^ s.codeUnitAt(i)) & 0x3fffffff;
  }
  return mix30(h, s.length);
}

/// Computes a deterministic runtime-independent 30-bit hash of [s] after
/// ASCII-lowercasing `A..Z` (`0x41..0x5A`).
int hashAsciiLower30(String s) {
  var h = 0x1505;
  for (var i = 0; i < s.length; i++) {
    var cu = s.codeUnitAt(i);
    if (cu >= 0x41 && cu <= 0x5A) {
      cu |= 0x20;
    }
    h = ((h * 33) ^ cu) & 0x3fffffff;
  }
  return mix30(h, s.length);
}
