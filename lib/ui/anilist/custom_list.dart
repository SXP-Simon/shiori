import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

import 'common.dart';

/// Creating an account list is separate from saving membership on a title.
Future<String?> createAniListGroup(
  BuildContext context,
  AppController controller,
  AniListKind kind,
) async {
  final viewerId = controller.anilistUser?.id;
  if (viewerId == null || !controller.isAniListAuthenticated || !kind.isMedia) {
    return null;
  }
  final session = controller.aniListSession;
  final epoch = session.epoch;
  String input = '';
  String? attempted;
  Object? failure;
  bool busy = false;
  final name = await showNouveauGlassBottomSheet<String>(
    context: context,
    title: context.tr('创建分组', 'Create list'),
    titleIcon: Icons.create_new_folder_outlined,
    child: ListenableBuilder(
      listenable: session,
      builder: (sheet, _) {
        bool current() =>
            epoch == session.epoch &&
            context.mounted &&
            controller.anilistUser?.id == viewerId &&
            controller.isAniListAuthenticated;
        if (!current()) {
          return NouveauButton(
            variant: NouveauButtonVariant.text,
            onPressed: () => finishAniListRoute(sheet),
            label: Text(
              sheet.tr('账号已变更，请关闭', 'Account changed. Close this sheet.'),
            ),
          );
        }
        return StatefulBuilder(
          builder: (form, update) {
            Future<void> save() async {
              final value = input.trim();
              if (busy || value.isEmpty || !current()) return;
              final route = ModalRoute.of(form);
              update(() {
                busy = true;
                failure = null;
              });
              try {
                final result = await controller.anilist.createCustomList(
                  viewerId: viewerId,
                  token: controller.anilistToken,
                  kind: kind,
                  name: value,
                  isActive: () =>
                      current() && form.mounted && route?.isActive == true,
                  alreadySubmitted: value == attempted,
                  onSubmit: () => attempted = value,
                );
                if (!form.mounted) return;
                finishAniListRoute(form, current() ? result : null);
              } catch (e) {
                if (!form.mounted) return;
                if (!current()) {
                  finishAniListRoute(form);
                  return;
                }
                update(() {
                  busy = false;
                  failure = e;
                });
              }
            }

            return PopScope(
              canPop: !busy,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    kind == AniListKind.anime
                        ? form.tr(
                            '分组将立即创建在 AniList 动画列表中。',
                            'Creates a new anime list on AniList immediately.',
                          )
                        : form.tr(
                            '分组将立即创建在 AniList 漫画列表中。',
                            'Creates a new manga list on AniList immediately.',
                          ),
                  ),
                  const SizedBox(height: 12),
                  NouveauTextField(
                    fieldKey: const ValueKey('anilist-group-name'),
                    enabled: !busy,
                    autofocus: true,
                    label: form.tr('分组名称', 'List name'),
                    onChanged: (text) => update(() {
                      input = text;
                      failure = null;
                    }),
                    onSubmitted: (_) => save(),
                  ),
                  if (failure != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      aniListError(form, failure!),
                      style: TextStyle(color: Theme.of(form).colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 18),
                  NouveauVineButton(
                    label: busy
                        ? form.tr('创建中…', 'Creating…')
                        : form.tr('创建', 'Create'),
                    onPressed: busy || input.trim().isEmpty ? null : save,
                  ),
                  NouveauButton(
                    variant: NouveauButtonVariant.text,
                    onPressed: busy ? null : () => Navigator.pop(form),
                    label: Text(form.tr('取消', 'Cancel')),
                  ),
                ],
              ),
            );
          },
        );
      },
    ),
  );
  return epoch == session.epoch ? name : null;
}
