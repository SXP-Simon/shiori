import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/hikarinagi_session.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Opens the Hikarinagi OIDC PKCE / Direct Bearer Token connection sheet.
Future<bool?> showHikarinagiAuthSheet(
  BuildContext context, {
  required HikarinagiSession session,
}) async {
  final saved = await showNouveauModalSheet<bool>(
    context: context,
    enableDrag: false,
    builder: (_) => _HikarinagiAuthSheet(session: session),
  );
  if (saved == true && context.mounted) {
    showSuccessToast(
      context,
      context.tr('已连接 Hikarinagi', 'Connected to Hikarinagi'),
    );
  } else if (saved == false && context.mounted) {
    showToast(
      context,
      context.tr('已断开 Hikarinagi', 'Disconnected from Hikarinagi'),
    );
  }
  return saved;
}

class _HikarinagiAuthSheet extends StatefulWidget {
  const _HikarinagiAuthSheet({required this.session});
  final HikarinagiSession session;

  @override
  State<_HikarinagiAuthSheet> createState() => _HikarinagiAuthSheetState();
}

class _HikarinagiAuthSheetState extends State<_HikarinagiAuthSheet> {
  HikarinagiSession get session => widget.session;

  late int _epoch;
  late HikarinagiAuthMode _mode = session.mode ?? HikarinagiAuthMode.pkce;
  late final _clientId = TextEditingController(
    text: session.account?.clientId ?? session.pendingPkce?.clientId ?? '',
  );
  late final _redirectUri = TextEditingController(
    text:
        session.account?.redirectUri ??
        session.pendingPkce?.redirectUri.toString() ??
        HikarinagiOAuthEndpoints.defaultRedirectUri,
  );
  final _callbackUrl = TextEditingController();
  final _token = TextEditingController();

  HikarinagiPkceSession? _pkce;
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _epoch = session.epoch;
    _pkce = session.pendingPkce;
  }

  @override
  void dispose() {
    _clientId.dispose();
    _redirectUri.dispose();
    _callbackUrl.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _openAuthorizePage() async {
    if (_busy) return;
    setState(() => _error = null);
    try {
      final uri = session.startPkceAuthorization(
        clientId: _clientId.text,
        redirectUri: _redirectUri.text,
      );
      if (!mounted) return;
      setState(() => _pkce = session.pendingPkce);
      final opened = await ShioriShare.openExternalUrl(uri.toString());
      if (!mounted) return;
      if (!opened) {
        setState(
          () => _error = LocalizedStateError(
            '无法打开系统浏览器，请确认 Client ID 与回调地址后重试',
            'Could not open browser. Check Client ID and redirect URI.',
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _completePkce() async {
    if (_busy) return;
    final pkce = _pkce;
    if (pkce == null) {
      setState(
        () => _error = LocalizedStateError(
          '请先点击「打开授权页」生成 PKCE 参数',
          'Start authorization first to generate PKCE parameters.',
        ),
      );
      return;
    }
    final route = ModalRoute.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await session.completePkceAuthorization(
        pkce: pkce,
        callbackUrl: _callbackUrl.text,
        active: () =>
            mounted && route?.isCurrent != false && session.epoch == _epoch,
      );
      if (mounted && ok && route?.isCurrent != false) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectDirectToken() async {
    if (_busy) return;
    final route = ModalRoute.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await session.connectWithDirectToken(
        _token.text,
        active: () =>
            mounted && route?.isCurrent != false && session.epoch == _epoch,
      );
      if (mounted && ok && route?.isCurrent != false) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    if (_busy) return;
    final route = ModalRoute.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await session.disconnect();
      if (mounted && route?.isCurrent != false) {
        Navigator.pop(context, false);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _formatError(BuildContext context, Object error) {
    if (error is LocalizedStateError) {
      return localizedErrorMessage(error, chinese: context.isChinese) ??
          error.message;
    }
    if (error is HikarinagiOAuthError) {
      return context.tr(
        '授权失败（${error.errorCode}），请重新打开授权页再试',
        'Authorization failed (${error.errorCode}). Try starting again.',
      );
    }
    return context.tr(
      '连接失败，请检查网络或凭证后重试',
      'Connection failed. Check network or credentials and retry.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final connected = session.account != null;

    return NouveauGlassBottomSheet(
      title: context.tr('连接 Hikarinagi', 'Connect Hikarinagi'),
      titleIcon: Icons.verified_user_outlined,
      child: ExcludeFocus(
        excluding: _busy,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (session.authorizationExpired) ...[
              NouveauNoticeBanner(
                icon: Icons.error_outline_rounded,
                iconColor: scheme.error,
                message: context.tr(
                  '当前授权已失效或被撤销，请重新授权。',
                  'Authorization expired or revoked. Please reconnect.',
                ),
              ),
              const SizedBox(height: 12),
            ],
            PrismSegmentedPill<HikarinagiAuthMode>(
              selected: _mode,
              onChanged: (next) {
                if (_busy) return;
                setState(() {
                  _mode = next;
                  _error = null;
                });
              },
              options: [
                PillOption(value: HikarinagiAuthMode.pkce, label: 'PKCE'),
                PillOption(
                  value: HikarinagiAuthMode.directToken,
                  label: context.tr('令牌', 'Token'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_mode == HikarinagiAuthMode.pkce) ...[
              Text(
                context.tr(
                  '使用 OIDC PKCE (S256) 登录，仅申请 catalog:read、status/collection 读写权限，不申请 catalog:full。',
                  'Sign in via OIDC PKCE (S256). Requests catalog:read and record/collection scopes only — never catalog:full.',
                ),
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              NouveauEditorSurface(
                height: null,
                child: NouveauTextField(
                  fieldKey: const ValueKey('hikarinagi-client-id'),
                  controller: _clientId,
                  enabled: !_busy,
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.next,
                  variant: NouveauFieldStyle.embedded,
                  label: 'Client ID',
                  hint: context.tr('在 Hikarinagi 注册的客户端 ID', 'OAuth client ID'),
                ),
              ),
              const SizedBox(height: 8),
              NouveauEditorSurface(
                height: null,
                child: NouveauTextField(
                  fieldKey: const ValueKey('hikarinagi-redirect-uri'),
                  controller: _redirectUri,
                  enabled: !_busy,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  variant: NouveauFieldStyle.embedded,
                  label: context.tr('回调地址', 'Redirect URI'),
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: NouveauButton(
                  variant: NouveauButtonVariant.outlined,
                  icon: const Icon(Icons.open_in_new_rounded, size: 17),
                  onPressed: _busy ? null : _openAuthorizePage,
                  label: Text(
                    _pkce == null
                        ? context.tr('打开授权页', 'Open authorization')
                        : context.tr('重新打开授权页', 'Reopen authorization'),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              NouveauEditorSurface(
                height: null,
                hasError: _error != null,
                child: NouveauTextField(
                  fieldKey: const ValueKey('hikarinagi-callback-url'),
                  controller: _callbackUrl,
                  enabled: !_busy,
                  sensitive: true,
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _completePkce(),
                  onChanged: (_) => setState(() => _error = null),
                  variant: NouveauFieldStyle.embedded,
                  label: context.tr('回调链接（含 code 与 state）', 'Callback URL'),
                  hint: context.tr(
                    '粘贴授权后跳转的完整链接',
                    'Paste the full redirect URL',
                  ),
                ),
              ),
            ] else ...[
              Text(
                context.tr(
                  '粘贴 Hikarinagi OpenAPI v4 Bearer 访问令牌。令牌经系统安全存储加密，仅发往 api.hikarinagi.org，且不跟随重定向。',
                  'Paste a Hikarinagi OpenAPI v4 bearer token. Encrypted by your device, sent only to api.hikarinagi.org without redirects.',
                ),
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              NouveauEditorSurface(
                height: null,
                hasError: _error != null,
                child: NouveauTextField(
                  fieldKey: const ValueKey('hikarinagi-access-token'),
                  controller: _token,
                  enabled: !_busy,
                  sensitive: true,
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _connectDirectToken(),
                  onChanged: (_) => setState(() => _error = null),
                  variant: NouveauFieldStyle.embedded,
                  label: context.tr('访问令牌', 'Access token'),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              NouveauNoticeBanner(
                icon: Icons.error_outline_rounded,
                iconColor: scheme.error,
                message: _formatError(context, _error!),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                NouveauVineButton(
                  label: _busy
                      ? context.tr('正在保存…', 'Connecting…')
                      : _mode == HikarinagiAuthMode.pkce
                      ? context.tr('完成授权', 'Complete sign-in')
                      : context.tr('保存并连接', 'Save & connect'),
                  icon: Icons.link_rounded,
                  onPressed: _busy
                      ? null
                      : _mode == HikarinagiAuthMode.pkce
                      ? _completePkce
                      : _connectDirectToken,
                ),
                if (connected)
                  NouveauButton(
                    variant: NouveauButtonVariant.outlined,
                    icon: const Icon(Icons.logout_rounded, size: 17),
                    onPressed: _busy ? null : _disconnect,
                    label: Text(context.tr('断开连接', 'Disconnect')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
