import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/settings/settings_widgets.dart';
import '../ui/theme/app_icons.dart';
import '../ui/theme/theme.dart';
import 'push_relay_config.dart';
import 'push_relay_host_page.dart';
import 'push_relay_state.dart';

class PushRelayHostEntry extends ConsumerWidget {
  const PushRelayHostEntry({
    super.key,
    required this.hostId,
    required this.hostName,
  });

  final String hostId;
  final String hostName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final relayState = ref.watch(pushRelayProvider);
    final cfg = relayState.configFor(hostId);
    final status = relayState.statusFor(hostId);
    final colors = DshColors.of(context);

    final (statusLabel, statusColor) = (cfg == null || !cfg.enabled)
        ? ('已关闭', colors.textTertiary)
        : switch (status.state) {
            PushRelayConnState.off => ('已关闭', colors.textTertiary),
            PushRelayConnState.connecting => ('连接中', colors.warning),
            PushRelayConnState.connected => ('已连接', colors.success),
            PushRelayConnState.reconnecting => ('重连中', colors.warning),
            PushRelayConnState.authError => ('鉴权失败', colors.danger),
            PushRelayConnState.error => ('连接异常', colors.danger),
          };

    return SettingsSection(
      title: '离线推送',
      children: [
        SettingsTile(
          icon: AppIcons.notificationsOn,
          tinted: false,
          title: '离线推送',
          subtitle: 'App 关闭或断线时接收这台主机的通知',
          value: Text(statusLabel, style: TextStyle(color: statusColor)),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PushRelayHostPage(
                  hostId: hostId,
                  hostName: hostName.isEmpty ? hostId : hostName,
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
