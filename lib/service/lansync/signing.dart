import 'dart:convert';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:dionysos/service/lansync/protocol.dart';

Uint8List canonicalPairingTbs(DeviceInfo info, String commitment) {
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'context': 'dion-pair-init-v1',
        'info': info.toJson(),
        'commitment': commitment,
      }),
    ),
  );
}

/// What the initiator signs to accept a pairing: domain separated and bound
/// to the session, both identities and both nonces, so the signature cannot
/// be replayed as any other message or for another session.
Uint8List canonicalPairingConfirmTbs({
  required String sessionId,
  required String initiatorFingerprint,
  required String responderFingerprint,
  required Uint8List initiatorNonce,
  required Uint8List responderNonce,
}) {
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'context': 'dion-pair-confirm-v1',
        'sessionId': sessionId,
        'initiator': initiatorFingerprint,
        'responder': responderFingerprint,
        'initiatorNonce': base64.encode(initiatorNonce),
        'responderNonce': base64.encode(responderNonce),
        'accept': true,
      }),
    ),
  );
}

String signPayload(String privateKeyPem, Uint8List data) {
  final key = CryptoUtils.rsaPrivateKeyFromPem(privateKeyPem);
  final sig = CryptoUtils.rsaSign(key, data);
  return base64.encode(sig);
}

bool verifyPayload(String certPem, Uint8List data, String signatureBase64) {
  try {
    final cert = X509Utils.x509CertificateFromPem(certPem);
    final spkiHex = cert.tbsCertificate?.subjectPublicKeyInfo.bytes;
    if (spkiHex == null) return false;
    final publicKey = CryptoUtils.rsaPublicKeyFromDERBytes(
      HexUtils.decode(spkiHex),
    );
    final signature = base64.decode(signatureBase64);
    return CryptoUtils.rsaVerify(
      publicKey,
      data,
      Uint8List.fromList(signature),
    );
  } catch (_) {
    return false;
  }
}
