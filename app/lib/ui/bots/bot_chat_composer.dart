// Shared Bot/group composer: use the app's pickers and tray, but DS Bot owns
// attachment receipts and the receiving Session. Drafts never cross hosts/parts.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/attachments.dart';
import '../../state/bot_draft_quote.dart';
import '../../state/bots_state.dart';
import '../../state/settings_state.dart';
import '../chat/composer.dart';
import '../chat/widgets/attachments.dart';
import '../chat/widgets/quote_chip.dart';
import '../chat/widgets/plus_panel.dart' show PlusTile;
import '../common/app_sheet.dart';
import '../theme/app_icons.dart';
import 'bot_action_scope.dart';
import 'bot_draft_send.dart';
import 'bot_permission_sheet.dart';

class BotChatComposer extends ConsumerStatefulWidget {
  const BotChatComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.running,
    required this.onStop,
    required this.placeholder,
    this.botId,
    this.roomId,
    this.leading,
    this.onKeyEvent,
  }) : assert((botId == null) != (roomId == null));
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool running;
  final VoidCallback onStop;
  final String placeholder;
  final String? botId;
  final String? roomId;
  final Widget? leading;
  final FocusOnKeyEventCallback? onKeyEvent;

  @override
  ConsumerState<BotChatComposer> createState() => _BotChatComposerState();
}

class _BotChatComposerState extends ConsumerState<BotChatComposer> {
  final _attachments = <DraftAttachment>[];
  Object? _identity;
  int _epoch = 0;
  bool _busy = false;
  bool _picking = false;

  Object _target() {
    final status = ref.read(dsBotProvider);
    return (
      status.host,
      status.hello?.boot,
      ref.read(dsBotProvider.notifier).api,
      widget.botId,
      widget.roomId,
      status.team?.bot(widget.botId)?.sessionId,
      widget.roomId == null || status.team?.room(widget.roomId) != null,
    );
  }

  void _syncTarget() {
    final target = _target();
    if (_identity == target) return;
    _identity = target;
    _epoch++;
    _attachments.clear();
    _busy = false;
    _picking = false;
  }

  Future<void> _pick(BotActionScope scope, int renderedEpoch) async {
    if (renderedEpoch != _epoch || _picking || _busy || !scope.current(context, ref)) return;
    if (_attachments.length >= maxAttachments) {
      _toast(context.l10n.chatAttachmentLimit(maxAttachments));
      return;
    }
    final epoch = _epoch;
    bool current() => mounted && _epoch == epoch && scope.current(context, ref);
    setState(() => _picking = true);
    try {
      final source = await showBotAttachMenu(context);
      if (!mounted || source == null || !current()) return;
      final picker = ref.read(attachmentPickerProvider);
      final left = maxAttachments - _attachments.length;
      final picked = switch (source) {
        AttachSource.gallery => PickedAttachments(await picker.pickImages(limit: left)),
        AttachSource.camera => PickedAttachments([?await picker.takePhoto()]),
        AttachSource.files => await picker.pickFiles(limit: left, heldBytes: totalAttachmentBytes(_attachments)),
      };
      if (!mounted || !current()) return;
      String? problem = picked.problem;
      for (final attachment in picked.attachments) {
        if (_attachments.length >= maxAttachments) {
          problem ??= context.l10n.chatAttachmentLimit(maxAttachments);
          break;
        }
        final issue = botAttachmentProblem(attachment, totalAttachmentBytes(_attachments));
        if (issue != null) {
          problem ??= issue;
        } else {
          _attachments.add(attachment);
        }
      }
      if (problem != null) _toast(problem);
    } catch (_) {
      if (mounted && current()) _toast(context.l10n.chatOpenAttachmentFailed);
    } finally {
      if (mounted && _epoch == epoch) setState(() => _picking = false);
    }
  }

  void _toast(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _send(BotActionScope scope, int renderedEpoch) async {
    if (renderedEpoch != _epoch || _busy || !scope.current(context, ref) || !ref.read(dsBotProvider).ready) return;
    final epoch = _epoch;
    final attachments = List<DraftAttachment>.of(_attachments);
    if (attachments.isNotEmpty) setState(() => _busy = true);
    try {
      await sendBotDraft(
        context,
        ref,
        widget.controller,
        botId: widget.botId,
        roomId: widget.roomId,
        hasAttachments: attachments.isNotEmpty,
        send: (text) async {
          if (!mounted || epoch != _epoch || !scope.current(context, ref)) return false;
          final ok = widget.botId != null
              ? await ref.read(botChatProvider(widget.botId!).notifier).send(text, attachments: attachments)
              : await ref.read(roomChatProvider(widget.roomId!).notifier).send(text, attachments: attachments);
          if (ok && mounted && epoch == _epoch) {
            setState(() => _attachments.removeWhere(attachments.contains));
          }
          return ok;
        },
      );
    } finally {
      if (attachments.isNotEmpty && mounted && epoch == _epoch) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(dsBotProvider);
    // Watch even changes away and back between rendered frames: a completed
    // picker/upload must never attach itself to a newly selected host/part.
    ref.listen(dsBotProvider, (_, _) => _syncTarget());
    _syncTarget();
    final scope = BotActionScope(ref, botId: widget.botId, roomId: widget.roomId);
    final renderedEpoch = _epoch;
    final enabled = status.ready && scope.current(context, ref);
    final canAttach = enabled && status.supports('send-images');
    final quoteProvider = botDraftQuoteProvider((host: status.host, botId: widget.botId, roomId: widget.roomId));
    final quote = ref.watch(quoteProvider);
    final tray = enabled
        ? ComposerTrayStack.maybe(
            quote: quote == null ? null : QuoteChip(quote: quote, onRemove: ref.read(quoteProvider.notifier).clear),
            attachments: _attachments.isEmpty
                ? null
                : ComposerTray(
                    items: _attachments,
                    onRemove: (item) {
                      if (!_busy) setState(() => _attachments.remove(item));
                    },
                  ),
          )
        : null;
    return Composer(
      hardwareEnterSends: ref.watch(settingsProvider.select((s) => s.hardwareEnterSends)),
      controller: widget.controller,
      focusNode: widget.focusNode,
      connected: enabled,
      running: widget.running,
      busy: _busy,
      onSend: () => unawaited(_send(scope, renderedEpoch)),
      onStop: widget.onStop,
      placeholder: widget.placeholder,
      onKeyEvent: widget.onKeyEvent,
      tray: tray,
      hasAttachments: _attachments.isNotEmpty,
      leading: widget.leading == null
          ? (canAttach ? AttachButton(onPressed: _picking || _busy ? null : () => _pick(scope, renderedEpoch)) : null)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canAttach) AttachButton(onPressed: _picking || _busy ? null : () => _pick(scope, renderedEpoch)),
                widget.leading!,
              ],
            ),
      accessory: status.team?.permissions == null
          ? null
          : IconButton(
              key: const ValueKey('bot-chat-permissions'),
              tooltip: context.l10n.featuresPermissions,
              icon: const Icon(AppIcons.approval, size: 20),
              onPressed: enabled && !_busy
                  ? () => showBotPermissionSheet(context, ref, botId: widget.botId, roomId: widget.roomId)
                  : null,
            ),
    );
  }
}

String? botAttachmentProblem(DraftAttachment attachment, int heldBytes) {
  if (attachment.size > 16 * 1024 * 1024) return appL10n.botsAttachmentTooLarge(attachment.name);
  if (heldBytes + attachment.size > maxDsBotMessageBytes) return appL10n.botsAttachmentBatchLimit;
  return attachmentProblem(attachment);
}

// Only attachment actions belong to this menu. The generic DSH plus panel also
// exposes ordinary Session commands and plugin actions with another target.
Future<AttachSource?> showBotAttachMenu(BuildContext context) => showAppSheet<AttachSource>(
  context,
  builder: (sheet) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      child: Row(
        spacing: 8,
        children: [
          for (final (source, icon, label, tint) in [
            (AttachSource.gallery, AppIcons.gallery, context.l10n.chatGallery, 0),
            (AttachSource.camera, AppIcons.camera, context.l10n.chatTakePhoto, 2),
            (AttachSource.files, AppIcons.files, context.l10n.chatFile, 4),
          ])
            Expanded(
              child: PlusTile(icon: icon, label: label, tint: tint, onTap: () => Navigator.pop(sheet, source)),
            ),
        ],
      ),
    ),
  ),
);
