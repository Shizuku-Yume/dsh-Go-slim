import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/hosts_state.dart';
import '../state/notify_state.dart';
import '../ui/common/brief_notice.dart';
import 'app_links.dart';

final _unsafeSessionChars = RegExp(r'[\x00-\x20\x7F]');

/// Registers `dshgo://session/<sessionId>?host=<sshHostId|local>`.
VoidCallback registerSessionLinks(LinkRouter router, WidgetRef ref) {
  return router.registerLinkHandler('session', (uri) async {
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return false;
    final sessionId = segments.first.trim();
    if (sessionId.isEmpty || _unsafeSessionChars.hasMatch(sessionId)) {
      return false;
    }

    final hostParam = uri.queryParameters['host']?.trim() ?? '';
    final HostRef targetHost;
    if (hostParam.isEmpty) {
      targetHost = ref.read(activeHostProvider);
    } else if (hostParam == 'local') {
      targetHost = HostRef.local;
    } else {
      final sshHosts = ref.read(hostsProvider).ssh;
      final matched = sshHosts.where((h) => h.id == hostParam).firstOrNull;
      if (matched == null) {
        final ctx = router.context;
        if (ctx != null && ctx.mounted) {
          ScaffoldMessenger.maybeOf(ctx)?.showBriefNotice('找不到对应的主机');
        }
        return true;
      }
      targetHost = HostRef.ssh(matched.id);
    }

    ref.read(chatAlertsProvider.notifier).open(targetHost, sessionId);
    final ctx = router.context;
    if (ctx != null && ctx.mounted) {
      Navigator.of(ctx).popUntil((route) => route.isFirst);
    }
    return true;
  });
}
