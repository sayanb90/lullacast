import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

final _random = Random.secure();

Uint8List randomBytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

/// What the Station's QR code carries: where to reach it, and the secret that
/// proves both phones saw the same code. The secret never travels over the
/// network.
class Pairing {
  Pairing({
    required this.hosts,
    required this.port,
    required this.stationId,
    required this.secret,
    required this.profileId,
  });

  static const version = 1;
  static const _secretLength = 32;

  static Uint8List newSecret() => randomBytes(_secretLength);

  final List<String> hosts;
  final int port;
  final String stationId;
  final Uint8List secret;
  final String profileId;

  String encode() => Uri(
    scheme: 'lullacast',
    host: 'pair',
    queryParameters: {
      'v': '$version',
      'h': hosts.join(','),
      'p': '$port',
      's': stationId,
      'k': base64Url.encode(secret),
      'f': profileId,
    },
  ).toString();

  /// Throws a [FormatException] whose message can be shown to the user.
  static Pairing parse(String text) {
    const notOurs = FormatException('This is not a Lullacast code.');
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != 'lullacast' || uri.host != 'pair') {
      throw notOurs;
    }
    final q = uri.queryParameters;
    final v = int.tryParse(q['v'] ?? '');
    if (v == null) throw notOurs;
    if (v > version) {
      throw const FormatException(
        'This code is from a newer Lullacast. Update the app on this phone.',
      );
    }
    final hosts = (q['h'] ?? '').split(',').where((h) => h.isNotEmpty).toList();
    final port = int.tryParse(q['p'] ?? '');
    final stationId = q['s'] ?? '';
    final Uint8List secret;
    try {
      secret = base64Url.decode(q['k'] ?? '');
    } on FormatException {
      throw notOurs;
    }
    if (hosts.isEmpty ||
        port == null ||
        port < 1 ||
        port > 65535 ||
        stationId.isEmpty ||
        secret.length != _secretLength) {
      throw notOurs;
    }
    return Pairing(
      hosts: hosts,
      port: port,
      stationId: stationId,
      secret: secret,
      profileId: q['f'] ?? '',
    );
  }
}
