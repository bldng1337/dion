import 'dart:convert';

// v3: metis sync protocol v2 (cursor pagination in /querySyncData, HLC-guarded
// push). A v2 peer cannot parse v3 requests (it would read a missing offset),
// so the header gate plus metis's repo version check keep them from talking.
const int dionSyncProtocolVersion = 3;

const String dionSyncMdnsService = '_dionsync._tcp';

const String protocolVersionHeader = 'Dion-Protocol-Version';

/// Carries the sender's current display name (base64url-encoded UTF-8) on mTLS
/// requests and responses so paired devices stay in sync after a rename.
const String deviceNameHeader = 'Dion-Device-Name';

String encodeDeviceNameHeader(String name) =>
    base64Url.encode(utf8.encode(name));

String? decodeDeviceNameHeader(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = utf8.decode(base64Url.decode(raw)).trim();
    return decoded.isEmpty ? null : decoded;
  } on FormatException {
    return null;
  }
}

/// Every dion node listens for sync on this tailnet port; there is no mDNS on
/// a tailnet to advertise a random one.
const int dionSyncTailnetPort = 47630;

/// Hostname prefix of dion's embedded tailnet nodes. Discovery only probes
/// nodes carrying it so it never knocks on unrelated devices of the tailnet.
const String dionTailnetHostPrefix = 'dion-';

class MdnsTxt {
  static const String id = 'id';
  static const String name = 'name';
  static const String pv = 'pv';
  static const String fp = 'fp';
}

/// Description of an installed extension exchanged between paired devices so
/// both sides can install what they are missing. [url] is the location the
/// extension can be (re-)installed from, [repo] the repo it was discovered
/// through, if any.
class ExtensionSyncInfo {
  final String id;
  final String name;
  final String version;
  final String url;
  final String? repo;

  /// Only https locations are accepted from peers: a paired peer must never
  /// make this device run code from a local file path it chose, or from a
  /// plain http location anyone on the path can rewrite.
  bool get hasRemoteLocation {
    final scheme = Uri.tryParse(url)?.scheme;
    return url.isNotEmpty && scheme == 'https';
  }

  const ExtensionSyncInfo({
    required this.id,
    required this.name,
    required this.version,
    required this.url,
    this.repo,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'url': url,
    if (repo != null) 'repo': repo,
  };

  factory ExtensionSyncInfo.fromJson(Map<String, dynamic> json) =>
      ExtensionSyncInfo(
        id: json['id'] as String,
        name: json['name'] as String? ?? '',
        version: json['version'] as String? ?? '',
        url: json['url'] as String? ?? '',
        repo: json['repo'] as String?,
      );

  String encode() => jsonEncode(toJson());

  factory ExtensionSyncInfo.decode(String body) =>
      ExtensionSyncInfo.fromJson(jsonDecode(body) as Map<String, dynamic>);
}

class DeviceInfo {
  final String deviceId;
  final String name;
  final int protocolVersion;
  final String certPem;
  final String fingerprint;

  const DeviceInfo({
    required this.deviceId,
    required this.name,
    required this.protocolVersion,
    required this.certPem,
    required this.fingerprint,
  });

  Map<String, dynamic> toJson() => {
    'deviceId': deviceId,
    'name': name,
    'protocolVersion': protocolVersion,
    'certPem': certPem,
    'fingerprint': fingerprint,
  };

  factory DeviceInfo.fromJson(Map<String, dynamic> json) => DeviceInfo(
    deviceId: json['deviceId'] as String,
    name: json['name'] as String,
    protocolVersion: json['protocolVersion'] as int,
    certPem: json['certPem'] as String,
    fingerprint: json['fingerprint'] as String,
  );

  String encode() => jsonEncode(toJson());

  factory DeviceInfo.decode(String body) =>
      DeviceInfo.fromJson(jsonDecode(body) as Map<String, dynamic>);
}

/// Body of the [/pair/init] request (A => B) and [/pair/init] response (B => A).
///
/// On the request, [commitment] is A's commitment to its pairing nonce (see
/// `pairingCommitment`), and [signature] is A's RSA signature over
/// `canonicalPairingTbs(info, commitment)`: proof that the sender holds the
/// private key for [DeviceInfo.certPem], since the pairing client does not
/// present a TLS client certificate.
///
/// On the response, [sessionId] identifies the pairing session B created,
/// [nonce] is B's pairing nonce (base64) and [info] is B's [DeviceInfo].
class PairInitMessage {
  final DeviceInfo info;
  final String? sessionId;
  final String? signature;
  final String? commitment;
  final String? nonce;

  const PairInitMessage({
    required this.info,
    this.sessionId,
    this.signature,
    this.commitment,
    this.nonce,
  });

  Map<String, dynamic> toJson() => {
    'info': info.toJson(),
    if (sessionId != null) 'sessionId': sessionId,
    if (signature != null) 'signature': signature,
    if (commitment != null) 'commitment': commitment,
    if (nonce != null) 'nonce': nonce,
  };

  factory PairInitMessage.fromJson(Map<String, dynamic> json) =>
      PairInitMessage(
        info: DeviceInfo.fromJson(json['info'] as Map<String, dynamic>),
        sessionId: json['sessionId'] as String?,
        signature: json['signature'] as String?,
        commitment: json['commitment'] as String?,
        nonce: json['nonce'] as String?,
      );

  String encode() => jsonEncode(toJson());

  factory PairInitMessage.decode(String body) =>
      PairInitMessage.fromJson(jsonDecode(body) as Map<String, dynamic>);
}

/// Body of the [/pair/reveal] request (A => B): A opens the commitment it sent
/// on [/pair/init] once it has B's nonce, and both sides can show the code.
class PairRevealMessage {
  final String sessionId;
  final String nonce;

  const PairRevealMessage({required this.sessionId, required this.nonce});

  Map<String, dynamic> toJson() => {'sessionId': sessionId, 'nonce': nonce};

  factory PairRevealMessage.fromJson(Map<String, dynamic> json) =>
      PairRevealMessage(
        sessionId: json['sessionId'] as String,
        nonce: json['nonce'] as String,
      );

  String encode() => jsonEncode(toJson());
}

/// Body of the [/pair/confirm] request (A => B).
///
/// When [accept] is set, [signature] is the initiator's RSA signature over
/// `canonicalPairingConfirmTbs`, proving continued possession of the private
/// key for the cert bound to the pairing session. A decline carries none.
class PairConfirmMessage {
  final String sessionId;
  final bool accept;
  final String? signature;

  const PairConfirmMessage({
    required this.sessionId,
    required this.accept,
    this.signature,
  });

  Map<String, dynamic> toJson() => {
    'sessionId': sessionId,
    'accept': accept,
    if (signature != null) 'signature': signature,
  };

  factory PairConfirmMessage.fromJson(Map<String, dynamic> json) =>
      PairConfirmMessage(
        sessionId: json['sessionId'] as String,
        accept: json['accept'] as bool,
        signature: json['signature'] as String?,
      );

  String encode() => jsonEncode(toJson());

  factory PairConfirmMessage.decode(String body) =>
      PairConfirmMessage.fromJson(jsonDecode(body) as Map<String, dynamic>);
}

/// Body of the [/pair/confirm] response (B => A).
class PairConfirmResult {
  final bool paired;
  final String? error;

  const PairConfirmResult({required this.paired, this.error});

  Map<String, dynamic> toJson() => {
    'paired': paired,
    if (error != null) 'error': error,
  };

  factory PairConfirmResult.fromJson(Map<String, dynamic> json) =>
      PairConfirmResult(
        paired: json['paired'] as bool,
        error: json['error'] as String?,
      );

  String encode() => jsonEncode(toJson());

  factory PairConfirmResult.decode(String body) =>
      PairConfirmResult.fromJson(jsonDecode(body) as Map<String, dynamic>);
}
