import 'dart:convert';
import 'dart:math';

enum PushRelayConnState {
  off,
  connecting,
  connected,
  reconnecting,
  authError,
  error;

  static PushRelayConnState parse(String? raw) => switch (raw) {
        'connecting' => PushRelayConnState.connecting,
        'connected' => PushRelayConnState.connected,
        'reconnecting' => PushRelayConnState.reconnecting,
        'auth_error' => PushRelayConnState.authError,
        'error' => PushRelayConnState.error,
        _ => PushRelayConnState.off,
      };
}

class PushRelayHostConfig {
  const PushRelayHostConfig({
    required this.hostId,
    required this.hostName,
    this.subscribeUrl = '',
    this.token = '',
    this.enabled = false,
    this.lastEventId = '',
    this.lastConnectedAt = 0,
    this.lastEventAt = 0,
    this.lastError = '',
    this.liveState,
    this.liveDetail = '',
    this.liveConnectedAt = 0,
    this.liveEventAt = 0,
  });

  final String hostId;
  final String hostName;
  final String subscribeUrl;
  final String token;
  final bool enabled;
  final String lastEventId;
  final int lastConnectedAt;
  final int lastEventAt;
  final String lastError;
  final PushRelayConnState? liveState;
  final String liveDetail;
  final int liveConnectedAt;
  final int liveEventAt;

  factory PushRelayHostConfig.fromMap(Map<Object?, Object?> map) {
    return PushRelayHostConfig(
      hostId: (map['hostId'] as String?) ?? '',
      hostName: (map['hostName'] as String?) ?? '',
      subscribeUrl: (map['subscribeUrl'] as String?) ?? '',
      token: (map['token'] as String?) ?? '',
      enabled: (map['enabled'] as bool?) ?? false,
      lastEventId: (map['lastEventId'] as String?) ?? '',
      lastConnectedAt: (map['lastConnectedAt'] as num?)?.toInt() ?? 0,
      lastEventAt: (map['lastEventAt'] as num?)?.toInt() ?? 0,
      lastError: (map['lastError'] as String?) ?? '',
      liveState: map['liveState'] is String
          ? PushRelayConnState.parse(map['liveState'] as String?)
          : null,
      liveDetail: (map['liveDetail'] as String?) ?? '',
      liveConnectedAt: (map['liveConnectedAt'] as num?)?.toInt() ?? 0,
      liveEventAt: (map['lastEventAt'] as num?)?.toInt() ??
          (map['liveEventAt'] as num?)?.toInt() ??
          0,
    );
  }

  PushRelayHostConfig copyWith({
    String? hostName,
    String? subscribeUrl,
    String? token,
    bool? enabled,
    String? lastEventId,
    int? lastConnectedAt,
    int? lastEventAt,
    String? lastError,
  }) {
    return PushRelayHostConfig(
      hostId: hostId,
      hostName: hostName ?? this.hostName,
      subscribeUrl: subscribeUrl ?? this.subscribeUrl,
      token: token ?? this.token,
      enabled: enabled ?? this.enabled,
      lastEventId: lastEventId ?? this.lastEventId,
      lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
      lastEventAt: lastEventAt ?? this.lastEventAt,
      lastError: lastError ?? this.lastError,
    );
  }
}

class PushRelayHostStatus {
  const PushRelayHostStatus({
    required this.hostId,
    this.state = PushRelayConnState.off,
    this.detail = '',
    this.lastEventAt = 0,
    this.lastConnectedAt = 0,
  });

  final String hostId;
  final PushRelayConnState state;
  final String detail;
  final int lastEventAt;
  final int lastConnectedAt;

  factory PushRelayHostStatus.fromMap(Map<Object?, Object?> map) {
    return PushRelayHostStatus(
      hostId: (map['hostId'] as String?) ?? '',
      state: PushRelayConnState.parse(map['state'] as String?),
      detail: (map['detail'] as String?) ?? '',
      lastEventAt: (map['lastEventAt'] as num?)?.toInt() ?? 0,
      lastConnectedAt: (map['lastConnectedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class PushRelayTestResult {
  const PushRelayTestResult({
    required this.ok,
    this.status = 0,
    this.error = '',
  });

  final bool ok;
  final int status;
  final String error;
}

/// Generates a 256-bit (64-hex) cryptographically random bearer token.
String generatePushRelayToken() {
  final rng = Random.secure();
  final buf = StringBuffer();
  for (var i = 0; i < 32; i++) {
    buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}

/// Derives channel name from [subscribeUrl] and formats ready-to-paste JSON
/// for `~/.dsh/mutsumi/notify.json` and `~/.dsh/mutsumi/push-relay.json`.
String buildServerConfigSnippet(String subscribeUrl, String token) {
  final uri = Uri.tryParse(subscribeUrl.trim());
  final segments = uri?.pathSegments.where((s) => s.isNotEmpty).toList() ?? const [];
  final channel = segments.isNotEmpty ? segments.last : 'arm1';
  const encoder = JsonEncoder.withIndent('  ');
  final notifyJson = encoder.convert({
    'enabled': true,
    'publishUrl': 'http://127.0.0.1:18731/pub/$channel',
    'token': token.trim(),
    'quietHours': {
      'start': '00:30',
      'end': '08:00',
      'allowUrgent': true,
    },
  });
  final relayJson = encoder.convert({
    'listen': '127.0.0.1',
    'port': 18731,
    'ringSize': 50,
    'eventTtlSec': 86400,
    'heartbeatSec': 25,
    'channels': {
      channel: {
        'token': token.trim(),
      },
    },
  });
  return '// ~/.dsh/mutsumi/notify.json\n$notifyJson\n\n// ~/.dsh/mutsumi/push-relay.json\n$relayJson';
}
