import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori/data/reading/reading_tracker_target.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/entry_number_input.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Opens an explicit confirmation sheet to write volume/chapter progress back
/// to Bangumi and/or AniList. Reading progress is never synced automatically.
Future<bool> showReadingProgressSyncSheet(
  BuildContext context, {
  required AppController controller,
  required ReadingTrackerTarget target,
  String? subtitleHint,
}) async {
  if (!target.hasTrackableId) return false;
  final result = await showNouveauGlassBottomSheet<bool>(
    context: context,
    title: context.tr('回写阅读进度', 'Sync reading progress'),
    titleIcon: Icons.cloud_done_outlined,
    child: _ReadingProgressSyncBody(
      controller: controller,
      target: target,
      subtitleHint: subtitleHint,
    ),
  );
  return result == true;
}

class _ReadingProgressSyncBody extends StatefulWidget {
  const _ReadingProgressSyncBody({
    required this.controller,
    required this.target,
    this.subtitleHint,
  });

  final AppController controller;
  final ReadingTrackerTarget target;
  final String? subtitleHint;

  @override
  State<_ReadingProgressSyncBody> createState() =>
      _ReadingProgressSyncBodyState();
}

class _ReadingProgressSyncBodyState extends State<_ReadingProgressSyncBody> {
  late final TextEditingController _volumeController = TextEditingController(
    text: widget.target.suggestedVolume?.toString() ?? '',
  );
  late final TextEditingController _chapterController = TextEditingController(
    text: widget.target.suggestedChapter?.toString() ?? '',
  );

  late final int _bgmEpoch = widget.controller.bangumi.epoch;
  late final int _alEpoch = widget.controller.aniListSession.epoch;

  late bool _syncBangumi =
      widget.target.hasBangumi && widget.controller.bangumi.authenticated;
  late bool _syncAniList =
      widget.target.hasAniList && widget.controller.isAniListAuthenticated;

  bool _loadingBaseline = false;
  bool _saving = false;
  String? _bgmBaseline;
  String? _alBaseline;
  String? _volumeError;
  String? _chapterError;
  String? _formError;

  @override
  void initState() {
    super.initState();
    unawaited(_loadBaselines());
  }

  @override
  void dispose() {
    _volumeController.dispose();
    _chapterController.dispose();
    super.dispose();
  }

  bool get _accountChanged =>
      _bgmEpoch != widget.controller.bangumi.epoch ||
      _alEpoch != widget.controller.aniListSession.epoch;

  Future<void> _loadBaselines() async {
    final bgmId = widget.target.title.bangumiId;
    final alId = widget.target.title.aniListId;
    final fetchBgm =
        bgmId != null && bgmId > 0 && widget.controller.bangumi.authenticated;
    final fetchAl =
        alId != null && alId > 0 && widget.controller.isAniListAuthenticated;
    if (!fetchBgm && !fetchAl) return;

    setState(() => _loadingBaseline = true);
    String? bgmText;
    String? alText;
    try {
      if (fetchBgm) {
        final entry = await widget.controller.bangumi.client.collection(bgmId);
        if (!mounted || _accountChanged) return;
        if (entry != null) {
          bgmText = '${entry.volumes} 卷 · ${entry.progress} 话';
        }
      }
      if (fetchAl) {
        final entry = await widget.controller.fetchAniListReadingBaseline(
          mediaId: alId,
          expectedEpoch: _alEpoch,
        );
        if (!mounted || _accountChanged) return;
        if (entry != null) {
          alText = '${entry.progressVolumes} 卷 · ${entry.progress} 话';
        }
      }
    } catch (_) {
      // Missing baseline preview does not prevent manual explicit confirmation.
    }
    if (!mounted) return;
    setState(() {
      _loadingBaseline = false;
      _bgmBaseline = bgmText;
      _alBaseline = alText;
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (_accountChanged) {
      setState(() {
        _formError = context.tr(
          '账号已切换，请关闭后重新打开确认页。',
          'Your account changed. Close and reopen this sheet to retry.',
        );
      });
      return;
    }
    if (!_syncBangumi && !_syncAniList) {
      setState(() {
        _formError = context.tr(
          '请至少选择一个已连接的同步平台。',
          'Select at least one connected platform to update.',
        );
      });
      return;
    }

    final rawVol = _volumeController.text.trim();
    final rawCh = _chapterController.text.trim();
    final volume = rawVol.isEmpty ? null : _volumeController.wholeNumber;
    final chapter = rawCh.isEmpty ? null : _chapterController.wholeNumber;

    String? volErr;
    String? chErr;
    if (rawVol.isNotEmpty && volume == null) {
      volErr = context.tr(
        '请输入完整的非负整数卷号（不含小数、分隔符或换行）。',
        'Enter a whole non-negative volume number.',
      );
    }
    if (rawCh.isNotEmpty && chapter == null) {
      chErr = context.tr(
        '请输入完整的非负整数话/章数（不含小数、分隔符或换行）。',
        'Enter a whole non-negative chapter number.',
      );
    }
    if (volErr != null || chErr != null) {
      setState(() {
        _volumeError = volErr;
        _chapterError = chErr;
        _formError = null;
      });
      return;
    }
    if (volume == null && chapter == null) {
      setState(() {
        _volumeError = null;
        _chapterError = null;
        _formError = context.tr(
          '请至少填写卷号或话/章数之一；留空项将保持原值不变。',
          'Enter at least a volume or chapter number. Blank fields stay untouched.',
        );
      });
      return;
    }

    setState(() {
      _saving = true;
      _volumeError = null;
      _chapterError = null;
      _formError = null;
    });

    try {
      if (_syncBangumi && widget.target.hasBangumi) {
        await widget.controller.bangumi.saveBookProgress(
          subjectId: widget.target.title.bangumiId!,
          episodes: chapter,
          volumes: volume,
          expectedEpoch: _bgmEpoch,
        );
        if (!mounted || _accountChanged) {
          if (mounted) {
            setState(() {
              _saving = false;
              _formError = context.tr(
                '账号已切换，已停止后续回写。',
                'Account changed. Remaining writes were aborted.',
              );
            });
          }
          return;
        }
      }
      if (_syncAniList && widget.target.hasAniList) {
        await widget.controller.saveAniListReadingProgress(
          mediaId: widget.target.title.aniListId!,
          progress: chapter,
          progressVolumes: volume,
          expectedEpoch: _alEpoch,
        );
        if (!mounted || _accountChanged) {
          if (mounted) {
            setState(() {
              _saving = false;
              _formError = context.tr(
                '账号已切换，已停止后续回写。',
                'Account changed. Remaining writes were aborted.',
              );
            });
          }
          return;
        }
      }
      if (!mounted) return;
      showSuccessToast(
        context,
        context.tr('已回写阅读进度', 'Reading progress synced'),
        icon: Icons.cloud_done_rounded,
      );
      Navigator.of(context).pop(true);
    } on LocalizedStateError catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formError = context.tr(error.message, error.english);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formError = context.tr(
          '回写失败，请检查网络连接与登录状态后重试。',
          'Sync failed. Check your connection and sign-in state.',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = Theme.of(context).textTheme;
    final canBgm =
        widget.target.hasBangumi && widget.controller.bangumi.authenticated;
    final canAl =
        widget.target.hasAniList && widget.controller.isAniListAuthenticated;
    final hasAnyAuth = canBgm || canAl;

    return PopScope(
      canPop: !_saving,
      child: ExcludeFocus(
        excluding: _saving,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.target.title.name,
              style: type.itemTitle?.copyWith(color: scheme.onSurface),
            ),
            if (widget.subtitleHint != null &&
                widget.subtitleHint!.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                widget.subtitleHint!,
                style: type.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 12),
            if (!hasAnyAuth)
              NouveauNoticeBanner(
                icon: Icons.account_circle_outlined,
                message: context.tr(
                  '请先在设置中登录关联的 Bangumi 或 AniList 账号后再回写进度。',
                  'Sign in to the linked Bangumi or AniList account before syncing progress.',
                ),
              )
            else ...[
              if (widget.target.hasBangumi)
                NouveauSwitchTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Bangumi'),
                  subtitle: Text(
                    canBgm
                        ? (_bgmBaseline != null
                              ? context.tr(
                                  '当前远端：$_bgmBaseline',
                                  'Remote: $_bgmBaseline',
                                )
                              : (_loadingBaseline
                                    ? context.tr('正在读取远端进度…', 'Loading remote…')
                                    : context.tr(
                                        '未填写项将保持原值',
                                        'Blank fields stay untouched',
                                      )))
                        : context.tr('未登录 Bangumi', 'Bangumi not signed in'),
                  ),
                  value: _syncBangumi,
                  onChanged: _saving || !canBgm
                      ? null
                      : (v) => setState(() {
                          _syncBangumi = v;
                          _formError = null;
                        }),
                ),
              if (widget.target.hasAniList)
                NouveauSwitchTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('AniList'),
                  subtitle: Text(
                    canAl
                        ? (_alBaseline != null
                              ? context.tr(
                                  '当前远端：$_alBaseline',
                                  'Remote: $_alBaseline',
                                )
                              : (_loadingBaseline
                                    ? context.tr('正在读取远端进度…', 'Loading remote…')
                                    : context.tr(
                                        '未填写项将保持原值',
                                        'Blank fields stay untouched',
                                      )))
                        : context.tr('未登录 AniList', 'AniList not signed in'),
                  ),
                  value: _syncAniList,
                  onChanged: _saving || !canAl
                      ? null
                      : (v) => setState(() {
                          _syncAniList = v;
                          _formError = null;
                        }),
                ),
              const SizedBox(height: 12),
              NouveauTextField(
                key: const ValueKey('sync_volume_field'),
                fieldKey: const ValueKey('sync_volume_input'),
                controller: _volumeController,
                enabled: !_saving,
                minLines: 1,
                maxLines: 2,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                label: context.tr('已完成卷数（留空保持不变）', 'Volumes read (optional)'),
                hint: context.tr('例如 3', 'e.g. 3'),
                error: _volumeError,
                onChanged: (_) {
                  if (_volumeError != null || _formError != null) {
                    setState(() {
                      _volumeError = null;
                      _formError = null;
                    });
                  }
                },
              ),
              const SizedBox(height: 12),
              NouveauTextField(
                key: const ValueKey('sync_chapter_field'),
                fieldKey: const ValueKey('sync_chapter_input'),
                controller: _chapterController,
                enabled: !_saving,
                minLines: 1,
                maxLines: 2,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                label: context.tr(
                  '已完成话/章数（留空保持不变）',
                  'Chapters read (optional)',
                ),
                hint: context.tr('例如 12', 'e.g. 12'),
                error: _chapterError,
                onSubmitted: (_) => _submit(),
                onChanged: (_) {
                  if (_chapterError != null || _formError != null) {
                    setState(() {
                      _chapterError = null;
                      _formError = null;
                    });
                  }
                },
              ),
              const SizedBox(height: 8),
              Text(
                context.tr(
                  '仅在你点击「确认回写」时写入；翻页不会自动发送请求，未填写的计数与私密状态保持不变。',
                  'Writes only when you confirm. Turning pages never syncs automatically, and blank counts or privacy remain unchanged.',
                ),
                style: type.helpParagraph?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            if (_formError != null) ...[
              const SizedBox(height: 10),
              NouveauFormMessage.error(_formError!),
            ],
            const SizedBox(height: 16),
            NouveauButton(
              key: const ValueKey('sync_confirm_button'),
              icon: const Icon(Icons.cloud_done_outlined),
              loading: _saving,
              loadingLabel: context.tr('正在回写', 'Syncing'),
              label: Text(context.tr('确认回写', 'Confirm sync')),
              onPressed: _saving || !hasAnyAuth ? null : _submit,
            ),
            const SizedBox(height: 8),
            NouveauButton(
              variant: NouveauButtonVariant.outlined,
              label: Text(context.tr('取消', 'Cancel')),
              onPressed: _saving
                  ? null
                  : () => Navigator.of(context).pop(false),
            ),
          ],
        ),
      ),
    );
  }
}
