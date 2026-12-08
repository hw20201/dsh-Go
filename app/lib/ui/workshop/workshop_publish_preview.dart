// The picture a submission shows in the workshop, on the 投稿 form.
//
// A pixel pet's is cut by the workshop from the first frame of its idle
// animation, so the form only asks whether to have one. The choice is handed to the state layer
// at once (setPreview): it drops the packed result and takes the rights tick
// back, because the picture is part of what is sent. The form's text is not
// touched by it.
//
// The state layer keeps a cover's bytes to itself, so the page holds its own
// copy just to draw the thumbnail ([WorkshopCover]); that copy is only shown
// while it is the one the state layer has.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/workshop_auth_state.dart';
import '../../state/workshop_publish_sources.dart';
import '../../state/workshop_publish_state.dart';
import '../../workshop/workshop_models.dart';
import '../../workshop/workshop_preview.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../settings/settings_widgets.dart' show SettingsSection;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'workshop_publish_text.dart';

/// A cover the person picked: what the state layer was given, and the same
/// bytes for the thumbnail.
typedef WorkshopCover = ({WorkshopPreviewInput input, Uint8List bytes});

/// Whether this workshop takes a picture with a submission of [kind].
bool workshopTakesPreview(WorkshopAccessState access, String kind) =>
    access.capabilities?.preview?.sources.contains(workshopPreviewSources[kind]) ?? false;

/// Hands [preview] (null: no picture) to the state layer. A refusal leaves
/// everything as it was and is said once, in a notice.
bool workshopPublishSetPreview(BuildContext context, WidgetRef ref, WorkshopPreviewInput? preview) {
  if (ref.read(workshopPublishProvider.notifier).setPreview(preview)) return true;
  final l10n = context.l10n;
  final refusal = ref.read(workshopPublishProvider).error;
  showBriefNotice(context, refusal == null ? l10n.workshopErrorBusy : workshopPublishErrorText(l10n, refusal));
  return false;
}

/// A cover in the item's square (the shape of `WorkshopEntryAvatar`). Without
/// [bytes] — the page was opened again and no longer has them — or when they
/// cannot be drawn, a picture glyph stands in.
class WorkshopCoverThumb extends StatelessWidget {
  const WorkshopCoverThumb({super.key, required this.bytes, this.size = 64});

  final Uint8List? bytes;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glyph = Center(
      child: Icon(AppIcons.image, size: size * 0.4, color: DshColors.of(context).textTertiary),
    );
    return Semantics(
      image: true,
      label: context.l10n.workshopPublishCoverChosen,
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: scheme.onSurface.withValues(alpha: 0.05),
            shape: Squircle.border(size * 0.25),
          ),
          child: ClipPath(
            clipper: ShapeBorderClipper(shape: Squircle.border(size * 0.25)),
            child: bytes == null
                ? glyph
                : Image.memory(
                    bytes!,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                    cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    errorBuilder: (context, error, stack) => glyph,
                  ),
          ),
        ),
      ),
    );
  }
}

/// The form's 「预览图」 group for a pet. Absent when
/// the workshop takes no picture for this kind — unless one is already set,
/// which must stay removable.
class WorkshopPublishPreviewGroup extends ConsumerStatefulWidget {
  const WorkshopPublishPreviewGroup({
    super.key,
    required this.source,
    required this.cover,
    required this.onCover,
    this.enabled = true,
  });

  /// The source as the state layer has it now, with its picture.
  final WorkshopPublishSource source;

  /// The page's copy of the cover in [source], when it has one.
  final WorkshopCover? cover;

  /// The state layer took another cover, or none.
  final ValueChanged<WorkshopCover?> onCover;
  final bool enabled;

  @override
  ConsumerState<WorkshopPublishPreviewGroup> createState() => _WorkshopPublishPreviewGroupState();
}

class _WorkshopPublishPreviewGroupState extends ConsumerState<WorkshopPublishPreviewGroup> {
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final source = widget.source;
    final preview = source.preview;
    if (preview == null && !workshopTakesPreview(ref.watch(workshopAccessProvider), source.kind)) {
      return const SizedBox.shrink();
    }
    return switch (source.kind) {
      'pet' => _pet(l10n, preview != null),
      _ => const SizedBox.shrink(),
    };
  }

  Widget _pet(L10n l10n, bool on) {
    void set(bool next) => workshopPublishSetPreview(context, ref, next ? const WorkshopPreviewInput.petIdle() : null);
    return SettingsSection(
      title: l10n.workshopPublishSectionPreview,
      children: [
        MergeSemantics(
          child: ListPageRow(
            title: l10n.workshopPublishPreviewSwitch,
            titleMaxLines: 2,
            subtitle: l10n.workshopPublishPreviewIdle,
            subtitleMaxLines: 2,
            onTap: widget.enabled ? () => set(!on) : null,
            trailing: Switch(
              key: const ValueKey('workshop-publish-preview-switch'),
              value: on,
              onChanged: feelToggle(widget.enabled ? set : null),
            ),
          ),
        ),
      ],
    );
  }

}

/// The packed result's 「预览图」 row: what picture, if any, will be public
/// with it. [source] is the prepared metadata's preview source.
class WorkshopPublishPreviewRow extends StatelessWidget {
  const WorkshopPublishPreviewRow({super.key, required this.source, this.cover});

  final String? source;

  /// The page's copy of the cover that was packed, when it has one.
  final WorkshopCover? cover;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = l10n.workshopPublishSectionPreview;
    if (source == null) return ListPageRow(title: title, value: l10n.workshopPublishReviewPreviewNone);
    if (source == workshopPreviewSources['pet']) {
      return ListPageRow(title: title, value: l10n.workshopPublishReviewPreviewIdle);
    }
    if (cover == null) return ListPageRow(title: title, value: l10n.workshopPublishCoverChosen);
    return ListPageRow(title: title, trailing: WorkshopCoverThumb(bytes: cover!.bytes, size: 40));
  }
}
