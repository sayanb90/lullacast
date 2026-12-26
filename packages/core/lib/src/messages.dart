import 'dart:convert';

/// Everything the two phones say to each other.
///
/// The two phones may run different app versions, so a message this version
/// does not know decodes to [UnknownMessage] and is ignored, and new fields
/// must be optional.
sealed class LinkMessage {
  const LinkMessage();

  String get type;
  Map<String, Object?> toBody() => const {};

  String encode() => jsonEncode({'t': type, 'b': toBody()});

  /// Throws a [FormatException] if [text] is not a message at all.
  static LinkMessage decode(String text) {
    final json = jsonDecode(text);
    if (json is! Map || json['t'] is! String || json['b'] is! Map) {
      throw const FormatException('Not a link message.');
    }
    final type = json['t'] as String;
    return switch ((type, json['b'] as Map)) {
      ('hello', {'name': final String name}) => Hello(name: name),
      ('rejected', {'reason': final String reason}) => Rejected(reason),
      (
        'sdp',
        {'kind': final String kind, 'sdp': final String sdp} && final body,
      ) =>
        SessionDescription(
          kind: kind,
          sdp: sdp,
          canChange: body['change'] == true,
        ),
      ('signed', {'frame': final String frame}) => Signed(frame),
      (
        'ice',
        {
          'candidate': final String candidate,
          'mid': final String? mid,
          'line': final int? line,
        },
      ) =>
        IceCandidate(candidate: candidate, mid: mid, line: line),
      ('video', {'on': final bool on}) => VideoRequest(on: on),
      ('camera', _) => const SwitchCamera(),
      (
        'status',
        {
              'mic': final bool mic,
              'video': final bool video,
              'front': final bool front,
            } &&
            final body,
      ) =>
        StationStatus(
          micHearing: mic,
          videoOn: video,
          frontCamera: front,
          cameraReady: body['camera'] != false,
          battery: body['battery'] is int ? body['battery'] as int : null,
          charging: body['charging'] is bool ? body['charging'] as bool : null,
          sentAt: body['at'] is int
              ? DateTime.fromMillisecondsSinceEpoch(body['at'] as int)
              : null,
        ),
      ('bye', _) => const Goodbye(),
      _ => UnknownMessage(type),
    };
  }
}

/// The Caregiver's first message.
class Hello extends LinkMessage {
  const Hello({required this.name});
  final String name;
  @override
  String get type => 'hello';
  @override
  Map<String, Object?> toBody() => {'name': name};
}

class Rejected extends LinkMessage {
  const Rejected(this.reason);
  static const full = 'full';
  final String reason;
  @override
  String get type => 'rejected';
  @override
  Map<String, Object?> toBody() => {'reason': reason};
}

class SessionDescription extends LinkMessage {
  const SessionDescription({
    required this.kind,
    required this.sdp,
    this.canChange = false,
  });
  final String kind;
  final String sdp;

  /// The sender can also agree a change once connected, in a [Signed] message.
  final bool canChange;
  @override
  String get type => 'sdp';
  @override
  Map<String, Object?> toBody() => {
    'kind': kind,
    'sdp': sdp,
    if (canChange) 'change': true,
  };
}

/// A connection-setup message sent over the finished connection, still signed
/// with the pairing secret.
class Signed extends LinkMessage {
  const Signed(this.frame);
  final String frame;
  @override
  String get type => 'signed';
  @override
  Map<String, Object?> toBody() => {'frame': frame};
}

class IceCandidate extends LinkMessage {
  const IceCandidate({required this.candidate, this.mid, this.line});
  final String candidate;
  final String? mid;
  final int? line;
  @override
  String get type => 'ice';
  @override
  Map<String, Object?> toBody() => {
    'candidate': candidate,
    'mid': mid,
    'line': line,
  };
}

/// Caregiver to Station: start or stop sending me video.
class VideoRequest extends LinkMessage {
  const VideoRequest({required this.on});
  final bool on;
  @override
  String get type => 'video';
  @override
  Map<String, Object?> toBody() => {'on': on};
}

class SwitchCamera extends LinkMessage {
  const SwitchCamera();
  @override
  String get type => 'camera';
}

/// The Station's heartbeat, sent every few seconds.
class StationStatus extends LinkMessage {
  const StationStatus({
    required this.micHearing,
    required this.videoOn,
    required this.frontCamera,
    this.cameraReady = true,
    this.battery,
    this.charging,
    this.sentAt,
  });

  /// False when the microphone has gone dead, even though the link is up.
  final bool micHearing;
  final bool videoOn;
  final bool frontCamera;

  /// False when the Station was not allowed to use its camera.
  final bool cameraReady;

  /// Percent, or null if the Station cannot tell.
  final int? battery;
  final bool? charging;

  /// By the Station's clock. Lets the night logs of two phones be compared.
  final DateTime? sentAt;

  /// The Station will stop by itself unless somebody plugs it in.
  bool get batteryRunningOut =>
      charging == false && battery != null && battery! <= 20;

  @override
  String get type => 'status';
  @override
  Map<String, Object?> toBody() => {
    'mic': micHearing,
    'video': videoOn,
    'front': frontCamera,
    'camera': cameraReady,
    'battery': battery,
    'charging': charging,
    'at': sentAt?.millisecondsSinceEpoch,
  };
}

/// The Station was stopped on purpose, so nobody should be alarmed.
class Goodbye extends LinkMessage {
  const Goodbye();
  @override
  String get type => 'bye';
}

class UnknownMessage extends LinkMessage {
  const UnknownMessage(this.type);
  @override
  final String type;
}
