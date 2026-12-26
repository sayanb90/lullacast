import 'dart:io';

import 'package:lullacast/link/station_session.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:material_ui/material_ui.dart';

/// Where the test finds this Station's pairing code. Only apps on the same
/// device can reach it.
const codePort = 47123;

/// The Station for caregiver_test.dart, installed as a second app so the two
/// can be stopped separately, like two phones.
Future<void> main() async {
  runApp(const MaterialApp(home: Text('The other phone')));
  final station = StationSession(babyProfile);
  await station.start();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, codePort);
  debugPrint('LULLACAST_OTHER_PHONE_READY');
  await for (final request in server) {
    request.response.write(
      request.uri.path == '/heard'
          ? await station.packetsHeard
          : station.pairing!.encode(),
    );
    await request.response.close();
  }
}
