// Attachment refs are served by DS Bot, which checks Bot/group ownership and
// searches retained parts. Do not turn a Host path into a device path.
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/l10n.dart';
import '../../state/bots_state.dart';
import '../chat/widgets/attachments.dart';
import '../chat/widgets/image_actions.dart';
import '../chat/widgets/image_gallery.dart';
import '../theme/app_icons.dart';
import 'bot_action_scope.dart';

class BotMessageAttachments extends ConsumerWidget {
  const BotMessageAttachments({super.key, required this.item, this.sessionId = ''});
  final DsBotItem item;
  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dsBotProvider.select((s) => (s.host, s.hello?.boot)));
    final api = ref.read(dsBotProvider.notifier).api;
    if (api == null) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final image in item.imageRefs)
          _BotImage(key: ValueKey((api, sessionId, image.attachmentId)), api: api, sessionId: sessionId, image: image),
        for (final file in item.fileRefs)
          _BotFile(key: ValueKey((api, sessionId, file.attachmentId)), api: api, sessionId: sessionId, file: file),
        for (final file in item.files)
          _BotFile(
            key: ValueKey((api, file.sessionId ?? sessionId, file.seq, file.index)),
            api: api,
            sessionId: file.sessionId ?? sessionId,
            presented: file,
          ),
      ],
    );
  }
}

class _BotImage extends ConsumerStatefulWidget {
  const _BotImage({super.key, required this.api, required this.sessionId, required this.image});
  final DsBotApi api;
  final String sessionId;
  final ImageAttachment image;
  @override
  ConsumerState<_BotImage> createState() => _BotImageState();
}

class _BotImageState extends ConsumerState<_BotImage> {
  late Future<Uint8List> _preview;
  @override
  void initState() {
    super.initState();
    _preview = _load(preview: true);
  }

  Future<Uint8List> _load({bool preview = false}) =>
      widget.api.image(widget.sessionId, widget.image.attachmentId, preview: preview);

  void _open() {
    final scope = BotActionScope(ref);
    final api = widget.api;
    final sessionId = widget.sessionId;
    final image = widget.image;
    if (!scope.connected(context, ref) || scope.api != api) return;
    openAttachmentGallery(context, [
      ViewerImage.lazy(
        name: image.name ?? '',
        load: () async => MemoryImage(await api.image(sessionId, image.attachmentId)),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _preview,
    builder: (context, value) => Semantics(
      image: true,
      button: true,
      label: context.l10n.chatImage,
      child: GestureDetector(
        onTap: value.hasError
            ? () {
                setState(() {
                  _preview = _load(preview: true);
                });
              }
            : _open,
        onLongPress: value.data == null
            ? null
            : () => showImageActions(context, image: MemoryImage(value.data!), load: _load, name: widget.image.name),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 128,
            height: 128,
            child: value.data != null
                ? Image.memory(value.data!, fit: BoxFit.cover, cacheWidth: 384)
                : ColoredBox(
                    color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.06),
                    child: Center(
                      child: value.hasError
                          ? const Icon(AppIcons.imageBroken)
                          : const CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
          ),
        ),
      ),
    ),
  );
}

class _BotFile extends ConsumerStatefulWidget {
  const _BotFile({super.key, required this.api, required this.sessionId, this.file, this.presented});
  final DsBotApi api;
  final String sessionId;
  final FileAttachment? file;
  final DsBotPresentedFile? presented;
  @override
  ConsumerState<_BotFile> createState() => _BotFileState();
}

class _BotFileState extends ConsumerState<_BotFile> {
  bool _busy = false;
  Future<void> _share() async {
    final id = widget.file?.attachmentId;
    final presented = widget.presented;
    final scope = BotActionScope(ref);
    if (_busy ||
        (id == null && presented?.seq == null) ||
        widget.sessionId.isEmpty ||
        !scope.connected(context, ref) ||
        scope.api != widget.api) {
      return;
    }
    setState(() => _busy = true);
    try {
      final file = presented == null
          ? await widget.api.downloadFile(widget.sessionId, id!)
          : await widget.api.downloadPresentedFile(widget.sessionId, presented.seq!, presented.index);
      if (!mounted || !scope.connected(context, ref)) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(file.bytes, mimeType: file.mime, name: file.name)],
          fileNameOverrides: [file.name],
        ),
      );
    } catch (error) {
      if (mounted && scope.connected(context, ref)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(describeDsBotError(error))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '${context.l10n.commonShare} ${widget.presented?.name ?? widget.file?.name ?? context.l10n.chatFile}',
    child: InkWell(
      onTap: _busy ? null : _share,
      child: Stack(
        children: [
          FileCard(
            name: widget.presented?.name ?? widget.file?.name ?? context.l10n.chatFile,
            bytes: widget.file?.bytes,
          ),
          if (_busy) const Positioned.fill(child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
        ],
      ),
    ),
  );
}
