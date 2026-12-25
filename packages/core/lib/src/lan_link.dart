import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'messages.dart';
import 'pairing.dart';
import 'signed_frames.dart';

/// Carries connection-setup messages between one Caregiver and the Station.
/// The same-Wi-Fi link below is one implementation; the server will be another.
abstract interface class LinkChannel {
  /// Single subscription. Closes when the other side goes away or sends
  /// anything that fails its signature check.
  Stream<LinkMessage> get messages;
  void send(LinkMessage message);
  Future<void> close();
}

/// Takes the first event off a stream and hands back the rest.
///
/// Not written with `async*`: cancelling one of those waits for its next event,
/// so closing a quiet link would hang.
class _FirstThenRest<T> {
  _FirstThenRest(Stream<T> source) {
    _subscription = source.listen(
      (event) => _first.isCompleted ? _rest.add(event) : _first.complete(event),
      onError: (Object e) =>
          _first.isCompleted ? _rest.addError(e) : _first.completeError(e),
      onDone: () {
        if (!_first.isCompleted) {
          _first.completeError(const SocketException('Closed too early.'));
        }
        _rest.close();
      },
    );
    _rest.onCancel = () => _subscription.cancel();
  }

  final _first = Completer<T>();
  final _rest = StreamController<T>();
  late final StreamSubscription<T> _subscription;

  Future<T> get first => _first.future;
  Stream<T> get rest => _rest.stream;
}

const _handshakeTimeout = Duration(seconds: 10);
const _maxFrameLength = 64 * 1024;

class _SocketChannel implements LinkChannel {
  _SocketChannel(this._socket, this._frames, Stream<Object?> incoming) {
    _subscription = incoming.listen(
      _onFrame,
      onDone: _finish,
      onError: (_) => _finish(),
    );
    _messages.onCancel = close;
  }

  final WebSocket _socket;
  final SignedFrames _frames;
  final _messages = StreamController<LinkMessage>();
  late final StreamSubscription<Object?> _subscription;

  @override
  Stream<LinkMessage> get messages => _messages.stream;

  void _onFrame(Object? frame) {
    try {
      if (frame is! String || frame.length > _maxFrameLength) {
        throw const FormatException('Unexpected frame.');
      }
      _messages.add(LinkMessage.decode(_frames.open(frame)));
    } on FormatException {
      close();
    }
  }

  void _finish() {
    if (!_messages.isClosed) _messages.close();
  }

  @override
  void send(LinkMessage message) {
    if (_socket.readyState == WebSocket.open) {
      _socket.add(_frames.seal(message.encode()));
    }
  }

  @override
  Future<void> close() async {
    _finish();
    await _subscription.cancel();
    // Do not wait for the peer's half of the close: it may be gone.
    unawaited(_socket.close().catchError((_) {}));
  }
}

/// A Caregiver that has proved it holds the pairing secret.
class CaregiverConnection {
  CaregiverConnection(this.name, this.channel, this.messages);
  final String name;
  final LinkChannel channel;

  /// The messages after the [Hello].
  final Stream<LinkMessage> messages;
}

/// Runs on the Station. Caregivers on the same Wi-Fi connect straight to it,
/// so no internet or server is involved.
class LanStation {
  LanStation._(this._server, this._secret) {
    _server.listen(_onRequest, onError: (_) {});
  }

  static Future<LanStation> start({required List<int> secret}) async =>
      LanStation._(await HttpServer.bind(InternetAddress.anyIPv4, 0), secret);

  final HttpServer _server;
  final List<int> _secret;
  final _caregivers = StreamController<CaregiverConnection>();
  final _open = <WebSocket>{};

  int get port => _server.port;
  Stream<CaregiverConnection> get caregivers => _caregivers.stream;

  Future<void> _onRequest(HttpRequest request) async {
    final theirNonce = request.uri.queryParameters['n'] ?? '';
    if (theirNonce.isEmpty || !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    _SocketChannel? channel;
    try {
      final socket = await WebSocketTransformer.upgrade(request);
      _open.add(socket);
      unawaited(socket.done.whenComplete(() => _open.remove(socket)));
      socket.pingInterval = const Duration(seconds: 5);
      final myNonce = base64Url.encode(randomBytes(16));
      socket.add(myNonce);
      channel = _SocketChannel(
        socket,
        SignedFrames(
          secret: _secret,
          session: '$myNonce|$theirNonce',
          role: LinkRole.station,
        ),
        socket,
      );
      // Nothing is allocated for a visitor until its first signed message.
      final split = _FirstThenRest(channel.messages);
      final hello = await split.first.timeout(_handshakeTimeout);
      if (hello is! Hello || _caregivers.isClosed) {
        return await channel.close();
      }
      _caregivers.add(CaregiverConnection(hello.name, channel, split.rest));
    } catch (_) {
      // One bad visitor must never take the Station down.
      await channel?.close();
    }
  }

  Future<void> close() async {
    await _server.close(force: true);
    // The server forgets sockets once they are upgraded, so close them here.
    for (final socket in _open.toList()) {
      unawaited(socket.close());
    }
    unawaited(_caregivers.close());
  }

  /// This phone's addresses on the local network, leaving out mobile data and
  /// VPNs, which another phone on the Wi-Fi cannot reach.
  static Future<List<String>> localAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    const notLocal = [
      'pdp_ip',
      'rmnet',
      'ccmni',
      'utun',
      'tun',
      'ipsec',
      'ppp',
    ];
    return [
      for (final i in interfaces)
        if (!notLocal.any(i.name.toLowerCase().startsWith))
          for (final a in i.addresses)
            if (!a.isLoopback && !a.isLinkLocal) a.address,
    ];
  }
}

/// Runs on the Caregiver. Throws a [SocketException] or [TimeoutException] when
/// none of the Station's addresses answers.
Future<LinkChannel> connectOverLan(
  Pairing pairing, {
  required String name,
  Duration timeout = const Duration(seconds: 4),
}) async {
  Object? lastError;
  for (final host in pairing.hosts) {
    try {
      return await _connect(host, pairing, name, timeout);
    } on Exception catch (e) {
      lastError = e;
    }
  }
  throw lastError ?? const SocketException('The Station has no address.');
}

Future<LinkChannel> _connect(
  String host,
  Pairing pairing,
  String name,
  Duration timeout,
) async {
  final myNonce = base64Url.encode(randomBytes(16));
  final url = Uri(
    scheme: 'ws',
    host: host,
    port: pairing.port,
    path: '/link',
    queryParameters: {'n': myNonce},
  );
  final client = HttpClient()..connectionTimeout = timeout;
  final socket = await WebSocket.connect('$url', customClient: client);
  socket.pingInterval = const Duration(seconds: 5);

  final incoming = _FirstThenRest<Object?>(socket);
  final Object? stationNonce;
  try {
    stationNonce = await incoming.first.timeout(timeout);
  } catch (_) {
    unawaited(socket.close());
    rethrow;
  }
  final channel = _SocketChannel(
    socket,
    SignedFrames(
      secret: pairing.secret,
      session: '$stationNonce|$myNonce',
      role: LinkRole.caregiver,
    ),
    incoming.rest,
  );
  channel.send(Hello(name: name));
  return channel;
}
