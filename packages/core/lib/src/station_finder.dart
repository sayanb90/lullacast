import 'dart:async';
import 'dart:io';

import 'finder_packets.dart';
import 'lan_link.dart';
import 'messages.dart';
import 'pairing.dart';
import 'signed_frames.dart';
import 'sweep_plan.dart';

/// Runs on the Caregiver. Connects like [connectOverLan], and when the Station
/// is not where it was, looks for it on the local network.
///
/// The search sends one small packet (UDP) to one address at a time, never to
/// all of them at once: an iPhone app may do that only with a permission Apple
/// grants case by case. Only the Station can read who is asking or answer, and
/// it stays silent to everybody else. It must then prove itself again on the
/// link, before this phone says its name.
///
/// Keep one finder for as long as the Caregiver runs. It remembers where the
/// Station was last found, and how long it has been searching.
class StationFinder {
  StationFinder(
    this.pairing, {
    required this.name,
    this.finderPort = defaultFinderPort,
    this.timeout = const Duration(seconds: 4),
    this.localAddresses = LanStation.localInterfaceAddresses,
  });

  final Pairing pairing;
  final String name;
  final int finderPort;
  final Duration timeout;
  final Future<List<InterfaceAddress>> Function() localAddresses;

  late final _plan = SweepPlan(pairing.hosts);
  ({String host, int port})? _lastPlace;

  /// This Station has proved itself on a link, so whoever cannot is a stranger.
  bool _provesItself = false;
  _Search? _search;
  bool _stopped = false;

  /// Throws an [Exception] when the Station was not found this time. Call it
  /// again after a short wait: each call goes on where the last one stopped,
  /// and takes some ten seconds or, usually, much less.
  Future<LinkChannel> connect() async {
    if (_search != null) throw StateError('Already searching.');
    if (_stopped) throw const SocketException('Stopped.');
    final search = _search = _Search(this);
    try {
      return await search.run();
    } finally {
      _search = null;
    }
  }

  /// Ends the search. A link that was already handed out stays open.
  void stop() {
    _stopped = true;
    _search?._fail('Stopped.');
  }
}

/// One call of [StationFinder.connect].
class _Search {
  _Search(this._finder);

  /// Time for the Station to answer at an address we know, before trying
  /// anything else.
  static const _headStart = Duration(milliseconds: 500);
  static const _sweepFor = Duration(seconds: 10);

  /// 60 addresses a second. The system holds a packet for some 3 seconds while
  /// it asks who has the address, so about 180 are waiting at any moment.
  static const _tick = Duration(milliseconds: 100);
  static const _perTick = 6;
  static const _knownEvery = Duration(seconds: 1);
  static const _lateAnswers = Duration(seconds: 1);

  /// Limits what a stranger can cause by passing on the Station's answers.
  static const _maxDials = 3;
  static const _maxDialsPerPlace = 3;

  /// An older Station speaks as soon as it has set up its side.
  static const _olderStationSpeaks = Duration(seconds: 10);

  final StationFinder _finder;
  late final _probe = Probe(_finder.pairing.secret);
  late final _udp = UdpPort(InternetAddress.anyIPv4, 0, _onAnswer);
  final _result = Completer<LinkChannel>();
  final _dialling = <({String host, int port})>{};
  final _dials = <({String host, int port}), int>{};
  bool _knownTried = false;

  bool get _over => _result.isCompleted;

  late final _known = {
    ?_finder._lastPlace,
    for (final host in _finder.pairing.hosts)
      (host: host, port: _finder.pairing.port),
  };

  Future<LinkChannel> run() async {
    unawaited(_searchEverywhere());
    try {
      return await _result.future;
    } finally {
      _udp.close();
    }
  }

  Future<void> _searchEverywhere() async {
    try {
      await Future.wait([_dialKnown(), _askAround()]);
      while (!_over && _dialling.isNotEmpty) {
        await Future<void>.delayed(_tick);
      }
      _fail('The Station was not found.');
    } catch (e) {
      _fail('The search failed: $e');
    }
  }

  void _fail(String why) {
    if (!_over) _result.completeError(SocketException(why));
  }

  /// Needed for an older Station, which does not answer probes, and when
  /// something else on the Station's phone has taken the finder port.
  Future<void> _dialKnown() async {
    await Future<void>.delayed(_headStart);
    for (final place in _known) {
      if (_over) break;
      if (!_dialling.contains(place)) {
        await _dial(place, mustProve: _finder._provesItself);
      }
    }
    _knownTried = true;
  }

  Future<void> _askAround() async {
    List<InterfaceAddress> own;
    try {
      own = await _finder.localAddresses();
    } on Exception {
      own = const [];
    }
    final plan = _finder._plan..refresh(own);
    final clock = Stopwatch()..start();
    var knownAt = Duration.zero;
    while (!_over && clock.elapsed < _sweepFor) {
      if (clock.elapsed >= knownAt) {
        knownAt += _knownEvery;
        for (final host in {for (final p in _known) p.host}) {
          await _ask(host);
        }
      }
      if (clock.elapsed >= _headStart) {
        if (plan.next == null && _knownTried) break;
        for (var i = 0; i < _perTick && !_over; i++) {
          final host = plan.next;
          if (host == null || !await _ask(host)) break;
          // The plan starts afresh when the Station is found meanwhile.
          if (!_over) plan.asked();
        }
      }
      if (!_over) await Future<void>.delayed(_tick);
    }
    if (!_over) await Future<void>.delayed(_lateAnswers);
  }

  Future<bool> _ask(String host) async {
    final address = InternetAddress.tryParse(host);
    if (address == null || _over) return true;
    return _udp.send(_probe.bytes, address, _finder.finderPort);
  }

  void _onAnswer(UdpPort _, Datagram answer) {
    if (_over) return;
    final port = _probe.portFrom(answer.data);
    if (port == null) return;
    final place = (host: answer.address.address, port: port);
    // Skipping one is harmless: the Station answers again when asked again.
    if (_dialling.length >= _maxDials ||
        _dialling.contains(place) ||
        (_dials[place] ?? 0) >= _maxDialsPerPlace) {
      return;
    }
    _dials[place] = (_dials[place] ?? 0) + 1;
    unawaited(_dial(place, mustProve: true));
  }

  Future<void> _dial(
    ({String host, int port}) place, {
    required bool mustProve,
  }) async {
    _dialling.add(place);
    LinkChannel? channel;
    try {
      final station = await dialStation(
        place.host,
        place.port,
        _finder.pairing.secret,
        _finder.timeout,
      );
      channel = station.channel;
      if (_over || (mustProve && !station.proven)) return;
      final hello = Hello(name: _finder.name);
      if (station.proven) {
        _finder._provesItself = true;
        channel.send(hello);
      } else {
        // Wait for its first signed message, or a stranger that says nothing
        // could keep the search from ever starting.
        final held = channel = _HeldChannel(channel);
        held.send(hello);
        await held.spoke.timeout(_olderStationSpeaks);
        if (_over) return;
      }
      _finder
        .._lastPlace = place
        .._plan.reset();
      _result.complete(channel);
      channel = null;
    } catch (_) {
      // Not there, or not the Station.
    } finally {
      _dialling.remove(place);
      unawaited(channel?.close());
    }
  }
}

/// Tells when the first genuine message has arrived, and still delivers it.
class _HeldChannel implements LinkChannel {
  _HeldChannel(this._channel) {
    _channel.messages.listen(
      (message) {
        if (!_spoke.isCompleted) _spoke.complete();
        _messages.add(message);
      },
      onDone: () {
        if (!_spoke.isCompleted) {
          _spoke.completeError(const SocketException('Closed too early.'));
        }
        _messages.close();
      },
    );
    _messages.onCancel = close;
  }

  final LinkChannel _channel;
  final _spoke = Completer<void>();
  final _messages = StreamController<LinkMessage>();

  Future<void> get spoke => _spoke.future;

  @override
  Stream<LinkMessage> get messages => _messages.stream;

  @override
  void send(LinkMessage message) => _channel.send(message);

  @override
  SignedFrames get afterSetup => _channel.afterSetup;

  @override
  Future<void> close() => _channel.close();
}
