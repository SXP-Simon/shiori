import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'common.dart';

export 'images.dart' show showAniListImage;

/// A route loads against a single viewer. If login happens inside this route,
/// rebuild its account-dependent controls before enabling any further writes.
class AniListResource<T> extends StatefulWidget {
  const AniListResource({
    super.key,
    required this.controller,
    required this.load,
    required this.builder,
    this.loading,
    this.errorBuilder,
    this.revision = 0,
  });
  final AppController controller;
  final Future<T> Function() load;
  final Widget Function(BuildContext, T, Future<void> Function()) builder;
  final Widget? loading;
  final int revision;
  final Widget Function(BuildContext, Object, VoidCallback)? errorBuilder;

  @override
  State<AniListResource<T>> createState() => _AniListResourceState<T>();
}

class _AniListResourceState<T> extends State<AniListResource<T>> {
  T? _value;
  Object? _error;
  int _request = 0;
  late int _epoch;
  @override
  void initState() {
    super.initState();
    _epoch = widget.controller.aniListSession.epoch;
    widget.controller.aniListSession.addListener(_changed);
    _load();
  }

  @override
  void didUpdateWidget(covariant AniListResource<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision != oldWidget.revision) _load();
  }

  void _changed() {
    if (_epoch == widget.controller.aniListSession.epoch) return;
    _epoch = widget.controller.aniListSession.epoch;
    _value = null;
    _load();
  }

  @override
  void dispose() {
    widget.controller.aniListSession.removeListener(_changed);
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() => _error = null);
    try {
      final value = await widget.controller.aniListSession.refreshFrom(
        widget.load(),
      );
      if (mounted && request == _request) setState(() => _value = value);
    } catch (e) {
      if (!mounted || request != _request) return;
      if (_value != null) {
        showErrorToast(context, aniListError(context, e));
      } else {
        setState(() => _error = e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = _value;
    if (value != null) return widget.builder(context, value, _load);
    if (_error != null) {
      return widget.errorBuilder?.call(context, _error!, _load) ??
          AniListFailure(_error!, retry: _load);
    }
    return widget.loading ?? const AniListSkeletonList();
  }
}

Future<void> shareAniList(
  BuildContext context,
  AppController controller, {
  required String title,
  required String url,
  required String subject,
  AniListMediaInfo? media,
  String? score,
  String? malUrl,
}) => ShioriShare.showShareSheet(
  context,
  title: title,
  subject: subject,
  score: score,
  anime: media == null
      ? null
      : AnimeShare(title: title, chinese: context.isChinese, aniList: media),
  primaryUrl: url,
  anilistUrl: url,
  malUrl: malUrl,
  onPostToAniList: controller.isAniListAuthenticated
      ? (text) async {
          final posted = await showAniListPostActivitySheet(
            context,
            controller,
            defaultText: media == null ? '[$title]($url)' : text,
          );
          if (posted == true && context.mounted) {
            showSuccessToast(
              context,
              context.tr('已发布到 AniList 公开动态', 'Posted publicly on AniList'),
            );
          }
        }
      : null,
);

class AniListFacts extends StatelessWidget {
  const AniListFacts(this.facts, {super.key});
  final Map<String, String> facts;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = context.nouveau;
    return LayoutBuilder(
      builder: (context, box) {
        final columns =
            (box.maxWidth /
                    (148 *
                        (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
                          1,
                          2,
                        )))
                .floor()
                .clamp(1, 5);
        return Wrap(
          spacing: 12,
          runSpacing: 14,
          children: [
            for (final fact in facts.entries)
              SizedBox(
                width: (box.maxWidth - (columns - 1) * 12) / columns,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fact.key,
                      style: text.labelSmall?.copyWith(
                        color: palette.scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 3),
                    SelectableText(
                      fact.value,
                      style: text.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class AniListPicker extends StatelessWidget {
  const AniListPicker({
    super.key,
    required this.title,
    required this.values,
    required this.selected,
    required this.onChanged,
    this.icon = Icons.sort_rounded,
  });
  final String title;
  final Map<String, String> values;
  final String selected;
  final ValueChanged<String> onChanged;
  final IconData icon;
  @override
  Widget build(BuildContext context) => NouveauTheaterRoutePill(
    label: values[selected] ?? title,
    icon: icon,
    iconColor: context.nouveau.scheme.primary,
    onTap: () async {
      final choice = await showNouveauSelectOptionSheet<String>(
        context: context,
        title: title,
        titleIcon: icon,
        selectedValue: selected,
        options: [
          for (final entry in values.entries)
            NouveauSelectOption(
              value: entry.key,
              label: entry.value,
              icon: icon,
            ),
        ],
      );
      if (context.mounted && choice != null && choice != selected) {
        onChanged(choice);
      }
    },
  );
}

class AniListLanguagePicker extends StatelessWidget {
  const AniListLanguagePicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });
  final String selected;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) => AniListPicker(
    title: context.tr('配音语言', 'Voice language'),
    values: {
      '': context.tr('全部语种', 'All languages'),
      for (final key in aniListVoiceLanguages.keys)
        key: aniListLabel(key, chinese: context.isChinese),
    },
    selected: selected,
    onChanged: onChanged,
    icon: Icons.translate_rounded,
  );
}
