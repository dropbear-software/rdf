/// Outbound HTTP/HTTPS URL normalization, `#fragment` stripping, scheme and
/// HTTPS-downgrade enforcement, and syntactic host/IPv4/IPv6 private-network
/// classification for `HttpDocumentLoader`.
library;

import 'package:iri/iri.dart';

import '../exception.dart';

/// Returns [url] with any `#fragment` component removed, or [url] unchanged
/// when `!url.hasFragment`.
Iri stripIriFragment(Iri url) {
  if (!url.hasFragment) {
    return url;
  }
  final hashIndex = url.value.indexOf('#');
  return hashIndex < 0 ? url : Iri.parse(url.value, 0, hashIndex);
}

/// Validates fragment-stripped [url] against outbound scheme, HTTPS-downgrade,
/// credential, syntactic private-network, and custom [allowUrl] rules, and
/// converts it into a wire `dart:core` [Uri].
///
/// Throws a redacted [JsonLdProcessingException] with
/// [JsonLdErrorCode.loadingDocumentFailed] when [url] violates any policy rule
/// or cannot be represented as an ASCII RFC 3986 wire [Uri].
Uri validateAndConvertHttpRequestUrl(
  Iri url, {
  required bool allowInsecureHttp,
  required bool disallowHttpForDowngrade,
  required bool allowPrivateNetworkLiterals,
  required bool Function(Iri url)? allowUrl,
  int? httpStatusCode,
}) {
  final stripped = stripIriFragment(url);
  final scheme = stripped.scheme.toLowerCase();

  if (scheme == 'http') {
    if (disallowHttpForDowngrade) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.loadingDocumentFailed,
        message:
            'HTTPS-to-HTTP downgrade across redirect or alternate link is '
            'forbidden (allowInsecureHttp does not permit downgrades)',
        documentUrl: stripped.value,
        httpStatusCode: httpStatusCode,
      );
    }
    if (!allowInsecureHttp) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.loadingDocumentFailed,
        message:
            'Insecure HTTP URL rejected by outbound URL policy '
            '(set allowInsecureHttp: true to permit http:// requests)',
        documentUrl: stripped.value,
        httpStatusCode: httpStatusCode,
      );
    }
  } else if (scheme != 'https') {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message:
          'Unsupported URL scheme for HTTP document loader '
          '(configure allowInsecureHttp if http:// access is intended)',
      documentUrl: stripped.value,
      httpStatusCode: httpStatusCode,
    );
  }

  if (stripped.hasUserInfo) {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message:
          'URL userinfo credentials are not permitted in HTTP document '
          'loader requests',
      documentUrl: stripped.value,
      httpStatusCode: httpStatusCode,
    );
  }

  final rawHost = stripped.host;
  if (rawHost == null || rawHost.isEmpty) {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message: 'HTTP document URL is missing a host authority',
      documentUrl: stripped.value,
      httpStatusCode: httpStatusCode,
    );
  }

  // Reject percent-encoded characters in unbracketed hosts unconditionally
  // before converting to Uri so percent-encoded loopback/IMDS octets or
  // `localhost` spellings never normalize into private targets.
  if (!rawHost.startsWith('[') && rawHost.contains('%')) {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message:
          'Percent-encoded characters in unbracketed URL host are not '
          'permitted (allowPrivateNetworkLiterals)',
      documentUrl: stripped.value,
      httpStatusCode: httpStatusCode,
    );
  }

  final Uri wireUri;
  try {
    wireUri = stripped.toUri();
  } on UnsupportedError {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message:
          'URL host, IPv6 zone identifier, or port cannot be converted to an '
          'ASCII wire HTTP URI',
      documentUrl: stripped.value,
      httpStatusCode: httpStatusCode,
    );
  } on ArgumentError {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message: 'Invalid HTTP request URI',
      documentUrl: stripped.value,
      httpStatusCode: httpStatusCode,
    );
  } on FormatException {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message: 'Invalid HTTP request URI syntax',
      documentUrl: stripped.value,
      httpStatusCode: httpStatusCode,
    );
  }

  final wireHost = wireUri.host;
  if (wireHost.isEmpty) {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message: 'HTTP document URI has an empty host',
      documentUrl: stripped.value,
      httpStatusCode: httpStatusCode,
    );
  }

  if (!allowPrivateNetworkLiterals &&
      _isBlockedPrivateOrSpecialHost(wireHost)) {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message:
          'Private, loopback, or special-purpose network host rejected by '
          'outbound URL policy (set allowPrivateNetworkLiterals: true only '
          'for trusted local endpoints)',
      documentUrl: stripped.value,
      httpStatusCode: httpStatusCode,
    );
  }

  if (allowUrl != null && !allowUrl(stripped)) {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message: 'URL rejected by custom allowUrl policy predicate',
      documentUrl: stripped.value,
      httpStatusCode: httpStatusCode,
    );
  }

  return wireUri;
}

/// Returns `true` when `wireUri.host` (with enclosing `[` and `]` already
/// stripped by `dart:core` [Uri.host]) syntactically names a non-globally-
/// reachable IPv4/IPv6 literal, `localhost` domain, or numeric IPv4 `reg-name`.
bool _isBlockedPrivateOrSpecialHost(String wireHost) {
  if (wireHost.contains(':')) {
    return _isBlockedIpv6Host(wireHost);
  }

  var normalized = wireHost.toLowerCase();
  while (normalized.endsWith('.')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  if (normalized.isEmpty ||
      normalized == 'localhost' ||
      normalized.endsWith('.localhost')) {
    return true;
  }

  if (_isStrictDecOctetIpv4(normalized)) {
    final List<int> octets;
    try {
      octets = Uri.parseIPv4Address(normalized);
    } on FormatException {
      return true;
    }
    return _isBlockedIpv4Octets(octets[0], octets[1], octets[2], octets[3]);
  }

  // Block non-standard numeric/octal/hex/shorthand IPv4 `reg-name` forms
  // (`0177.0.0.1`, `012.0.0.1`, `2130706433`, `0x7f.1`, `127.1`) where the
  // final dot-separated label begins with an ASCII digit or `0x`/`0X`.
  final lastDot = normalized.lastIndexOf('.');
  final finalLabel = lastDot < 0
      ? normalized
      : normalized.substring(lastDot + 1);
  if (finalLabel.isEmpty) {
    return true;
  }
  final firstCu = finalLabel.codeUnitAt(0);
  return (firstCu >= 0x30 && firstCu <= 0x39) || finalLabel.startsWith('0x');
}

/// Returns `true` strictly when [host] consists of four dot-separated RFC 3986
/// `dec-octet` labels (`0..255` with no multi-digit label starting with `'0'`).
bool _isStrictDecOctetIpv4(String host) {
  final parts = host.split('.');
  if (parts.length != 4) {
    return false;
  }
  for (var i = 0; i < 4; i++) {
    final part = parts[i];
    if (part.isEmpty || part.length > 3) {
      return false;
    }
    if (part.length > 1 && part.codeUnitAt(0) == 0x30) {
      return false;
    }
    var value = 0;
    for (var j = 0; j < part.length; j++) {
      final cu = part.codeUnitAt(j);
      if (cu < 0x30 || cu > 0x39) {
        return false;
      }
      value = value * 10 + (cu - 0x30);
    }
    if (value > 255) {
      return false;
    }
  }
  return true;
}

/// Classifies a 16-byte IPv6 address against IANA Special-Purpose IPv6 ranges
/// and embedded IPv4 transition prefixes (IPv4-mapped, SIIT, IPv4-compatible,
/// Well-Known NAT64, 6to4, and Teredo).
bool _isBlockedIpv6Host(String ipv6Host) {
  final List<int> b;
  try {
    b = Uri.parseIPv6Address(ipv6Host);
  } on FormatException {
    return true;
  }

  // `::/128` (Unspecified) and `::1/128` (Loopback), plus `::/96`
  // IPv4-compatible addresses (`0:0:0:0:0:0:w.x.y.z`):
  if (_allZero(b, 0, 12)) {
    if (b[12] == 0 && b[13] == 0 && b[14] == 0 && (b[15] == 0 || b[15] == 1)) {
      return true;
    }
    return _isBlockedIpv4Octets(b[12], b[13], b[14], b[15]);
  }

  // `::ffff:0:0/96` (IPv4-mapped IPv6):
  if (_allZero(b, 0, 10) && b[10] == 0xff && b[11] == 0xff) {
    return _isBlockedIpv4Octets(b[12], b[13], b[14], b[15]);
  }

  // `::ffff:0:0:0/96` (SIIT IPv4-translated IPv6, RFC 2765):
  if (_allZero(b, 0, 8) &&
      b[8] == 0xff &&
      b[9] == 0xff &&
      b[10] == 0x00 &&
      b[11] == 0x00) {
    return _isBlockedIpv4Octets(b[12], b[13], b[14], b[15]);
  }

  // `64:ff9b::/96` (Well-Known NAT64, RFC 6052) and `64:ff9b:1::/48`
  // (Local-Use NAT64, RFC 8215 — blocking all `/48`, `/56`, `/64`, `/96` layouts):
  if (b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b) {
    if (b[4] == 0x00 && b[5] == 0x01) {
      return true;
    }
    if (_allZero(b, 4, 12)) {
      return _isBlockedIpv4Octets(b[12], b[13], b[14], b[15]);
    }
  }

  // `100::/64` (Discard-Only, RFC 6666):
  if (b[0] == 0x01 && b[1] == 0x00 && _allZero(b, 2, 8)) {
    return true;
  }

  // `2001::/16` sub-allocations:
  if (b[0] == 0x20 && b[1] == 0x01) {
    // `2001:0000::/32` (Teredo, RFC 4380): check both Teredo server IPv4
    // (`b[4..7]`) and XOR-inverted client IPv4 (`b[12..15] ^ 0xff`).
    if (b[2] == 0x00 && b[3] == 0x00) {
      if (_isBlockedIpv4Octets(b[4], b[5], b[6], b[7]) ||
          _isBlockedIpv4Octets(
            b[12] ^ 0xff,
            b[13] ^ 0xff,
            b[14] ^ 0xff,
            b[15] ^ 0xff,
          )) {
        return true;
      }
    }
    // `2001:2::/48` (`2001:0002:0000::/48`, Benchmarking, RFC 5180):
    if (b[2] == 0x00 && b[3] == 0x02 && b[4] == 0x00 && b[5] == 0x00) {
      return true;
    }
    // `2001:db8::/32` (Documentation, RFC 3849):
    if (b[2] == 0x0d && b[3] == 0xb8) {
      return true;
    }
  }

  // `2002::/16` (6to4, RFC 3056 — embedded IPv4 in `b[2..5]`):
  if (b[0] == 0x20 && b[1] == 0x02) {
    if (_isBlockedIpv4Octets(b[2], b[3], b[4], b[5])) {
      return true;
    }
  }

  // `fc00::/7` (Unique Local, RFC 4193):
  if ((b[0] & 0xfe) == 0xfc) {
    return true;
  }

  // `fe80::/10` (Link-Local Unicast, RFC 4291):
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) {
    return true;
  }

  // `ff00::/8` (Multicast, RFC 4291):
  if (b[0] == 0xff) {
    return true;
  }

  return false;
}

bool _allZero(List<int> bytes, int start, int end) {
  for (var i = start; i < end; i++) {
    if (bytes[i] != 0) {
      return false;
    }
  }
  return true;
}

/// Returns `true` when the IPv4 address `b0.b1.b2.b3` falls within an IANA
/// non-globally-reachable Special-Purpose IPv4 Registry block.
bool _isBlockedIpv4Octets(int b0, int b1, int b2, int b3) {
  // 0.0.0.0/8 ("This network")
  if (b0 == 0) {
    return true;
  }
  // 10.0.0.0/8 (RFC 1918 Private-Use)
  if (b0 == 10) {
    return true;
  }
  // 100.64.0.0/10 (RFC 6598 Shared Address Space / CGNAT)
  if (b0 == 100 && (b1 & 0xc0) == 64) {
    return true;
  }
  // 127.0.0.0/8 (Loopback)
  if (b0 == 127) {
    return true;
  }
  // 169.254.0.0/16 (RFC 3927 Link-Local / Cloud IMDS)
  if (b0 == 169 && b1 == 254) {
    return true;
  }
  // 172.16.0.0/12 (RFC 1918 Private-Use)
  if (b0 == 172 && (b1 & 0xf0) == 16) {
    return true;
  }
  // 192.0.0.0/24 (IETF Protocol Assignments) and 192.0.2.0/24 (TEST-NET-1)
  if (b0 == 192 && b1 == 0 && (b2 == 0 || b2 == 2)) {
    return true;
  }
  // 192.168.0.0/16 (RFC 1918 Private-Use)
  if (b0 == 192 && b1 == 168) {
    return true;
  }
  // 198.18.0.0/15 (RFC 2544 Benchmarking)
  if (b0 == 198 && (b1 & 0xfe) == 18) {
    return true;
  }
  // 198.51.100.0/24 (TEST-NET-2)
  if (b0 == 198 && b1 == 51 && b2 == 100) {
    return true;
  }
  // 203.0.113.0/24 (TEST-NET-3)
  if (b0 == 203 && b1 == 0 && b2 == 113) {
    return true;
  }
  // 224.0.0.0/4 (Multicast) and 240.0.0.0/4 (Reserved / Limited Broadcast)
  if (b0 >= 224) {
    return true;
  }
  return false;
}
