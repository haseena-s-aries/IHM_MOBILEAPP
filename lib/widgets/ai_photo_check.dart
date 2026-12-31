import 'package:Auras/service/ai_queue_service.dart';
import 'package:Auras/service/api_service.dart';
import 'package:Auras/widgets/ai_queue_ui.dart';
import 'package:flutter/material.dart';

typedef AiPhotoChecker = Future<AiPhotoCheck> Function(int checkpointId);

/// "Check photos with AI": looks for possible visible defects in the
/// checkpoint's uploaded photos. Suggestion only; the surveyor confirms and
/// edits the remark. Nothing is saved until the normal Save.
class AiPhotoCheckButton extends StatefulWidget {
  final int checkpointId;

  /// Server ids of the photos, in the order shown in the grid.
  final List<int> photoIds;

  /// Photos taken offline that are not uploaded yet.
  final int unsyncedCount;
  final TextEditingController remarks;
  final Widget Function(int photoId)? thumbnail;
  final Color accent;
  final AiPhotoChecker checker;

  /// Used when the check is queued offline (dashboard list).
  final int? surveyJobId;
  final String? checkpointLabel;

  const AiPhotoCheckButton({
    super.key,
    required this.checkpointId,
    required this.photoIds,
    required this.remarks,
    this.unsyncedCount = 0,
    this.thumbnail,
    this.accent = const Color(0xFF9B7FFF),
    this.checker = ApiService.checkPhotosWithAi,
    this.surveyJobId,
    this.checkpointLabel,
  });

  @override
  State<AiPhotoCheckButton> createState() => _AiPhotoCheckButtonState();
}

class _AiPhotoCheckButtonState extends State<AiPhotoCheckButton> {
  bool _busy = false;

  void _snack(String message) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _check() async {
    if (widget.checkpointId <= 0) {
      _snack('Photos taken offline must sync first. AI photo check needs internet.');
      return;
    }
    if (widget.photoIds.isEmpty) {
      // Only offline photos: they are uploaded by the next sync, then checked.
      await _offerQueue('Photos taken offline must sync first. AI photo check needs internet.');
      return;
    }
    setState(() => _busy = true);
    AiPhotoCheck result;
    String? offline;
    try {
      result = await widget.checker(widget.checkpointId);
    } on AiOfflineException catch (e) {
      offline = e.message;
      return;
    } on AiSuggestionException catch (e) {
      if (mounted) _snack(e.message);
      return;
    } catch (_) {
      if (mounted) _snack('AI photo check is not available right now.');
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
      if (offline != null && mounted) await _offerQueue(offline);
    }
    if (!mounted) return;
    await _present(result);
  }

  /// Offline: offer to queue the check for after the next sync.
  Future<void> _offerQueue(String message) async {
    if (!await askToQueueAi(context, what: 'photo check')) {
      if (mounted) _snack(message);
      return;
    }
    if (!mounted) return;
    try {
      await AiQueueService.enqueue(
        kind: AiQueueItem.photos,
        checkpointId: widget.checkpointId,
        surveyJobId: widget.surveyJobId,
        label: widget.checkpointLabel ?? '',
        input: {'photoCount': widget.photoIds.length + widget.unsyncedCount},
      );
      if (mounted) _snack('Queued. The photos are checked automatically after the next sync.');
    } catch (_) {
      if (mounted) _snack(message);
    }
  }

  /// Opens a result that was prepared from the offline queue.
  Future<void> _reviewQueued(AiQueueItem item) =>
      _present(AiPhotoCheck.fromJson(item.result!), queued: item);

  Future<void> _present(AiPhotoCheck result, {AiQueueItem? queued}) async {
    final add = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ResultSheet(
        result: result,
        order: widget.photoIds,
        unsynced: widget.unsyncedCount,
        thumbnail: widget.thumbnail,
        accent: widget.accent,
      ),
    );
    // A reviewed queued result is done (added or dismissed); closing the sheet keeps it.
    if (queued != null && add != null) await AiQueueService.remove(queued.id);
    if (add == true && mounted && result.suggestedRemark.isNotEmpty) {
      final before = widget.remarks.text.trimRight();
      widget.remarks.text = before.isEmpty ? result.suggestedRemark : '$before ${result.suggestedRemark}';
      _snack('Added to Remarks on the Details tab. Check and edit it there, then tap Save.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _button(),
        AiQueueStatusChip(
          checkpointId: widget.checkpointId,
          kind: AiQueueItem.photos,
          accent: widget.accent,
          onReview: _reviewQueued,
        ),
      ],
    );
  }

  Widget _button() {
    return OutlinedButton.icon(
      key: const Key('aiPhotoCheckButton'),
      onPressed: _busy ? null : _check,
      style: OutlinedButton.styleFrom(
        foregroundColor: widget.accent,
        side: BorderSide(color: widget.accent.withOpacity(0.6)),
        shape: const StadiumBorder(),
      ),
      icon: _busy
          ? SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: widget.accent),
            )
          : const Icon(Icons.auto_awesome_rounded, size: 18),
      label: Text(_busy ? 'Checking photos...' : 'Check photos with AI'),
    );
  }
}

class _ResultSheet extends StatelessWidget {
  final AiPhotoCheck result;
  final List<int> order;
  final int unsynced;
  final Widget Function(int photoId)? thumbnail;
  final Color accent;

  const _ResultSheet({
    required this.result,
    required this.order,
    required this.unsynced,
    required this.thumbnail,
    required this.accent,
  });

  Color _confColor(String c) => c == 'High'
      ? const Color(0xFFC92A2A)
      : c == 'Medium'
          ? const Color(0xFFA6750B)
          : const Color(0xFF6C757D);

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodySmall?.color?.withOpacity(0.75);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.auto_awesome_rounded, color: accent),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('AI photo check', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: accent.withOpacity(0.15), borderRadius: BorderRadius.circular(20)),
                  child: Text('AI-assisted', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: accent)),
                ),
              ]),
              const SizedBox(height: 10),
              Text(result.summary, key: const Key('aiPhotoSummary'), style: const TextStyle(fontSize: 14)),
              const SizedBox(height: 6),
              for (var i = 0; i < result.photos.length; i++) ...[
                const Divider(height: 18),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (thumbnail != null)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(width: 72, height: 56, child: thumbnail!(result.photos[i].photoId)),
                      ),
                    if (thumbnail != null) const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'PHOTO ${order.contains(result.photos[i].photoId) ? order.indexOf(result.photos[i].photoId) + 1 : i + 1}',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: muted),
                          ),
                          if (!result.photos[i].usable)
                            Text(result.photos[i].unusableReason.isEmpty
                                ? 'The photo is not clear enough to check.'
                                : result.photos[i].unusableReason,
                                style: TextStyle(fontSize: 13, color: muted))
                          else if (result.photos[i].findings.isEmpty)
                            Text('No obvious defect visible.', style: TextStyle(fontSize: 13, color: muted))
                          else
                            for (final f in result.photos[i].findings)
                              Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Text.rich(TextSpan(children: [
                                  TextSpan(text: '${f.text}  ', style: const TextStyle(fontSize: 13.5)),
                                  TextSpan(
                                    text: f.confidence,
                                    style: TextStyle(
                                        fontSize: 11, fontWeight: FontWeight.w800, color: _confColor(f.confidence)),
                                  ),
                                ])),
                              ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              if (result.skipped > 0 || unsynced > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    [
                      if (result.skipped > 0) '${result.skipped} photo(s) could not be checked (unreadable, or more than 10).',
                      if (unsynced > 0) '$unsynced photo(s) taken offline are not uploaded yet and were not checked.',
                    ].join(' '),
                    key: const Key('aiPhotoNote'),
                    style: const TextStyle(fontSize: 12, color: Color(0xFFE8590C)),
                  ),
                ),
              const SizedBox(height: 14),
              Row(children: [
                if (result.suggestedRemark.isNotEmpty)
                  FilledButton(
                    key: const Key('aiPhotoAdd'),
                    style: FilledButton.styleFrom(backgroundColor: accent),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Add to Remarks'),
                  ),
                if (result.suggestedRemark.isNotEmpty) const SizedBox(width: 10),
                OutlinedButton(
                  key: const Key('aiPhotoDismiss'),
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Dismiss'),
                ),
              ]),
              const SizedBox(height: 8),
              Text(
                'AI suggestion only: confirm each issue on the photos and edit the remark before saving. '
                'Lighting and camera angle affect accuracy.${result.model.isEmpty ? '' : '  ·  ${result.model}'}',
                style: TextStyle(fontSize: 11, color: muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
