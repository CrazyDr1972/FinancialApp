import 'dart:math';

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
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
