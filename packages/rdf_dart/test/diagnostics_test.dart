import 'package:rdf_dart/rdf_dart.dart';
import 'package:test/test.dart';

void main() {
  group('formatDiagnosticExcerpt', () {
    test('redacts literal //user:pass@ and case-insensitive percent-encoded %2F%2Fuser%3Apass%40 credentials', () {
      expect(
        formatDiagnosticExcerpt(
          'https://svc_user:s3cr3t@internal.example.org/gsp',
        ),
        'https://***@internal.example.org/gsp',
      );

      expect(
        formatDiagnosticExcerpt(
          'https://store.example/gsp?graph=https%3A%2F%2Fsvc_user%3As3cr3t%40internal.example.org%2Fg1',
          maxCodeUnits: 256,
        ),
        'https://store.example/gsp?graph=https%3A%2F%2F***%40internal.example.org%2Fg1',
      );

      // Mixed-case %2f%2F and nested credentials on both outer store and inner ?graph=:
      expect(
        formatDiagnosticExcerpt(
          'https://admin:pw1@store.example/gsp?graph=https%3a%2f%2Fuser%3apw2%40other.example%2fg1',
          maxCodeUnits: 256,
        ),
        'https://***@store.example/gsp?graph=https%3a%2f%2F***%40other.example%2fg1',
      );

      // Unclosed literal // prefix before percent-encoded URL still redacts %2F%2F...%40:
      expect(
        formatDiagnosticExcerpt(
          '// log prefix https%3A%2F%2Fsvc_user%3As3cr3t%40internal.example.org%2Fg1',
          maxCodeUnits: 256,
        ),
        '// log prefix https%3A%2F%2F***%40internal.example.org%2Fg1',
      );
    });

    test('does not over-redact non-credential %40 in paths, queries, fragments, or sibling query parameters', () {
      const pathEmail =
          'https://store.example/gsp?graph=https%3A%2F%2Fexample.org%2Fusers%2Falice%40corp.com';
      expect(formatDiagnosticExcerpt(pathEmail, maxCodeUnits: 256), pathEmail);

      const lowerPathEmail =
          'https://store.example/gsp?graph=https%3a%2f%2fexample.org%2fusers%2falice%40corp.com';
      expect(
        formatDiagnosticExcerpt(lowerPathEmail, maxCodeUnits: 256),
        lowerPathEmail,
      );

      const queryEmail =
          'https://store.example/gsp?graph=https%3A%2F%2Fexample.org%3Fmail%3Dalice%40corp.com';
      expect(
        formatDiagnosticExcerpt(queryEmail, maxCodeUnits: 256),
        queryEmail,
      );

      const fragEmail =
          'https://store.example/gsp?graph=https%3A%2F%2Fexample.org%23alice%40corp.com';
      expect(formatDiagnosticExcerpt(fragEmail, maxCodeUnits: 256), fragEmail);

      const siblingParam =
          'https://store.example/gsp?graph=https%3A%2F%2Fexample.org&owner=alice%40corp.com';
      expect(
        formatDiagnosticExcerpt(siblingParam, maxCodeUnits: 256),
        siblingParam,
      );

      const whitespaceSeparated =
          'target=https%3A%2F%2Fexample.org actor=alice%40corp.com';
      expect(
        formatDiagnosticExcerpt(whitespaceSeparated, maxCodeUnits: 256),
        whitespaceSeparated,
      );
    });

    test('redacts credentials prior to maxCodeUnits truncation and preserves surrogate pairs and Bidi_Control escaping', () {
      // Truncated mid-password in percent-encoded authority:
      final longToken = 'secret_' * 20;
      final url =
          'https://store.example/gsp?graph=https%3A%2F%2Fadmin%3A$longToken%40vault.example%2Fg';
      final truncated = formatDiagnosticExcerpt(url, maxCodeUnits: 60);
      expect(truncated, isNot(contains('admin')));
      expect(truncated, isNot(contains('secret_')));
      expect(truncated, 'https://store.example/gsp?graph=https%3A%2F%2F***...');

      // Escapes all 12 Bidi_Control characters, ASCII/C1 controls, and unpaired surrogates:
      final hostile =
          'err \u202Espoof\u2066\u061C\u0000\u0085${String.fromCharCode(0xD800)}';
      final formatted = formatDiagnosticExcerpt(hostile);
      expect(formatted, r'err \u202Espoof\u2066\u061C\u0000\u0085\uD800');

      // Does not split valid supplementary surrogate pairs at maxCodeUnits boundary:
      final emojiAtBoundary = '${'a' * 9}\u{1F600}tail';
      final clipped = formatDiagnosticExcerpt(
        emojiAtBoundary,
        maxCodeUnits: 10,
      );
      expect(clipped, '${'a' * 9}\u{1F600}...');

      expect(formatDiagnosticExcerpt(''), '');
      expect(formatDiagnosticExcerpt('abc', maxCodeUnits: 0), '');
    });
  });
}
