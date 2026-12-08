import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'push_relay_config.dart';

class PushRelayChannel {
  static const _method = MethodChannel('dsh/push_relay');
  static const _events = EventChannel('dsh/push_relay/status');

  static bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<List<PushRelayHostConfig>> getAll() async {
    if (!_supported) return const [];
    try {
      final raw = await _method.invokeMethod<List<Object?>>('getAll');
      if (raw == null) return const [];
      return raw
          .whereType<Map<Object?, Object?>>()
          .map(PushRelayHostConfig.fromMap)
          .where((c) => c.hostId.isNotEmpty)
          .toList();
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  static Future<void> saveHost({
    required String hostId,
    required String hostName,
    required String subscribeUrl,
    required String token,
    required bool enabled,
  }) async {
    if (!_supported) return;
    try {
      await _method.invokeMethod<void>('saveHost', {
        'hostId': hostId,
        'hostName': hostName,
        'subscribeUrl': subscribeUrl,
        'token': token,
        'enabled': enabled,
      });
    } on MissingPluginException {
      // No-op on unsupported platforms.
    }
  }

  static Future<void> removeHost(String hostId) async {
    if (!_supported) return;
    try {
      await _method.invokeMethod<void>('removeHost', {'hostId': hostId});
    } on MissingPluginException {
      // No-op on unsupported platforms.
    }
  }

  static Future<void> setActiveView({
    required String? hostId,
    required String? sessionId,
    required bool foreground,
  }) async {
    if (!_supported) return;
    try {
      await _method.invokeMethod<void>('setActiveView', {
        'hostId': hostId,
        'sessionId': sessionId,
        'foreground': foreground,
      });
    } on MissingPluginException {
      // No-op on unsupported platforms.
    }
  }

  static Future<PushRelayTestResult> sendTest({
    required String subscribeUrl,
    required String token,
  }) async {
    if (!_supported) {
      return const PushRelayTestResult(ok: false, error: '当前平台不支持离线推送');
    }
    try {
      final res = await _method.invokeMapMethod<Object?, Object?>('sendTest', {
        'subscribeUrl': subscribeUrl,
        'token': token,
      });
      if (res == null) {
        return const PushRelayTestResult(ok: false, error: '无响应');
      }
      return PushRelayTestResult(
        ok: (res['ok'] as bool?) ?? false,
        status: (res['status'] as num?)?.toInt() ?? 0,
        error: (res['error'] as String?) ?? '',
      );
    } on MissingPluginException {
      return const PushRelayTestResult(ok: false, error: '插件未注册');
    } on PlatformException catch (e) {
      return PushRelayTestResult(ok: false, error: e.message ?? e.code);
    }
  }

  static Future<void> openChannelSettings() async {
    if (!_supported) return;
    try {
      await _method.invokeMethod<void>('openChannelSettings');
    } on MissingPluginException {
      // No-op on unsupported platforms.
    }
  }

  static Stream<PushRelayHostStatus> statusStream() {
    if (!_supported) return const Stream.empty();
    return _events
        .receiveBroadcastStream()
        .where((event) => event is Map<Object?, Object?>)
        .map((event) => PushRelayHostStatus.fromMap(event as Map<Object?, Object?>))
        .where((status) => status.hostId.isNotEmpty);
  }
}
