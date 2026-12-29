part of 'community.dart';

typedef _MessageTarget = ({AniListRef recipient, int viewerId});

/// Always open the composer for a resolved profile, never a name copied from
/// a link. The editor is bound to the account that opened it.
class AniListMessageButton extends StatefulWidget {
  const AniListMessageButton({
    super.key,
    required this.controller,
    required this.recipient,
  });

  final AppController controller;
  final AniListRef recipient;

  @override
  State<AniListMessageButton> createState() => _AniListMessageButtonState();
}

class _AniListMessageButtonState extends State<AniListMessageButton> {
  bool _busy = false;

  Future<void> _write() async {
    final controller = widget.controller;
    final recipient = widget.recipient;
    final viewer = controller.anilistUser?.id;
    if (_busy || viewer == null || !controller.isAniListAuthenticated) return;
    final epoch = controller.aniListSession.epoch;
    bool active() =>
        mounted &&
        widget.controller == controller &&
        widget.recipient.id == recipient.id &&
        widget.recipient.name == recipient.name &&
        controller.aniListSession.epoch == epoch &&
        controller.anilistUser?.id == viewer &&
        ModalRoute.of(context)?.isCurrent == true;
    setState(() => _busy = true);
    try {
      await controller.anilist.checkMessageRecipient(
        token: controller.anilistToken,
        viewerId: viewer,
        recipient: recipient,
      );
      if (!active() || !mounted) return;
      final id = await Navigator.of(context).push<int>(
        MaterialPageRoute(
          builder: (_) => _CommunityEditor(
            controller: controller,
            epoch: epoch,
            message: (recipient: recipient, viewerId: viewer),
          ),
        ),
      );
      if (id == null || !active() || !mounted) return;
      await pushAniListPage(
        context,
        AniListDiscussionScreen(controller: controller, id: id),
      );
    } catch (e) {
      if (active() && mounted) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final recipient = widget.recipient;
    final controller = widget.controller;
    if (!controller.isAniListAuthenticated ||
        controller.anilistUser == null ||
        recipient.id == controller.anilistUser?.id ||
        recipient.id <= 0 ||
        recipient.kind != AniListKind.user) {
      return const SizedBox.shrink();
    }
    return NouveauTheaterRoutePill(
      label: _busy
          ? context.tr('核对中…', 'Checking…')
          : context.tr('留言', 'Message'),
      icon: Icons.mail_outline_rounded,
      onTap: _busy ? null : _write,
    );
  }
}

String _visibility(BuildContext context, bool private) => private
    ? context.tr('仅你和收件人可见。', 'Only you and the recipient can see this.')
    : context.tr(
        '任何人都能在对方的主页看到这条留言。',
        'Anyone can read this on their profile.',
      );

class _MessageHeader extends StatelessWidget {
  const _MessageHeader({
    required this.recipient,
    required this.private,
    required this.onChanged,
  });

  final AniListRef recipient;
  final bool private;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final label = context.tr('私密留言', 'Private message');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            AniListPortrait(recipient, width: 40, height: 40, radius: 14),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                context.isChinese
                    ? '给 @${recipient.name}'
                    : 'To @${recipient.name}',
                style: text.titleMedium,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: Text(label, style: text.titleSmall)),
            Semantics(
              label: label,
              child: Switch.adaptive(value: private, onChanged: onChanged),
            ),
          ],
        ),
        Text(
          _visibility(context, private),
          style: text.bodySmall?.copyWith(
            color: private
                ? context.nouveau.scheme.onSurfaceVariant
                : context.nouveau.scheme.primary,
          ),
        ),
        const SizedBox(height: 14),
      ],
    );
  }
}
