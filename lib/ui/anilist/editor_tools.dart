import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_markup.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

import 'common.dart';
import 'private_content.dart';
import 'rich_text.dart';

/// Formatting controls shared by quick replies, activities and the full editor.
/// Previewing never submits the draft or contacts the AniList API.
class AniListEditorTools extends StatelessWidget {
  const AniListEditorTools({
    super.key,
    required this.controller,
    required this.editor,
    required this.focus,
    this.enabled = true,
    this.privateMessage = false,
    this.onChanged,
  });

  final AppController controller;
  final TextEditingController editor;
  final FocusNode focus;
  final bool enabled;
  final bool privateMessage;
  final VoidCallback? onChanged;

  TextSelection get _range => editor.selection.isValid
      ? editor.selection
      : TextSelection.collapsed(offset: editor.text.length);

  void _insert(
    String before, {
    String? content,
    String after = '',
    bool select = false,
  }) {
    final range = _range;
    final body = content ?? range.textInside(editor.text);
    final start = range.start + before.length;
    final end = start + body.length;
    editor.value = TextEditingValue(
      text: editor.text.replaceRange(
        range.start,
        range.end,
        '$before$body$after',
      ),
      selection: select || body.isEmpty
          ? TextSelection(baseOffset: start, extentOffset: end)
          : TextSelection.collapsed(offset: end + after.length),
    );
    onChanged?.call();
    focus.requestFocus();
  }

  void _quote() {
    final range = _range;
    final before = range.textBefore(editor.text);
    final prefix = before.isNotEmpty && !before.endsWith('\n') ? '\n' : '';
    _insert(
      '$prefix> ',
      content: range.textInside(editor.text).replaceAll('\n', '\n> '),
      after: '\n\n',
    );
  }

  Future<void> _link(BuildContext context, {required bool image}) async {
    final epoch = controller.aniListSession.epoch;
    final selected = _range.textInside(editor.text).trim();
    final initial = aniListMarkupUrl(selected, image: image);
    final url = await showNouveauGlassBottomSheet<String>(
      context: context,
      title: image
          ? context.tr('插入网络图片', 'Insert image')
          : context.tr('插入链接', 'Insert link'),
      titleIcon: image ? Icons.image_outlined : Icons.link_rounded,
      child: aniListPrivateOverlay(
        controller.aniListSession,
        epoch,
        _LinkInput(image: image, initial: initial ?? ''),
      ),
    );
    if (!context.mounted ||
        url == null ||
        epoch != controller.aniListSession.epoch) {
      return;
    }
    final escaped = url.replaceAll('(', '%28').replaceAll(')', '%29');
    if (image) {
      _insert(
        '![',
        content: initial == null ? selected : '',
        after: ']($escaped)',
      );
    } else {
      final label = selected.isNotEmpty && initial == null
          ? selected
          : context.tr('链接', 'Link');
      _insert(
        '[',
        content: label,
        after: ']($escaped)',
        select: label == context.tr('链接', 'Link'),
      );
    }
  }

  void _preview(BuildContext context) {
    if (editor.text.trim().isEmpty) {
      aniListToast(context, context.tr('请先输入内容', 'Enter some text first'));
      return;
    }
    final epoch = controller.aniListSession.epoch;
    final html = previewAniListMarkdown(editor.text);
    FocusScope.of(context).unfocus();
    showNouveauGlassBottomSheet<void>(
      context: context,
      title: context.tr('本地预览', 'Local preview'),
      titleIcon: Icons.visibility_outlined,
      child: ListenableBuilder(
        listenable: controller.aniListSession,
        builder: (ctx, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (controller.aniListSession.epoch == epoch)
              AniListRichText(
                controller: controller,
                source: html,
                privateMessage: privateMessage,
              )
            else
              Text(
                ctx.tr(
                  '账号已变更，请重新打开',
                  'Your account changed. Reopen this page.',
                ),
              ),
            const SizedBox(height: 16),
            NouveauVineButton(
              secondary: true,
              label: ctx.tr('返回编辑', 'Back to editor'),
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget tool(IconData icon, String label, VoidCallback onTap) => IconButton(
      tooltip: label,
      icon: Icon(icon, size: 20),
      onPressed: enabled ? onTap : null,
    );
    return Row(
      children: [
        Expanded(
          child: NouveauDragScroll(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  tool(
                    Icons.image_outlined,
                    context.tr('插入网络图片', 'Insert image'),
                    () => _link(context, image: true),
                  ),
                  tool(
                    Icons.visibility_off_outlined,
                    context.tr('标记剧透', 'Spoiler'),
                    () => _insert('~!', after: '!~'),
                  ),
                  tool(
                    Icons.format_quote_rounded,
                    context.tr('引用', 'Quote'),
                    _quote,
                  ),
                  tool(
                    Icons.link_rounded,
                    context.tr('插入链接', 'Insert link'),
                    () => _link(context, image: false),
                  ),
                  tool(
                    Icons.format_bold_rounded,
                    context.tr('粗体', 'Bold'),
                    () => _insert('**', after: '**'),
                  ),
                  tool(
                    Icons.format_italic_rounded,
                    context.tr('斜体', 'Italic'),
                    () => _insert('_', after: '_'),
                  ),
                ],
              ),
            ),
          ),
        ),
        tool(
          Icons.visibility_outlined,
          context.tr('预览', 'Preview'),
          () => _preview(context),
        ),
      ],
    );
  }
}

class _LinkInput extends StatefulWidget {
  const _LinkInput({required this.image, required this.initial});
  final bool image;
  final String initial;

  @override
  State<_LinkInput> createState() => _LinkInputState();
}

class _LinkInputState extends State<_LinkInput> {
  late final _input = TextEditingController(text: widget.initial);
  bool _invalid = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _accept() {
    final url = aniListMarkupUrl(_input.text, image: widget.image);
    if (url == null) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop(url);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: _input,
        autofocus: true,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.done,
        enableIMEPersonalizedLearning: false,
        enableSuggestions: false,
        autocorrect: false,
        onSubmitted: (_) => _accept(),
        decoration: InputDecoration(
          hintText: widget.image
              ? context.tr('粘贴图片直链', 'Paste a direct image URL')
              : context.tr('粘贴网页链接', 'Paste a web link'),
          errorText: _invalid
              ? context.tr('请输入有效的网页地址', 'Enter a valid web address.')
              : null,
        ),
      ),
      const SizedBox(height: 14),
      NouveauVineButton(label: context.tr('插入', 'Insert'), onPressed: _accept),
    ],
  );
}
