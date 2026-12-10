import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

final _random = Random.secure();

/// Generates a random RFC 4122 version 4 UUID, e.g.
/// `3f2b8c1e-9a4d-4f6b-8e2a-1c5d7e9f0a3b`.
///
/// Every record gets one at creation so it can be identified across devices
/// once sync exists.
String newId() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC 4122 variant
  return _format(bytes);
}

String _format(List<int> bytes) {
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Namespace of [stableId] (a fixed random UUID).
const _stableNamespace = [
  0x6f, 0x1c, 0x3a, 0x52, 0x8e, 0x07, 0x4d, 0x2b, //
  0x9a, 0x41, 0x55, 0xc3, 0x0e, 0x7d, 0x92, 0xb6,
];

/// A name-based (RFC 4122 version 5) UUID: the same [name] always gives the
/// same id, on every device.
///
/// Used for records that have no id of their own: entities identified by
/// name and imported YNAB rows, so devices that create or import the same
/// thing agree on its id instead of making duplicates.
String stableId(String name) {
  final digest = sha1.convert([..._stableNamespace, ...utf8.encode(name)]);
  final bytes = digest.bytes.sublist(0, 16);
  bytes[6] = (bytes[6] & 0x0f) | 0x50; // version 5
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC 4122 variant
  return _format(bytes);
}
