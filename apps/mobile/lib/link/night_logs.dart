import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:lullacast_core/lullacast_core.dart';
import 'package:path_provider/path_provider.dart';

/// The night logs kept on this phone. They never leave it unless somebody
/// shares one.
abstract final class NightLogs {
  static const _keep = 14;

  static Future<Directory> get _folder async =>
      Directory('${(await getApplicationSupportDirectory()).path}/night-runs');

  /// Null if this phone cannot keep a log. Monitoring goes on without one.
  static Future<NightLog?> open(LinkRole role) async {
    try {
      final folder = await _folder;
      final log = NightLog.open(
        folder,
        role: role,
        platform: defaultTargetPlatform == TargetPlatform.iOS
            ? NightPlatform.ios
            : NightPlatform.android,
      );
      for (final old in _newestFirst(folder).skip(_keep)) {
        old.deleteSync();
      }
      return log;
    } catch (e) {
      debugPrint('No night log: $e');
      return null;
    }
  }

  static Future<File?> get latest async {
    try {
      return _newestFirst(await _folder).firstOrNull;
    } catch (_) {
      return null;
    }
  }

  static List<File> _newestFirst(Directory folder) =>
      !folder.existsSync()
            ? []
            : [
                for (final f in folder.listSync().whereType<File>())
                  if (f.path.endsWith('.jsonl')) f,
              ]
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
}
