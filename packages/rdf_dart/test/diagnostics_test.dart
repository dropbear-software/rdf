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

      // Literal // authority scan stops at ASCII space and tab:
      const literalSpaceEmail =
          'Failed to contact http://other.example for alice@example.org';
      expect(
        formatDiagnosticExcerpt(literalSpaceEmail, maxCodeUnits: 256),
        literalSpaceEmail,
      );
      const literalTabEmail = 'Failed\thttp://other.example\talice@example.org';
      expect(
        formatDiagnosticExcerpt(literalTabEmail, maxCodeUnits: 256),
        r'Failed\u0009http://other.example\u0009alice@example.org',
      );

      // Percent-encoded %2F%2F authority scan stops at '+', '%09', '%0A', '%0D',
      // '%20', '%22', '%27', '%3C', and '%3E' (case-insensitively):
      const sparqlExcerpt =
          'query=SELECT+%2A+WHERE+%7B+%3Chttps%3A%2F%2Fexample.org%2Fid%3E%20%22alice%40example.org%22+%7D';
      expect(
        formatDiagnosticExcerpt(sparqlExcerpt, maxCodeUnits: 256),
        sparqlExcerpt,
      );

      for (final delim in <String>[
        '+',
        '%09',
        '%0A',
        '%0a',
        '%0D',
        '%0d',
        '%20',
        '%22',
        '%27',
        '%3C',
        '%3c',
        '%3E',
        '%3e',
      ]) {
        final sample = 'https%3A%2F%2Fexample.org${delim}alice%40example.org';
        expect(
          formatDiagnosticExcerpt(sample, maxCodeUnits: 256),
          sample,
          reason:
              'Expected delimiter $delim to terminate %2F%2F authority scan',
        );
      }

      // True percent-encoded credentials still redact cleanly:
      expect(
        formatDiagnosticExcerpt(
          'https%3A%2F%2Fuser%3Apass%40example.org%2Fsparql',
          maxCodeUnits: 256,
        ),
        'https%3A%2F%2F***%40example.org%2Fsparql',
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

  group('publicly exported diagnostics helpers', () {
    test('findUnpairedSurrogateOffset detects lone high and low surrogates and accepts valid pairs', () {
      expect(findUnpairedSurrogateOffset('hello \u{1F600} world'), -1);
      expect(
        findUnpairedSurrogateOffset('a${String.fromCharCode(0xD800)}b'),
        1,
      );
      expect(
        findUnpairedSurrogateOffset('xy${String.fromCharCode(0xDC00)}'),
        2,
      );
    });

    test('writeNTriplesString escapes ECHAR controls/quotes/backslashes and UCHAR Bidi_Control', () {
      final buf = StringBuffer();
      writeNTriplesString(buf, 'a\b\t\n\f\r"\\\u202E\u{1F600}');
      expect(buf.toString(), '"a\\b\\t\\n\\f\\r\\"\\\\\\u202E\u{1F600}"');
    });
  });
}
