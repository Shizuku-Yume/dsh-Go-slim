import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/hosts_state.dart';
import '../state/notify_state.dart' show appForegroundProvider;
import '../state/sessions_state.dart';
import 'push_relay_channel.dart';
import 'push_relay_config.dart';

class PushRelayState {
  const PushRelayState({
    this.configs = const {},
    this.statuses = const {},
  });

  final Map<String, PushRelayHostConfig> configs;
  final Map<String, PushRelayHostStatus> statuses;

  PushRelayHostConfig? configFor(String hostId) => configs[hostId];

  PushRelayHostStatus statusFor(String hostId) {
    final s = statuses[hostId];
    if (s != null) return s;
    final cfg = configs[hostId];
    if (cfg == null || !cfg.enabled) {
      return PushRelayHostStatus(hostId: hostId, state: PushRelayConnState.off);
    }
    if (cfg.lastError.isNotEmpty) {
      return PushRelayHostStatus(
        hostId: hostId,
        state: cfg.lastError.contains('鉴权') ? PushRelayConnState.authError : PushRelayConnState.error,
        detail: cfg.lastError,
        lastEventAt: cfg.lastEventAt,
        lastConnectedAt: cfg.lastConnectedAt,
      );
    }
    return PushRelayHostStatus(
      hostId: hostId,
      state: PushRelayConnState.connecting,
      lastEventAt: cfg.lastEventAt,
      lastConnectedAt: cfg.lastConnectedAt,
    );
  }

  PushRelayState copyWith({
    Map<String, PushRelayHostConfig>? configs,
    Map<String, PushRelayHostStatus>? statuses,
  }) {
    return PushRelayState(
      configs: configs ?? this.configs,
      statuses: statuses ?? this.statuses,
    );
  }
}

class PushRelayController extends Notifier<PushRelayState> {
  StreamSubscription<PushRelayHostStatus>? _sub;

  @override
  PushRelayState build() {
    _sub?.cancel();
    _sub = PushRelayChannel.statusStream().listen((status) {
      final next = Map<String, PushRelayHostStatus>.from(state.statuses);
      next[status.hostId] = status;
      state = state.copyWith(statuses: next);
    });
    ref.onDispose(() {
      _sub?.cancel();
      _sub = null;
    });
    unawaited(_load());
    return const PushRelayState();
  }

  Future<void> _load() async {
    final list = await PushRelayChannel.getAll();
    final map = <String, PushRelayHostConfig>{
      for (final item in list) item.hostId: item,
    };
    final nextStatuses = Map<String, PushRelayHostStatus>.from(state.statuses);
    for (final item in list) {
      if (item.liveState != null && !nextStatuses.containsKey(item.hostId)) {
        nextStatuses[item.hostId] = PushRelayHostStatus(
          hostId: item.hostId,
          state: item.liveState!,
          detail: item.liveDetail,
          lastEventAt: item.liveEventAt,
          lastConnectedAt: item.liveConnectedAt,
        );
      }
    }
    state = state.copyWith(configs: map, statuses: nextStatuses);
  }

  Future<void> save({
    required String hostId,
    required String hostName,
    required String subscribeUrl,
    required String token,
    required bool enabled,
  }) async {
    await PushRelayChannel.saveHost(
      hostId: hostId,
      hostName: hostName,
      subscribeUrl: subscribeUrl,
      token: token,
      enabled: enabled,
    );
    final prev = state.configs[hostId];
    final nextCfg = PushRelayHostConfig(
      hostId: hostId,
      hostName: hostName,
      subscribeUrl: subscribeUrl.trim(),
      token: token.trim(),
      enabled: enabled,
    );
    final nextConfigs = Map<String, PushRelayHostConfig>.from(state.configs);
    nextConfigs[hostId] = nextCfg;
    final nextStatuses = Map<String, PushRelayHostStatus>.from(state.statuses);
    final unchanged = prev != null &&
        prev.enabled == nextCfg.enabled &&
        prev.subscribeUrl == nextCfg.subscribeUrl &&
        prev.token == nextCfg.token;
    if (!enabled) {
      nextStatuses[hostId] = PushRelayHostStatus(hostId: hostId, state: PushRelayConnState.off);
    } else if (!unchanged || nextStatuses[hostId]?.state != PushRelayConnState.connected) {
      nextStatuses[hostId] = PushRelayHostStatus(hostId: hostId, state: PushRelayConnState.connecting);
    }
    state = state.copyWith(configs: nextConfigs, statuses: nextStatuses);
  }

  Future<void> remove(String hostId) async {
    await PushRelayChannel.removeHost(hostId);
    final nextConfigs = Map<String, PushRelayHostConfig>.from(state.configs)..remove(hostId);
    final nextStatuses = Map<String, PushRelayHostStatus>.from(state.statuses)..remove(hostId);
    state = state.copyWith(configs: nextConfigs, statuses: nextStatuses);
  }

  Future<PushRelayTestResult> sendTest({
    required String subscribeUrl,
    required String token,
  }) {
    return PushRelayChannel.sendTest(subscribeUrl: subscribeUrl, token: token);
  }

  Future<void> openChannelSettings() => PushRelayChannel.openChannelSettings();
}

final pushRelayProvider = NotifierProvider<PushRelayController, PushRelayState>(
  PushRelayController.new,
);

/// Keeps native `PushRelayService` informed of the currently visible
/// `(hostId, sessionId, foreground)` so it suppresses duplicate notifications
/// when the user is already reading that conversation.
final pushRelayViewSyncProvider = Provider<void>((ref) {
  final host = ref.watch(activeHostProvider);
  final sessionId = ref.watch(currentSessionProvider);
  final foreground = ref.watch(appForegroundProvider);
  final hostId = host.kind == HostKind.ssh ? host.id : null;
  unawaited(
    PushRelayChannel.setActiveView(
      hostId: hostId,
      sessionId: sessionId,
      foreground: foreground,
    ),
  );
});
