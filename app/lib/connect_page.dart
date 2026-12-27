import 'package:material_ui/material_ui.dart';
import 'package:pf_client/pf_client.dart';

import 'app_icon.dart';
import 'remote_controller.dart';

/// 配对/连接页：填中继地址 + 会话码 + 口令（来自电脑 PF 的 remote.json）。
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.controller});

  final RemoteController controller;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  late final TextEditingController _relay;
  late final TextEditingController _code;
  late final TextEditingController _password;
  late final TextEditingController _device;
  bool _obscure = true;
  String? _error;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final Pairing? p = widget.controller.pairing;
    _relay = TextEditingController(text: p?.relay ?? pfDefaultRelay);
    _code = TextEditingController(text: p?.code ?? '');
    _password = TextEditingController(text: p?.password ?? '');
    _device = TextEditingController(text: p?.deviceName ?? 'PiFlash Phone');
  }

  @override
  void dispose() {
    _relay.dispose();
    _code.dispose();
    _password.dispose();
    _device.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String relay = _relay.text.trim();
    final String code = _code.text.trim();
    final String password = _password.text.trim();
    String? err;
    if (relay.isEmpty) {
      err = '请填写中继地址';
    } else if (!relay.startsWith('ws://') &&
        !relay.startsWith('wss://') &&
        relay.contains(' ')) {
      err = '中继地址格式不对（如 wss://piflash.dpdns.org/ws）';
    } else if (!pfValidCode(code)) {
      err = '会话码长度需 16~128 位（字母/数字/_/-）';
    } else if (password.length < pfPasswordMinLen) {
      err = '口令至少 $pfPasswordMinLen 位';
    }
    setState(() {
      _error = err;
    });
    if (err != null) return;
    setState(() {
      _submitting = true;
    });
    final Pairing p = Pairing(
      relay: relay,
      code: code,
      password: password,
      deviceName: _device.text.trim(),
    );
    await widget.controller.connect(p);
    if (!mounted) return;
    setState(() {
      _submitting = false;
    });
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _forget() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('清除配对？'),
        content: const Text('会断开当前连接并删除手机里保存的会话码和口令。'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('清除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.controller.forgetPairing();
    if (!mounted) return;
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? authMsg = widget.controller.authMessage;
    final String? shownError = _error ?? authMsg;
    return Scaffold(
      appBar: Navigator.of(context).canPop()
          ? AppBar(
              backgroundColor: theme.colorScheme.surface,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              leading: IconButton(
                icon: const AppIcon('chevron-left'),
                tooltip: '返回',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            )
          : null,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  AppIcon('smartphone', size: AppIconSize.display, color: theme.colorScheme.primary),
                  const SizedBox(height: 12),
                  Text(
                    'PiFlash',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '远程连接家里电脑上的 Pi-Flash',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 28),
                  TextField(
                    controller: _relay,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: '中继地址',
                      hintText: 'wss://piflash.dpdns.org/ws',
                      border: OutlineInputBorder(),
                      prefixIcon: AppIcon('globe'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _code,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: const TextStyle(fontFamily: 'monospace'),
                    decoration: const InputDecoration(
                      labelText: '会话码 code',
                      hintText: 'remote.json 里的 code',
                      border: OutlineInputBorder(),
                      prefixIcon: AppIcon('clipboard'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _password,
                    obscureText: _obscure,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: '口令 password',
                      hintText: 'remote.json 里的 password',
                      border: const OutlineInputBorder(),
                      prefixIcon: const AppIcon('lock'),
                      suffixIcon: IconButton(
                        icon: AppIcon(_obscure ? 'eye' : 'eye-off'),
                        onPressed: () {
                          setState(() {
                            _obscure = !_obscure;
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _device,
                    decoration: const InputDecoration(
                      labelText: '设备名（可选）',
                      border: OutlineInputBorder(),
                      prefixIcon: AppIcon('smartphone'),
                    ),
                  ),
                  if (shownError != null) ...<Widget>[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        shownError,
                        style: TextStyle(color: theme.colorScheme.onErrorContainer),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _submitting ? null : _submit,
                    icon: _submitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const AppIcon('plug'),
                    label: Text(_submitting ? '连接中…' : '连接'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '在电脑上设置环境变量 PI_FLASH_REMOTE=1 后启动 Pi-Flash，'
                    '凭据保存在数据目录的 remote.json（code / password）。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (widget.controller.pairing != null) ...<Widget>[
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: _submitting ? null : _forget,
                      icon: AppIcon('trash', size: AppIconSize.inline, color: theme.colorScheme.error),
                      label: Text('清除配对', style: TextStyle(color: theme.colorScheme.error)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
