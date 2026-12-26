import 'dart:io';
import 'dart:typed_data';

import 'package:lullacast_core/src/sweep_plan.dart';
import 'package:test/test.dart';

class OnNetwork implements InterfaceAddress {
  OnNetwork(String address, this.prefixLength)
    : _address = InternetAddress(address);
  final InternetAddress _address;
  @override
  final int prefixLength;
  @override
  String get address => _address.address;
  @override
  InternetAddressType get type => _address.type;
  @override
  Uint8List get rawAddress => _address.rawAddress;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  var now = Duration.zero;
  SweepPlan plan(List<String> station) =>
      SweepPlan(station, elapsed: () => now);

  List<String> pass(SweepPlan plan, List<InterfaceAddress> own) {
    plan.refresh(own);
    final asked = <String>[];
    while (plan.next != null) {
      asked.add(plan.next!);
      plan.asked();
    }
    return asked;
  }

  setUp(() => now = Duration.zero);

  test('a home network is covered in one pass', () {
    final asked = pass(plan(['192.168.1.4']), [OnNetwork('192.168.1.9', 24)]);
    expect(asked, hasLength(253));
    expect(asked, containsAll(['192.168.1.1', '192.168.1.4', '192.168.1.254']));
    expect(asked, isNot(contains('192.168.1.9')), reason: 'this phone');
    expect(asked, isNot(contains('192.168.1.0')));
    expect(asked, isNot(contains('192.168.1.255')), reason: 'broadcast');
  });

  test('a larger network is covered from the second pass', () {
    final p = plan(['192.168.4.20']);
    final own = [OnNetwork('192.168.6.9', 22)];
    final near = pass(p, own);
    expect(near, hasLength(255 + 255), reason: 'two blocks, less two');
    expect(near.first, startsWith('192.168.4.'), reason: 'the Station first');
    now += const Duration(minutes: 1);
    final wide = pass(p, own);
    expect(wide, hasLength(1024 - 3));
    expect(wide.toSet(), hasLength(wide.length));
    expect(wide, contains('192.168.5.255'), reason: 'an ordinary address here');
    expect(wide, isNot(contains('192.168.7.255')), reason: 'broadcast');
  });

  test('a huge network is covered only around the Station', () {
    final p = plan(['10.20.30.40']);
    final own = [OnNetwork('10.99.0.9', 8)];
    pass(p, own);
    now += const Duration(minutes: 1);
    final wide = pass(p, own);
    expect(wide.length, inInclusiveRange(3800, 4352));
    expect(wide, containsAll(['10.20.29.1', '10.20.31.1', '10.99.0.1']));
  });

  test('never leaves this phone\'s network', () {
    final asked = pass(plan(['8.8.8.8']), [OnNetwork('172.20.10.3', 28)]);
    expect(asked, hasLength(13));
    expect(asked, everyElement(startsWith('172.20.10.')));
    expect(pass(plan(['8.8.8.8']), []), isEmpty);
    expect(pass(plan([]), [OnNetwork('10.0.0.1', 32)]), isEmpty);
  });

  test('passes come further apart, and a night stays cheap', () {
    final p = plan(['192.168.4.20']);
    final own = [OnNetwork('192.168.4.9', 20)];
    final starts = <int>[];
    var total = 0;
    while (now < const Duration(hours: 10)) {
      final asked = pass(p, own).length;
      if (asked > 0) starts.add(now.inSeconds);
      total += asked;
      now += const Duration(seconds: 1);
    }
    expect(starts.take(6), [0, 10, 30, 70, 130, 190]);
    expect(total / const Duration(hours: 10).inSeconds, lessThan(8));
  });

  test('a new network, or finding the Station, starts the search afresh', () {
    final p = plan(['192.168.1.4']);
    expect(pass(p, [OnNetwork('192.168.1.9', 24)]), isNotEmpty);
    expect(pass(p, [OnNetwork('192.168.1.9', 24)]), isEmpty);
    expect(pass(p, [OnNetwork('192.168.2.9', 24)]), isNotEmpty);
    p.reset();
    expect(pass(p, [OnNetwork('192.168.2.9', 24)]), isNotEmpty);
  });
}
