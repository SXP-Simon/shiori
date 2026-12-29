import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:shiori_ui/shiori_ui.dart';

enum ToastTone { info, success, warning, error }

typedef ToastAction = ({String label, VoidCallback onTap});

Color _surfaceColor(ColorScheme colors) {
  final dark = colors.brightness == Brightness.dark;
  return Color.alphaBlend(
    colors.primary.withValues(alpha: dark ? .05 : .035),
    (dark ? colors.surfaceContainerHigh : colors.surface).withValues(alpha: 1),
  );
}

/// Keep notices from framework widgets and plugins in the same palette.
SnackBarThemeData shioriSnackBarTheme(ThemeData theme) {
  final colors = theme.colorScheme;
  return theme.snackBarTheme.copyWith(
    behavior: SnackBarBehavior.floating,
    backgroundColor: _surfaceColor(colors),
    contentTextStyle: theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurface,
      fontWeight: FontWeight.w600,
    ),
    actionTextColor: colors.primary,
    closeIconColor: colors.onSurfaceVariant,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
      side: BorderSide(color: colors.primary.withValues(alpha: .22)),
    ),
  );
}

/// One short-lived message per window, above the current route and its sheets.
/// Never queue stale results from repeated taps or background refreshes.
void showToast(
  BuildContext context,
  String message, {
  ToastTone tone = ToastTone.info,
  IconData? icon,
  ToastAction? action,
}) {
  if (!context.mounted || message.trim().isEmpty) return;
  final overlay =
      Overlay.maybeOf(context, rootOverlay: true) ??
      Navigator.maybeOf(context, rootNavigator: true)?.overlay;
  if (overlay == null) return;
  final route = ModalRoute.of(context);
  // Some sheets invoke actions on their parent screen. Keep the message
  // above the bottom controls in either case.
  final top = route is PopupRoute || route?.isCurrent == false;
  void present() {
    if (!overlay.mounted || !context.mounted) return;
    final active = _active[overlay];
    if (active != null &&
        active.message == message &&
        active.tone == tone &&
        active.icon == icon &&
        active.top == top &&
        active.action == null &&
        action == null) {
      // Keep the existing animation and live region for duplicate taps.
      active.entry.markNeedsBuild();
      return;
    }
    active?.remove();
    final next = _Notice(overlay, message, tone, icon, action, top);
    _active[overlay] = next;
    overlay.insert(next.entry);
  }

  if (SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks) {
    WidgetsBinding.instance.addPostFrameCallback((_) => present());
  } else {
    present();
  }
}

void showSuccessToast(
  BuildContext context,
  String message, {
  IconData? icon,
  ToastAction? action,
}) => showToast(
  context,
  message,
  tone: ToastTone.success,
  icon: icon,
  action: action,
);

void showErrorToast(BuildContext context, String message) =>
    showToast(context, message, tone: ToastTone.error);

/// For a user-initiated write that has no result panel of its own. Avoid
/// reporting success until the write completes, or above a newer page.
Future<void> reportAction(
  BuildContext context,
  Future<void> Function() action, {
  required String success,
  required String failure,
  IconData? icon,
  bool Function()? isRelevant,
}) async {
  final route = ModalRoute.of(context);
  var failed = false;
  try {
    await action();
  } catch (_) {
    failed = true;
  }
  if (!context.mounted ||
      route?.isCurrent == false ||
      isRelevant?.call() == false) {
    return;
  }
  if (failed) {
    showErrorToast(context, failure);
  } else {
    showSuccessToast(context, success, icon: icon);
  }
}

void dismissToast(BuildContext context) {
  if (!context.mounted) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay != null) _active[overlay]?.remove();
}

final _active = Expando<_Notice>('Shiori toast');

class _Notice {
  _Notice(
    this.overlay,
    this.message,
    this.tone,
    this.icon,
    this.action,
    this.top,
  );
  final OverlayState overlay;
  final String message;
  final ToastTone tone;
  final IconData? icon;
  final ToastAction? action;
  final bool top;
  late final entry = OverlayEntry(builder: (_) => ShioriToast._(this));

  void remove() {
    if (!overlay.mounted || _active[overlay] != this) return;
    _active[overlay] = null;
    entry.remove();
    entry.dispose();
  }
}

class ShioriToast extends StatefulWidget {
  const ShioriToast._(this._notice);
  final _Notice _notice;

  @override
  State<ShioriToast> createState() => _ShioriToastState();
}

class _ShioriToastState extends State<ShioriToast>
    with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 175),
    reverseDuration: const Duration(milliseconds: 130),
  );
  Timer? _timer;
  bool _started = false;
  _Notice get notice => widget._notice;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _show();
    }
  }

  @override
  void didUpdateWidget(ShioriToast oldWidget) {
    super.didUpdateWidget(oldWidget);
    _show();
  }

  void _show() {
    _timer?.cancel();
    final media = MediaQuery.of(context);
    if (media.disableAnimations || media.accessibleNavigation) {
      _fade.value = 1;
    } else {
      _fade.forward();
    }
    final seconds = media.accessibleNavigation
        ? 9
        : notice.action != null
        ? 5
        : notice.tone == ToastTone.error ||
              notice.tone == ToastTone.warning ||
              notice.message.length > 36
        ? 4
        : 2;
    _timer = Timer(Duration(seconds: seconds), _hide);
  }

  Future<void> _hide() async {
    if (!mounted) return;
    final media = MediaQuery.of(context);
    if (!media.disableAnimations && !media.accessibleNavigation) {
      try {
        await _fade.reverse().orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (mounted) notice.remove();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final compact =
        media.size.width < NouveauAdaptiveShell.railBreakpoint &&
        media.size.height > 480;
    final keyboard = media.viewInsets.bottom;
    final space = media.size.height - keyboard - media.viewPadding.top;
    final tight = space < 135;
    final top = notice.top || tight;
    final bottom = keyboard > 0
        ? keyboard + (tight ? 4 : 12)
        : media.viewPadding.bottom + (compact ? 92.0 : 30.0);
    final motion = _fade.drive(CurveTween(curve: Curves.easeOutCubic));
    final lineHeight = media.textScaler.scale(14) * 1.38;
    final lines = ((space - (tight ? 32 : 54)) / lineHeight).floor().clamp(
      1,
      4,
    );
    final content = Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        type: MaterialType.transparency,
        child: _ToastSurface(notice, maxLines: lines),
      ),
    );
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: notice.action == null,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            media.viewPadding.left + 16,
            media.viewPadding.top + (tight ? 5 : 18),
            media.viewPadding.right + 16,
            bottom,
          ),
          child: Align(
            alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
            child: FadeTransition(
              opacity: motion,
              child: SlideTransition(
                position: Tween(
                  begin: Offset(0, top ? -.18 : .18),
                  end: Offset.zero,
                ).animate(motion),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToastSurface extends StatelessWidget {
  const _ToastSurface(this.notice, {required this.maxLines});
  final _Notice notice;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final accent = switch (notice.tone) {
      ToastTone.error => scheme.error,
      ToastTone.warning => scheme.tertiary,
      _ => context.nouveau.accentInk,
    };
    final icon =
        notice.icon ??
        switch (notice.tone) {
          ToastTone.info => Icons.info_outline_rounded,
          ToastTone.success => Icons.check_rounded,
          ToastTone.warning => Icons.error_outline_rounded,
          ToastTone.error => Icons.report_gmailerrorred_rounded,
        };
    final action = notice.action;
    final vertical = action == null ? 9.0 : 3.0;
    return Container(
      key: const ValueKey('shiori-toast-surface'),
      constraints: const BoxConstraints(minHeight: 48, maxWidth: 416),
      decoration: BoxDecoration(
        color: _surfaceColor(scheme),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: accent.withValues(alpha: dark ? .32 : .22)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? .33 : .14),
            blurRadius: 22,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: EdgeInsetsDirectional.fromSTEB(
        10,
        vertical,
        action == null ? 16 : 5,
        vertical,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            backgroundColor: accent.withValues(alpha: dark ? .15 : .10),
            radius: 14,
            child: Icon(icon, color: accent, size: 18),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: action == null ? 0 : 6),
              child: Text(
                notice.message,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.38,
                  color: scheme.onSurface,
                ),
              ),
            ),
          ),
          if (action != null)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.min(114, MediaQuery.sizeOf(context).width * .28),
              ),
              child: TextButton(
                onPressed: () {
                  if (_active[notice.overlay] != notice) return;
                  notice.remove();
                  action.onTap();
                },
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(action.label, maxLines: 1),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
