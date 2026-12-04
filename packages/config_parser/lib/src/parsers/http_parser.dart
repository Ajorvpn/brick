// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core_domain/core_domain.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

import '../config_parse_error.dart';
import '../defensive_parser_utils.dart';
import 'uri_parsing_support.dart';

/// Parses an `https://` TLS proxy URI into an [HttpOutbound].
///
/// Shape: `https://[user:pass@]<host>:<port>[/]?[allowInsecure=1][&sni=<host>]#<remark>`
///
/// Strict anti-collision rules prevent normal websites or subscription URLs
/// from ever being misclassified as proxy servers:
///  * Plaintext `http://` is always rejected.
///  * An explicit numeric port (`1..65535`) is required in the authority.
///  * The path must be empty or `/`.
///  * Non-public IP literals (loopback, RFC1918, link-local, CGNAT, ULA,
///    unspecified, multicast, and IPv4-mapped non-public IPv6) are rejected.
///  * At least one explicit proxy signal is required: either the host is a
///    valid public IPv4/IPv6 literal, OR the host is a valid domain accompanied
///    by an `allowInsecure`/`insecure` query parameter or `user:pass@` userinfo.
///
/// Pure and deterministic: no clock, no randomness, no I/O (SECURITY.md §5).
Result<OutboundConfig, ConfigParseError> parseHttpProxyUri(String uri) {
  final parsed = safeUriParse(uri, field: 'http uri');
  if (parsed case Err(:final error)) {
    return Err(error);
  }
  final value = (parsed as Ok<Uri, ConfigParseError>).value;

  if (value.scheme.toLowerCase() != 'https') {
    return Err(UnsupportedSchemeError(value.scheme));
  }

  final rawHost = value.host;
  if (rawHost.isEmpty) {
    return Err(MissingRequiredFieldError('server'));
  }
  final host = _stripIpv6Brackets(rawHost);
  final hostCheck = validateHost(host, 'server');
  if (hostCheck case Err(:final error)) {
    return Err(error);
  }

  if (!_hasExplicitAuthorityPort(uri)) {
    return Err(MissingRequiredFieldError('port'));
  }
  final portCheck = parsePort('${value.port}', 'port');
  if (portCheck case Err(:final error)) {
    return Err(error);
  }
  final port = (portCheck as Ok<int, ConfigParseError>).value;

  if (value.path.isNotEmpty && value.path != '/') {
    return Err(InvalidFieldValueError('path', 'must be empty or /'));
  }

  final rawUserInfo = value.userInfo;
  String? username;
  String? password;
  var hasUserPassPair = false;
  if (rawUserInfo.isNotEmpty) {
    final colon = rawUserInfo.indexOf(':');
    if (colon == -1) {
      final decodedUser = percentDecodeOrRaw(rawUserInfo);
      if (decodedUser.isNotEmpty) {
        username = decodedUser;
      }
    } else {
      final decodedUser = percentDecodeOrRaw(rawUserInfo.substring(0, colon));
      final decodedPass = percentDecodeOrRaw(rawUserInfo.substring(colon + 1));
      if (decodedUser.isNotEmpty) {
        username = decodedUser;
      }
      if (decodedPass.isNotEmpty) {
        password = decodedPass;
      }
      hasUserPassPair = username != null && password != null;
    }
  }

  final query = safeQueryParameters(value);
  var hasInsecureParam = false;
  var allowInsecure = false;
  String? serverName;

  for (final entry in query.entries) {
    final key = entry.key.trim().toLowerCase();
    final val = entry.value.trim();
    if (kInsecureTlsQueryParameters.contains(key)) {
      final boolFlag = _parseBoolFlag(val);
      if (boolFlag == null) {
        return Err(
          InvalidFieldValueError(
            'allowInsecure',
            'expected 1, true, 0, or false',
          ),
        );
      }
      hasInsecureParam = true;
      allowInsecure = boolFlag;
    } else if (key == 'sni' || key == 'servername') {
      if (val.isNotEmpty) {
        final sniCheck = validateHost(val, 'sni');
        if (sniCheck case Err(:final error)) {
          return Err(error);
        }
        serverName = val;
      }
    }
  }

  final ipKind = _classifyIpLiteral(host);
  switch (ipKind) {
    case _IpClassification.nonPublicIp:
      return Err(
        InvalidFieldValueError('server', 'non-public IP address is rejected'),
      );
    case _IpClassification.publicIp:
      break;
    case _IpClassification.notIp:
      if (!_isPlausibleDomain(host)) {
        return Err(InvalidFieldValueError('server', 'invalid domain host'));
      }
      if (!hasInsecureParam && !hasUserPassPair) {
        return Err(
          MissingRequiredFieldError('proxy indicator (allowInsecure or auth)'),
        );
      }
  }

  return Ok<OutboundConfig, ConfigParseError>(
    HttpOutbound(
      server: host,
      serverPort: port,
      tlsEnabled: true,
      allowInsecure: allowInsecure,
      serverName: serverName,
      username: username,
      password: password,
    ),
  );
}

/// The user-visible label carried in the URI fragment, or `host:port`.
String parseHttpProxyRemark(String uri) {
  final parsed = safeUriParse(uri, field: 'http uri');
  if (parsed is Err) {
    return '';
  }
  final value = (parsed as Ok<Uri, ConfigParseError>).value;
  final remark = decodeRemark(value);
  if (remark.isNotEmpty) {
    return remark;
  }
  final formattedHost = value.host.contains(':')
      ? '[${value.host}]'
      : value.host;
  return _hasExplicitAuthorityPort(uri)
      ? '$formattedHost:${value.port}'
      : formattedHost;
}

String _stripIpv6Brackets(String host) {
  if (host.startsWith('[') && host.endsWith(']') && host.length > 2) {
    return host.substring(1, host.length - 1);
  }
  return host;
}

bool _hasExplicitAuthorityPort(String uri) {
  final schemeSep = uri.indexOf('://');
  if (schemeSep == -1) return false;
  final afterScheme = uri.substring(schemeSep + 3);
  var end = afterScheme.length;
  for (final delimiter in const ['/', '?', '#']) {
    final idx = afterScheme.indexOf(delimiter);
    if (idx != -1 && idx < end) {
      end = idx;
    }
  }
  var authority = afterScheme.substring(0, end);
  final atIdx = authority.lastIndexOf('@');
  if (atIdx != -1) {
    authority = authority.substring(atIdx + 1);
  }
  if (authority.isEmpty) return false;
  if (authority.startsWith('[')) {
    final closeBracket = authority.indexOf(']');
    if (closeBracket == -1) return false;
    final rest = authority.substring(closeBracket + 1);
    return rest.startsWith(':') && rest.length > 1;
  }
  final colon = authority.lastIndexOf(':');
  return colon != -1 && colon < authority.length - 1;
}

bool? _parseBoolFlag(String value) {
  switch (value.toLowerCase()) {
    case '1':
    case 'true':
      return true;
    case '0':
    case 'false':
      return false;
    default:
      return null;
  }
}

enum _IpClassification { publicIp, nonPublicIp, notIp }

_IpClassification _classifyIpLiteral(String host) {
  try {
    final ipv4 = Uri.parseIPv4Address(host);
    return _isPublicIpv4Bytes(ipv4)
        ? _IpClassification.publicIp
        : _IpClassification.nonPublicIp;
  } on FormatException {
    // Not IPv4.
  }

  try {
    final ipv6 = Uri.parseIPv6Address(host);
    return _isPublicIpv6Bytes(ipv6)
        ? _IpClassification.publicIp
        : _IpClassification.nonPublicIp;
  } on FormatException {
    // Not IPv6.
  }

  return _IpClassification.notIp;
}

bool _isPublicIpv4Bytes(List<int> b) {
  if (b.length != 4) return false;
  final a = b[0];
  final second = b[1];

  // 0.0.0.0/8 ("this network")
  if (a == 0) return false;
  // 10.0.0.0/8 (RFC1918 private)
  if (a == 10) return false;
  // 100.64.0.0/10 (CGNAT RFC6598)
  if (a == 100 && second >= 64 && second <= 127) return false;
  // 127.0.0.0/8 (loopback)
  if (a == 127) return false;
  // 169.254.0.0/16 (link-local)
  if (a == 169 && second == 254) return false;
  // 172.16.0.0/12 (RFC1918 private)
  if (a == 172 && second >= 16 && second <= 31) return false;
  // 192.168.0.0/16 (RFC1918 private)
  if (a == 192 && second == 168) return false;
  // 224.0.0.0/4 (multicast) and 240.0.0.0/4 (reserved / broadcast)
  if (a >= 224) return false;

  return true;
}

bool _isPublicIpv6Bytes(List<int> b) {
  if (b.length != 16) return false;

  var allZero = true;
  for (var i = 0; i < 15; i++) {
    if (b[i] != 0) {
      allZero = false;
      break;
    }
  }
  // :: (unspecified) and ::1 (loopback)
  if (allZero && (b[15] == 0 || b[15] == 1)) {
    return false;
  }

  // fc00::/7 (Unique Local Addresses)
  if ((b[0] & 0xfe) == 0xfc) return false;

  // fe80::/10 (Link-Local)
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return false;

  // ff00::/8 (Multicast)
  if (b[0] == 0xff) return false;

  // ::ffff:0:0/96 (IPv4-mapped IPv6)
  var isIpv4Mapped = true;
  for (var i = 0; i < 10; i++) {
    if (b[i] != 0) {
      isIpv4Mapped = false;
      break;
    }
  }
  if (isIpv4Mapped && b[10] == 0xff && b[11] == 0xff) {
    return _isPublicIpv4Bytes(b.sublist(12, 16));
  }

  return true;
}

bool _isPlausibleDomain(String host) {
  final lower = host.toLowerCase();
  if (lower == 'localhost' || lower.endsWith('.local')) {
    return false;
  }
  if (lower.startsWith('.') || lower.endsWith('.') || lower.contains('..')) {
    return false;
  }
  if (lower.contains(r'\') || lower.contains('@')) {
    return false;
  }
  return lower.contains('.');
}
