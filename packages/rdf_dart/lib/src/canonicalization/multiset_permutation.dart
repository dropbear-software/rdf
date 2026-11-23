import 'dart:typed_data';

/// Advances [values] in place to the next lexicographically greater distinct
/// multiset permutation using Knuth's Algorithm L.
///
/// Expects [values] to be sorted in non-decreasing order before the first
/// iteration. Returns `true` when [values] was advanced to a new distinct
/// permutation, or `false` when [values] is already in non-increasing order
/// (the final permutation). Runs in `O(values.length)` worst-case time (`O(1)`
/// amortized) and `O(1)` auxiliary memory, collapsing duplicate elements so
/// `[x, x, ..., x]` yields only a single permutation.
bool nextMultisetPermutation(Int32List values) {
  final n = values.length;
  if (n < 2) {
    return false;
  }

  var i = n - 2;
  while (i >= 0 && values[i] >= values[i + 1]) {
    i--;
  }
  if (i < 0) {
    return false;
  }

  var j = n - 1;
  while (values[i] >= values[j]) {
    j--;
  }

  final pivot = values[i];
  values[i] = values[j];
  values[j] = pivot;

  var left = i + 1;
  var right = n - 1;
  while (left < right) {
    final tmp = values[left];
    values[left] = values[right];
    values[right] = tmp;
    left++;
    right--;
  }
  return true;
}
