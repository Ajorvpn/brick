// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

/// Decodes [bytes] strictly as UTF-8, tolerating only a leading UTF-8 BOM.
///
/// Returns `null` for any invalid byte sequence.
String? decodeStrictUtf8(List<int> bytes) {
  var start = 0;
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    start = 3;
  }
  try {
    return utf8.decode(bytes.sublist(start), allowMalformed: false);
  } on FormatException {
    return null;
  }
}
