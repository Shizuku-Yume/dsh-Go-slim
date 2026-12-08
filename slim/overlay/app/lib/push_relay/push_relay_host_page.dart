import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/common/brief_notice.dart';
import '../ui/common/discard_guard.dart';
import '../ui/common/smooth_size.dart';
import '../ui/common/status_dot.dart';
import '../ui/providers/provider_widgets.dart' show FormFieldBlock, FormFieldGroup;
import '../ui/settings/background_guide_page.dart';
import '../ui/settings/settings_widgets.dart';
import '../ui/shell/page_frame.dart';
import '../ui/theme/app_icons.dart';
import '../ui/theme/theme.dart';
import 'push_relay_config.dart';
import 'push_relay_state.dart';

class PushRelayHostPage extends ConsumerStatefulWidget {
  const PushRelayHostPage({
    super.key,
    required this.hostId,
    required this.hostName,
  });

  final String hostId;
  final String hostName;

  @override
  ConsumerState<PushRelayHostPage> createState() => _PushRelayHostPageState();
}

class _PushRelayHostPageState extends ConsumerState<PushRelayHostPage> {
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();

  bool _enabled = false;
  bool _obscure = true;
  bool _saving = false;
  bool _testing = false;
  bool _initialized = false;

  late bool _initialEnabled;
  late String _initialUrl;
  late String _initialToken;

  String? _urlError;
  String? _tokenError;

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  void _initFromState(PushRelayState relayState) {
    if (_initialized) return;
    _initialized = true;
    final cfg = relayState.configFor(widget.hostId);
    _enabled = cfg?.enabled ?? false;
    _urlCtrl.text = cfg?.subscribeUrl ?? '';
    _tokenCtrl.text = cfg?.token ?? '';
    _initialEnabled = _enabled;
    _initialUrl = _urlCtrl.text;
    _initialToken = _tokenCtrl.text;
  }

  bool get _isDirty =>
      _enabled != _initialEnabled ||
      _urlCtrl.text.trim() != _initialUrl.trim() ||
      _tokenCtrl.text.trim() != _initialToken.trim();

  bool _validate({required bool requireFields}) {
    String? urlErr;
    String? tokenErr;
    final url = _urlCtrl.text.trim();
    final token = _tokenCtrl.text.trim();

    if (requireFields || url.isNotEmpty) {
      final parsed = Uri.tryParse(url);
      if (url.isEmpty) {
        urlErr = '请填写订阅地址';
      } else if (parsed == null ||
          !parsed.hasScheme ||
          (parsed.scheme != 'https' && parsed.scheme != 'http') ||
          parsed.host.isEmpty) {
        urlErr = '请输入合法的 https:// 订阅地址';
      }
    }

    if (requireFields && token.isEmpty) {
      tokenErr = '请填写或随机生成访问令牌';
    }

    setState(() {
      _urlError = urlErr;
      _tokenError = tokenErr;
    });
    return urlErr == null && tokenErr == null;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_enabled && !_validate(requireFields: true)) return;

    setState(() => _saving = true);
    try {
      await ref.read(pushRelayProvider.notifier).save(
            hostId: widget.hostId,
            hostName: widget.hostName,
            subscribeUrl: _urlCtrl.text.trim(),
            token: _tokenCtrl.text.trim(),
            enabled: _enabled,
          );
      _initialEnabled = _enabled;
      _initialUrl = _urlCtrl.text.trim();
      _initialToken = _tokenCtrl.text.trim();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showBriefNotice('已保存离线推送配置');
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _sendTest() async {
    if (_testing) return;
    if (!_validate(requireFields: true)) return;

    setState(() => _testing = true);
    try {
      final res = await ref.read(pushRelayProvider.notifier).sendTest(
            subscribeUrl: _urlCtrl.text.trim(),
            token: _tokenCtrl.text.trim(),
          );
      if (!mounted) return;
      if (res.ok) {
        ScaffoldMessenger.maybeOf(context)?.showBriefNotice('已发送测试通知');
      } else {
        final msg = res.error.isNotEmpty ? res.error : 'HTTP ${res.status}';
        ScaffoldMessenger.maybeOf(context)?.showBriefNotice('测试失败：$msg');
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _generateToken() {
    final token = generatePushRelayToken();
    setState(() {
      _tokenCtrl.text = token;
      _tokenError = null;
      _obscure = false;
    });
    ScaffoldMessenger.maybeOf(context)?.showBriefNotice('已生成新令牌，保存后记得同步到服务器');
  }

  Future<void> _copyServerConfig() async {
    final url = _urlCtrl.text.trim();
    final token = _tokenCtrl.text.trim();
    if (url.isEmpty || token.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showBriefNotice('请先填写订阅地址和访问令牌');
      return;
    }
    final snippet = buildServerConfigSnippet(url, token);
    await Clipboard.setData(ClipboardData(text: snippet));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showBriefNotice('已复制服务器配置');
  }

  @override
  Widget build(BuildContext context) {
    final relayState = ref.watch(pushRelayProvider);
    _initFromState(relayState);
    final status = relayState.statusFor(widget.hostId);

    final scheme = Theme.of(context).colorScheme;
    final colors = DshColors.of(context);
    final monoStyle = AppType.mono(size: 15, color: scheme.onSurface, height: 1.4);

    final (tone, statusText, statusColor) = switch (status.state) {
      PushRelayConnState.off => (StatusTone.idle, '已关闭', colors.textTertiary),
      PushRelayConnState.connecting => (StatusTone.busy, '正在连接中继…', colors.warning),
      PushRelayConnState.connected => (
          StatusTone.ok,
          status.lastEventAt > 0 ? '已连接 · 最近收到推送' : '已连接 · 心跳保活中',
          colors.success,
        ),
      PushRelayConnState.reconnecting => (
          StatusTone.warn,
          status.detail.isNotEmpty ? '断线重连中 · ${status.detail}' : '断线重连中…',
          colors.warning,
        ),
      PushRelayConnState.authError => (
          StatusTone.error,
          status.detail.isNotEmpty ? status.detail : '鉴权失败（Token 不匹配）',
          colors.danger,
        ),
      PushRelayConnState.error => (
          StatusTone.error,
          status.detail.isNotEmpty ? status.detail : '连接异常',
          colors.danger,
        ),
    };

    return DiscardGuard(
      listenable: Listenable.merge([_urlCtrl, _tokenCtrl]),
      isDirty: () => _isDirty,
      child: Stack(
        children: [
          AppPage.list(
            title: '离线推送',
            subtitle: widget.hostName.isEmpty ? null : Text(widget.hostName),
            children: [
              SettingsSection(
                title: '状态',
                children: [
                  SettingsSwitchTile(
                    title: '开启离线推送',
                    subtitle: '通过自建 SSE 中继在断线或后台时接收通知',
                    value: _enabled,
                    onChanged: (v) => setState(() => _enabled = v),
                  ),
                  _Reveal(
                    child: _enabled
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(
                              SettingsMetrics.inset,
                              10,
                              SettingsMetrics.trailingPad,
                              14,
                            ),
                            child: Row(
                              children: [
                                StatusDot(tone: tone),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    statusText,
                                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                          color: statusColor,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
              _Reveal(
                child: _enabled
                    ? SettingsSection(
                        title: '通道',
                        footer: const Text('连接绑定到这台 SSH 主机，点通知会直接打开对应会话。'),
                        children: [
                          FormFieldGroup(
                            children: [
                              FormFieldBlock(
                                label: '订阅地址',
                                helper: '服务器 SSE 订阅地址，例如 https://push.example.com/sub/arm1',
                                error: _urlError,
                                child: TextField(
                                  controller: _urlCtrl,
                                  style: monoStyle,
                                  keyboardType: TextInputType.url,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  decoration: const InputDecoration(
                                    hintText: 'https://push.example.com/sub/arm1',
                                  ),
                                  onChanged: (_) {
                                    if (_urlError != null) setState(() => _urlError = null);
                                  },
                                ),
                              ),
                              FormFieldBlock(
                                label: '访问令牌',
                                error: _tokenError,
                                trailing: _SmallTextButton(
                                  label: '随机生成',
                                  onPressed: _generateToken,
                                ),
                                child: TextField(
                                  controller: _tokenCtrl,
                                  style: monoStyle,
                                  obscureText: _obscure,
                                  obscuringCharacter: '•',
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  decoration: InputDecoration(
                                    hintText: '64 位十六进制 Bearer Token',
                                    suffixIcon: IconButton(
                                      icon: Icon(
                                        _obscure ? AppIcons.showSecret : AppIcons.hideSecret,
                                      ),
                                      onPressed: () => setState(() => _obscure = !_obscure),
                                    ),
                                  ),
                                  onChanged: (_) {
                                    if (_tokenError != null) setState(() => _tokenError = null);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
              SettingsSection(
                title: '配合与保活',
                children: [
                  SettingsTile(
                    icon: AppIcons.copy,
                    tinted: false,
                    title: '复制服务器配置',
                    subtitle: '粘贴到服务器 ~/.dsh/mutsumi/notify.json',
                    onTap: _copyServerConfig,
                  ),
                  SettingsTile(
                    icon: AppIcons.notificationsOn,
                    tinted: false,
                    title: '折叠常驻状态通知',
                    subtitle: '在系统设置里隐藏「离线推送连接」常驻提示',
                    onTap: () => ref.read(pushRelayProvider.notifier).openChannelSettings(),
                  ),
                  SettingsTile(
                    icon: AppIcons.keepAlive,
                    tinted: false,
                    title: '后台运行与电池白名单',
                    subtitle: '确保锁屏后推送连接不被系统休眠清理',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const BackgroundGuidePage(),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: _FormBar.height),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _FormBar(
              children: [
                FilledButton.tonalIcon(
                  onPressed: _testing || _saving ? null : _sendTest,
                  icon: const Icon(AppIcons.notificationsOn, size: 18),
                  label: Text(_testing ? '发送中…' : '发送测试通知'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? '保存中…' : '保存'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SmallTextButton extends StatelessWidget {
  const _SmallTextButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        textStyle: Theme.of(context).textTheme.labelMedium,
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

class _FormBar extends StatelessWidget {
  const _FormBar({required this.children});

  final List<Widget> children;
  static const height = 88.0;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom > 0
        ? 0.0
        : MediaQuery.viewPaddingOf(context).bottom;
    final base = DshSurfaces.of(context).backdropBottom;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [base.withValues(alpha: 0), base],
            ),
          ),
          child: const SizedBox(height: 24),
        ),
        ColoredBox(
          color: base,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + bottom),
            child: Row(children: children),
          ),
        ),
      ],
    );
  }
}

class _Reveal extends StatelessWidget {
  const _Reveal({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dur = AppMotion.of(context, AppMotion.standard);
    if (dur == Duration.zero) return child;
    return SmoothSize(duration: dur, curve: AppMotion.std, child: child);
  }
}
