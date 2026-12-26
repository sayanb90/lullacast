import 'dart:collection';
import 'dart:io';
import 'dart:math';

/// Decides which addresses of the local network to ask, and how often, while
/// the Station is missing.
///
/// A pass first covers the 256 addresses around where the Station was and
/// around this phone: that is a whole home network, nearly always. Now and
/// then a pass is wide, for networks larger than that. Passes come further and
/// further apart, because this may go on all night.
///
/// It never leaves the network this phone is on, so nothing is sent to the
/// internet.
class SweepPlan {
  SweepPlan(Iterable<String> stationHosts, {Duration Function()? elapsed})
    : _stationHosts = [
        for (final h in stationHosts)
          if (_toInt(h) case final int address) address,
      ],
      _elapsed = elapsed ?? _clock();

  /// 4096 addresses: all of a /20.
  static const _maxBlocks = 16;
  static const _firstPause = Duration(seconds: 10);
  static const _longestPause = Duration(minutes: 1);

  static Duration Function() _clock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final List<int> _stationHosts;
  final Duration Function() _elapsed;
  final _queue = Queue<int>();
  int _pass = 0;
  Duration _nextPassAt = Duration.zero;
  Set<String> _networks = {};

  /// Starts the next pass if it is time. A different network is searched at
  /// once.
  void refresh(List<InterfaceAddress> own) {
    final networks = {for (final a in own) '${a.address}/${a.prefixLength}'};
    if (networks.length != _networks.length ||
        !networks.containsAll(_networks)) {
      reset();
      _networks = networks;
    }
    if (_queue.isNotEmpty || _elapsed() < _nextPassAt) return;
    _pass++;
    // Passes 2, 4, 8, 16, 32 and then every 32nd, about twice an hour.
    final wide = _pass > 1 && (_pass & (_pass - 1) == 0 || _pass % 32 == 0);
    _queue.addAll(_addresses(own, wide ? _maxBlocks : 1));
    if (_queue.isEmpty) _passDone();
  }

  /// The next address to ask, or null when this pass is finished.
  String? get next => _queue.isEmpty ? null : _toText(_queue.first);

  void asked() {
    _queue.removeFirst();
    if (_queue.isEmpty) _passDone();
  }

  /// Search from the start, at once, the next time the Station is missing.
  void reset() {
    _queue.clear();
    _pass = 0;
    _nextPassAt = Duration.zero;
  }

  void _passDone() {
    final pause = _firstPause * pow(2, min(_pass - 1, 10));
    _nextPassAt = _elapsed() + (pause < _longestPause ? pause : _longestPause);
  }

  Iterable<int> _addresses(List<InterfaceAddress> own, int blockLimit) {
    final mine = {for (final a in own) ?_toInt(a.address)};
    final found = <int>{};
    for (final a in own) {
      final me = _toInt(a.address);
      if (me == null || a.prefixLength > 30) continue;
      final hostMask = (1 << (32 - a.prefixLength)) - 1;
      final first = me & ~hostMask;
      final last = me | hostMask;
      final centre = _stationHosts.firstWhere(
        (h) => h >= first && h <= last,
        orElse: () => me,
      );
      final blocks = <int>{centre >> 8, me >> 8};
      for (
        var d = 1;
        blocks.length < blockLimit && d <= (last - first) >> 8;
        d++
      ) {
        for (final block in [(centre >> 8) + d, (centre >> 8) - d]) {
          if (block >= first >> 8 && block <= last >> 8) blocks.add(block);
        }
      }
      for (final block in blocks) {
        // The first address names the network and the last is its broadcast
        // address, which an iPhone may use only with Apple's permission.
        final from = max(block << 8, first + 1);
        final to = min(block << 8 | 0xff, last - 1);
        for (var host = from; host <= to; host++) {
          if (!mine.contains(host)) found.add(host);
        }
      }
    }
    return found.take((_maxBlocks + 1) * 256);
  }

  static int? _toInt(String text) {
    final address = InternetAddress.tryParse(text);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return null;
    }
    return address.rawAddress.fold<int>(0, (n, byte) => n << 8 | byte);
  }

  static String _toText(int a) =>
      '${a >> 24 & 255}.${a >> 16 & 255}.${a >> 8 & 255}.${a & 255}';
}
