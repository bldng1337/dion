import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

const _nonceLength = 32;

Uint8List _sha256(List<int> input) =>
    Digest('SHA-256').process(Uint8List.fromList(input));

Uint8List pairingNonce() {
  final random = Random.secure();
  return Uint8List.fromList(
    List.generate(_nonceLength, (_) => random.nextInt(256)),
  );
}

/// Commitment the initiator sends before it learns the responder's nonce, so
/// it cannot pick its own nonce to steer the code.
String pairingCommitment(Uint8List nonce) =>
    base64.encode(_sha256([...utf8.encode('dion-pair-commit-v1'), ...nonce]));

bool isValidPairingNonce(Uint8List nonce) => nonce.length == _nonceLength;

/// The six digit code both users compare. Neither side can choose it: the
/// initiator commits to its nonce before seeing the responder's, and the
/// responder reveals its nonce before seeing the initiator's. An attacker
/// relaying with its own certificates therefore gets one guess per attempt
/// instead of grinding certificates until both codes collide.
int sasCode({
  required String initiatorFingerprint,
  required String responderFingerprint,
  required Uint8List initiatorNonce,
  required Uint8List responderNonce,
}) {
  final digest = _sha256([
    ...utf8.encode('dion-pair-sas-v1'),
    ...utf8.encode(initiatorFingerprint),
    0,
    ...utf8.encode(responderFingerprint),
    0,
    ...initiatorNonce,
    ...responderNonce,
  ]);
  var value = 0;
  for (var i = 0; i < 6; i++) {
    value = (value << 8) | digest[i];
  }
  return value % 1000000;
}

String sasCodeString({
  required String initiatorFingerprint,
  required String responderFingerprint,
  required Uint8List initiatorNonce,
  required Uint8List responderNonce,
}) => sasCode(
  initiatorFingerprint: initiatorFingerprint,
  responderFingerprint: responderFingerprint,
  initiatorNonce: initiatorNonce,
  responderNonce: responderNonce,
).toString().padLeft(6, '0');
