import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/scene_image.dart';
import 'package:shiori/data/scene_link.dart';
import 'package:shiori/data/scene_search.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/scene_matches.dart';

class SceneSearchButton extends StatelessWidget {
  const SceneSearchButton({
    super.key,
    required this.controller,
    this.bangumi = false,
  });

  final AppController controller;
  final bool bangumi;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: context.tr('以图搜番', 'Search by image'),
    icon: const Icon(Icons.image_search_rounded),
    color: context.nouveau.accentInk,
    iconSize: 22,
    onPressed: () {
      FocusScope.of(context).unfocus();
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              SceneSearchScreen(controller: controller, bangumi: bangumi),
        ),
      );
    },
  );
}

/// Choosing a file or retrieving a public image only prepares the preview.
/// Only the explicit search action may send a prepared image to trace.moe.
class SceneSearchScreen extends StatefulWidget {
  const SceneSearchScreen({
    super.key,
    required this.controller,
    this.bangumi = false,
    this.client,
    this.pick = SceneImagePicker.pick,
  });

  final AppController controller;
  final bool bangumi;
  final SceneSearchClient? client;
  final Future<Uint8List?> Function() pick;

  @override
  State<SceneSearchScreen> createState() => _SceneSearchScreenState();
}

class _SceneSearchScreenState extends State<SceneSearchScreen> {
  SceneSearchClient? _owned;
  MemoryImage? _preview;
  CancelToken? _request;
  List<SceneMatch>? _matches;
  String? _error;
  bool _searching = false;
  bool _cutBorders = true;
  bool get _busy => _request != null;

  @override
  void dispose() {
    _request?.cancel();
    _owned?.close();
    unawaited(_preview?.evict());
    super.dispose();
  }

  void _cancel() {
    _request?.cancel();
    setState(() {
      _request = null;
      _searching = false;
    });
  }

  bool _current(CancelToken token) =>
      mounted && _request == token && !token.isCancelled;

  Future<void> _choose({String? link}) async {
    if (_busy) return;
    final token = CancelToken();
    setState(() {
      _request = token;
      _error = null;
    });
    try {
      Uint8List? image;
      if (link == null) {
        image = await widget.pick();
      } else {
        final bytes = await SceneImageLink.load(link, cancelToken: token);
        if (!_current(token)) return;
        image = await prepareSceneImage(bytes);
      }
      if (image == null || !_current(token)) return;
      unawaited(_preview?.evict());
      _preview = MemoryImage(image);
      _matches = null;
    } catch (error) {
      if (!mounted || !_current(token)) return;
      _error = switch (error) {
        SceneLinkFailure(issue: SceneLinkIssue.tooLarge) ||
        SceneImageException(issue: SceneImageIssue.tooLarge) => context.tr(
          '图片太大，请选择 12 MB、1600 万像素以内的截图。',
          'Choose a screenshot up to 12 MB and 16 megapixels.',
        ),
        SceneLinkFailure(issue: SceneLinkIssue.invalidImage) ||
        SceneImageException(issue: SceneImageIssue.invalid) => context.tr(
          '无法读取图片，请换一张 JPG、PNG 或 WebP 截图。',
          'Could not read this image. Try a JPG, PNG or WebP screenshot.',
        ),
        _ when link != null => context.tr(
          '无法载入图片。请检查公开的 HTTPS 图片直链，或改用本地截图。',
          'Could not load that image. Check the public HTTPS link or choose a file.',
        ),
        _ => context.tr('未能打开图片，请重试。', 'Could not open the image. Try again.'),
      };
    } finally {
      if (_current(token)) setState(() => _request = null);
    }
  }

  Future<void> _pasteLink() async {
    if (_busy) return;
    final link = await showDialog<String>(
      context: context,
      builder: (_) => const _ImageLinkDialog(),
    );
    if (mounted && link != null && link.isNotEmpty) await _choose(link: link);
  }

  Future<void> _search() async {
    final preview = _preview;
    if (_busy || preview == null) return;
    final token = CancelToken();
    setState(() {
      _request = token;
      _searching = true;
      _error = null;
      _matches = null;
    });
    try {
      final client = widget.client ?? (_owned ??= SceneSearchClient());
      final matches = await client.search(
        preview.bytes,
        cutBorders: _cutBorders,
        cancelToken: token,
      );
      if (!_current(token)) return;
      _matches = matches.where((match) => !match.isAdult).toList();
    } catch (error) {
      if (!mounted || !_current(token)) return;
      _error = switch (error is SceneSearchFailure ? error.issue : null) {
        SceneSearchIssue.cancelled => null,
        SceneSearchIssue.invalidImage ||
        SceneSearchIssue.tooLarge => context.tr(
          '识别服务无法读取图片，请更换截图。',
          'This image could not be recognized. Try another screenshot.',
        ),
        SceneSearchIssue.busy || SceneSearchIssue.limited => context.tr(
          '识别服务繁忙，请稍后重试。',
          'Too many requests. Please try again later.',
        ),
        SceneSearchIssue.quota => context.tr(
          '当前网络的 trace.moe 识别额度已用完，请稍后再试。',
          'The trace.moe quota for this network is exhausted. Try again later.',
        ),
        SceneSearchIssue.network || SceneSearchIssue.timeout => context.tr(
          '连接 trace.moe 超时或网络不可用，请检查网络后重试。',
          'Could not reach trace.moe. Check your connection and try again.',
        ),
        _ => context.tr(
          '识别服务暂时不可用，请稍后重试。',
          'Image search is unavailable. Try again later.',
        ),
      };
    } finally {
      if (_current(token)) {
        setState(() {
          _request = null;
          _searching = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.nouveau;
    final text = theme.textTheme;
    final helper = text.bodySmall?.copyWith(
      color: palette.scheme.onSurfaceVariant,
      height: 1.55,
    );
    final image = _preview;
    final matches = _matches;
    final upload = context.tr('开始识别', 'Find matches');
    final choose = context.tr('选择动画截图', 'Choose an anime screenshot');
    final ready = matches == null && image != null && !_busy;
    final media = MediaQuery.of(context);
    final pinAction = ready && media.size.height - media.padding.vertical > 310;
    final compact = media.size.width < 410 || media.textScaler.scale(14) > 18;
    final submit = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('仅将预览图发送至 trace.moe', 'Sends the preview to trace.moe'),
          style: helper,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        NouveauVineButton(
          onPressed: _search,
          label: upload,
          icon: Icons.image_search_rounded,
        ),
      ],
    );
    void trace() => ShioriShare.openWithFeedback(context, 'https://trace.moe/');
    return Scaffold(
      appBar: AppBar(
        titleSpacing: compact ? 4 : null,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(context.tr('以图搜番', 'Search by image')),
        ),
        actions: [
          if (compact)
            IconButton(
              tooltip: context.tr('访问 trace.moe', 'Visit trace.moe'),
              onPressed: trace,
              icon: const Icon(Icons.info_outline_rounded),
            )
          else
            TextButton(onPressed: trace, child: const Text('trace.moe')),
          const SizedBox(width: 8),
        ],
      ),
      bottomNavigationBar: pinAction
          ? SafeArea(
              top: false,
              child: Align(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                    child: submit,
                  ),
                ),
              ),
            )
          : null,
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              // Each step starts with its preview and controls visible.
              key: ValueKey((_searching, image, matches, _error)),
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
              children: [
                if (_error case final message?) ...[
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      message,
                      style: text.bodyMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (matches == null && !_searching)
                  PrismPress(
                    borderRadius: BorderRadius.circular(24),
                    onTap: _busy ? null : _choose,
                    child: Container(
                      clipBehavior: Clip.antiAlias,
                      constraints: const BoxConstraints(minHeight: 156),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: palette.accentStroke),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            palette.accentFill,
                            palette.scheme.surfaceContainerLow,
                          ],
                        ),
                      ),
                      child: _busy
                          ? const NouveauStreamingShimmer(
                              height: 168,
                              radius: 24,
                            )
                          : image != null
                          ? Image(
                              image: image,
                              fit: BoxFit.contain,
                              height: 208,
                              semanticLabel: context.tr(
                                '截图预览',
                                'Screenshot preview',
                              ),
                            )
                          : Padding(
                              padding: const EdgeInsets.all(28),
                              child: Column(
                                children: [
                                  Icon(
                                    Icons.add_photo_alternate_outlined,
                                    size: 44,
                                    color: palette.accentInk,
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    choose,
                                    style: text.titleMedium,
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'JPG · PNG · WebP    ≤\u00a012\u00a0MB',
                                    style: helper,
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                    ),
                  )
                else if (image != null)
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image(
                          image: image,
                          width: 94,
                          height: 56,
                          fit: BoxFit.contain,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          _searching
                              ? context.tr('正在比对画面…', 'Looking for matches…')
                              : context.tr('识别结果', 'Matches'),
                          style: text.titleMedium,
                        ),
                      ),
                      if (!_searching)
                        IconButton(
                          tooltip: context.tr('更换截图', 'Change screenshot'),
                          onPressed: _busy ? null : _choose,
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                        ),
                    ],
                  ),
                if (_busy)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _cancel,
                      child: Text(context.tr('取消', 'Cancel')),
                    ),
                  )
                else if (matches == null) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (image != null)
                        TextButton.icon(
                          icon: const Icon(
                            Icons.photo_library_outlined,
                            size: 18,
                          ),
                          label: Text(context.tr('更换截图', 'Change screenshot')),
                          onPressed: _choose,
                        ),
                      TextButton.icon(
                        icon: const Icon(Icons.link_rounded, size: 20),
                        label: Text(context.tr('使用图片链接', 'Use an image link')),
                        onPressed: _pasteLink,
                      ),
                    ],
                  ),
                  if (image != null)
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('自动裁去黑边', 'Trim black borders')),
                      value: _cutBorders,
                      onChanged: (v) => setState(() => _cutBorders = v),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    image == null
                        ? context.tr(
                            '请选用保留原始比例的动画正片截图。尽量避开字幕、水印和拼图，插画与漫画通常无法识别。',
                            'Choose an uncropped frame from an anime. Avoid subtitles, logos and collages. Illustrations and manga rarely match.',
                          )
                        : context.tr(
                            '确认画面中没有隐私信息后再识别。',
                            'Check the preview for private details before searching.',
                          ),
                    style: text.bodyMedium,
                  ),
                  const SizedBox(height: 10),
                  if (image == null)
                    Text(
                      context.tr(
                        '点「开始识别」后，Shiori 才会把处理后的图片发给 trace.moe。文件名、图片链接和照片元数据不会随图提交。',
                        'Only tapping “Find matches” sends the processed image to trace.moe. Shiori omits the file name, image URL and photo metadata.',
                      ),
                      style: helper,
                    ),
                ],
                if (ready && !pinAction) ...[
                  const SizedBox(height: 18),
                  submit,
                ],
                if (_searching)
                  for (var i = 0; i < 3; i++) const SceneMatchSkeleton(),
                if (matches != null) ...[
                  const SizedBox(height: 12),
                  if (matches.isEmpty || matches.first.similarity < .9)
                    Text(
                      matches.isEmpty
                          ? context.tr(
                              '没有找到匹配画面，请换一张动画截图。',
                              'No matching frames. Try another screenshot.',
                            )
                          : context.tr(
                              '相似度偏低，请对照画面确认，或换一张截图。',
                              'Low similarity. Compare the frames or try another screenshot.',
                            ),
                      style: text.bodyMedium,
                    ),
                  if (!_busy)
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: Text(context.tr('返回预览', 'Back to preview')),
                          onPressed: () => setState(() {
                            _matches = null;
                            _error = null;
                          }),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.link_rounded, size: 18),
                          label: Text(
                            context.tr('使用图片链接', 'Use an image link'),
                          ),
                          onPressed: _pasteLink,
                        ),
                      ],
                    ),
                  for (final m in matches)
                    SceneMatchCard(
                      key: ObjectKey(m),
                      match: m,
                      controller: widget.controller,
                      bangumi: widget.bangumi || widget.controller.useBangumi,
                      preview: image!,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ImageLinkDialog extends StatefulWidget {
  const _ImageLinkDialog();

  @override
  State<_ImageLinkDialog> createState() => _ImageLinkDialogState();
}

class _ImageLinkDialogState extends State<_ImageLinkDialog> {
  final _link = TextEditingController();

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  void _preview() {
    final link = _link.text.trim();
    if (link.isNotEmpty) Navigator.pop(context, link);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(context.tr('图片链接', 'Image link')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _link,
          autofocus: true,
          onSubmitted: (_) => _preview(),
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.go,
          decoration: const InputDecoration(hintText: 'https://'),
        ),
        const SizedBox(height: 12),
        Text(
          context.tr(
            '预览会访问图片所在的网站。请使用公开的 HTTPS 图片直链。',
            'Preview contacts the image host. Use a direct, public HTTPS link.',
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('取消', 'Cancel')),
      ),
      TextButton(
        onPressed: _preview,
        child: Text(context.tr('载入预览', 'Load preview')),
      ),
    ],
  );
}
