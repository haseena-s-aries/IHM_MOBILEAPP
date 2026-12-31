import 'package:Auras/service/ai_queue_service.dart';
import 'package:Auras/service/api_service.dart';
import 'package:Auras/widgets/ai_queue_ui.dart';
import 'package:flutter/material.dart';

typedef AiSuggestionUseRecorder = Future<int?> Function({
  required int checkpointId,
  required String appliedTo,
  required String originalRemarks,
  required String originalLocationRemarks,
  required AiRemarkSuggestion suggestion,
});

typedef AiSuggestionUndoRecorder = Future<void> Function(int id);

typedef RemarkSuggestionFetcher = Future<AiRemarkSuggestion> Function({
  required String remarks,
  required String locationRemarks,
  String? equipmentName,
  String? component,
  String? location,
  String? hazardousMaterial,
});

/// "AI suggestion" button for the checkpoint Remarks / Location Remarks.
///
/// Shows the suggestion next to the original text. The text fields change
/// only when the surveyor taps "Use"; saving works exactly as before.
class AiRemarkSuggestionButton extends StatefulWidget {
  final TextEditingController remarks;
  final TextEditingController locationRemarks;
  final String? equipmentName;
  final String? component;
  final String? location;
  final String? hazardousMaterial;
  final Color accent;

  /// Server id of the checkpoint, used to save the AI-assisted history.
  final int? checkpointId;

  /// Used when the request is queued offline (dashboard list).
  final int? surveyJobId;
  final String? checkpointLabel;

  /// Replaceable for tests.
  final RemarkSuggestionFetcher fetcher;
  final AiSuggestionUseRecorder recordUse;
  final AiSuggestionUndoRecorder recordUndo;

  const AiRemarkSuggestionButton({
    super.key,
    required this.remarks,
    required this.locationRemarks,
    this.equipmentName,
    this.component,
    this.location,
    this.hazardousMaterial,
    this.accent = const Color(0xFF9B7FFF),
    this.checkpointId,
    this.surveyJobId,
    this.checkpointLabel,
    this.fetcher = ApiService.fetchRemarkSuggestion,
    this.recordUse = ApiService.recordAiSuggestionUse,
    this.recordUndo = ApiService.undoAiSuggestionUse,
  });

  @override
  State<AiRemarkSuggestionButton> createState() => _AiRemarkSuggestionButtonState();
}

class _AiRemarkSuggestionButtonState extends State<AiRemarkSuggestionButton> {
  bool _busy = false;

  void _snack(String message, {SnackBarAction? action}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(message), action: action));
  }

  Future<void> _suggest() async {
    final remarks = widget.remarks.text.trim();
    final location = widget.locationRemarks.text.trim();
    if (remarks.isEmpty && location.isEmpty) {
      _snack('Type or speak something in Remarks or Site Remarks first.');
      return;
    }

    setState(() => _busy = true);
    AiRemarkSuggestion result;
    String? offline;
    try {
      result = await widget.fetcher(
        remarks: remarks,
        locationRemarks: location,
        equipmentName: widget.equipmentName,
        component: widget.component,
        location: widget.location,
        hazardousMaterial: widget.hazardousMaterial,
      );
    } on AiOfflineException catch (e) {
      offline = e.message;
      return;
    } on AiSuggestionException catch (e) {
      if (mounted) _snack(e.message);
      return;
    } catch (_) {
      if (mounted) {
        _snack('AI suggestions are not available right now.');
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
      if (offline != null && mounted) await _offerQueue(remarks, location, offline);
    }
    if (!mounted) return;

    if (result.isEmpty) {
      _snack('No suggestion for this text. You can keep it as it is.');
      return;
    }
    await _present(result, remarks, location);
  }

  /// Offline: offer to queue the request for after the next sync.
  Future<void> _offerQueue(String remarks, String location, String message) async {
    final cpId = widget.checkpointId ?? 0;
    if (cpId <= 0) {
      _snack(message);
      return;
    }
    if (!await askToQueueAi(context, what: 'AI suggestion')) {
      if (mounted) _snack(message);
      return;
    }
    if (!mounted) return;
    try {
      await AiQueueService.enqueue(
        kind: AiQueueItem.remark,
        checkpointId: cpId,
        surveyJobId: widget.surveyJobId,
        label: widget.checkpointLabel ?? widget.equipmentName ?? '',
        input: {
          'remarks': remarks,
          'locationRemarks': location,
          'equipmentName': widget.equipmentName,
          'component': widget.component,
          'location': widget.location,
          'hazardousMaterial': widget.hazardousMaterial,
        },
      );
      if (mounted) _snack('Queued. The AI suggestion runs automatically after the next sync.');
    } catch (_) {
      if (mounted) _snack('Could not queue the request. Try again when online.');
    }
  }

  /// Opens a result that was prepared from the offline queue.
  Future<void> _reviewQueued(AiQueueItem item) async {
    final changed = widget.remarks.text.trim() != item.remarks.trim() ||
        widget.locationRemarks.text.trim() != item.locationRemarks.trim();
    if (changed) {
      final answer = await askQueuedRemarkChanged(context);
      if (!mounted || answer == null) return;
      if (answer == 'run') {
        await _suggest();
        return;
      }
    }
    final result = AiRemarkSuggestion.fromJson(item.result!);
    if (result.isEmpty) {
      await AiQueueService.remove(item.id);
      if (mounted) _snack('No suggestion for this text. You can keep it as it is.');
      return;
    }
    await _present(result, item.remarks, item.locationRemarks, queued: item);
  }

  Future<void> _present(AiRemarkSuggestion result, String remarks, String location, {AiQueueItem? queued}) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SuggestionSheet(
        result: result,
        originalRemarks: remarks,
        originalLocation: location,
        accent: widget.accent,
      ),
    );
    // A reviewed queued result is done (used or kept); closing the sheet keeps it.
    if (queued != null && choice != null) await AiQueueService.remove(queued.id);
    if (!mounted || choice == null || choice == 'keep') return;

    final before = (widget.remarks.text, widget.locationRemarks.text);
    if ((choice == 'remarks' || choice == 'both') && result.suggestedRemarks.isNotEmpty) {
      widget.remarks.text = result.suggestedRemarks;
    }
    if ((choice == 'location' || choice == 'both') && result.suggestedLocationRemarks.isNotEmpty) {
      widget.locationRemarks.text = result.suggestedLocationRemarks;
    }
    // Save the AI-assisted history in the background; never blocks editing.
    final cpId = widget.checkpointId ?? 0;
    final Future<int?> logId = cpId > 0
        ? widget.recordUse(
            checkpointId: cpId,
            appliedTo: choice,
            originalRemarks: before.$1,
            originalLocationRemarks: before.$2,
            suggestion: result,
          ).catchError((_) => null)
        : Future<int?>.value(null);
    _snack(
      'AI suggestion applied. Tap Save to keep it.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () {
          widget.remarks.text = before.$1;
          widget.locationRemarks.text = before.$2;
          logId.then((id) {
            if (id != null) widget.recordUndo(id);
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _button(),
          AiQueueStatusChip(
            checkpointId: widget.checkpointId ?? 0,
            kind: AiQueueItem.remark,
            accent: widget.accent,
            onReview: _reviewQueued,
          ),
        ],
      ),
    );
  }

  Widget _button() {
    return OutlinedButton.icon(
        key: const Key('aiSuggestButton'),
        onPressed: _busy ? null : _suggest,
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
        label: Text(_busy ? 'Thinking...' : 'AI suggestion'),
      );
  }
}

class _SuggestionSheet extends StatelessWidget {
  final AiRemarkSuggestion result;
  final String originalRemarks;
  final String originalLocation;
  final Color accent;

  const _SuggestionSheet({
    required this.result,
    required this.originalRemarks,
    required this.originalLocation,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.color?.withOpacity(0.75);
    final hasBoth = result.suggestedRemarks.isNotEmpty && result.suggestedLocationRemarks.isNotEmpty;

    Widget chips(List<(String, String)> items) {
      final shown = items.where((e) => e.$2.isNotEmpty).toList();
      if (shown.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final c in shown)
              Chip(
                label: Text('${c.$1}: ${c.$2}', style: const TextStyle(fontSize: 11)),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
          ],
        ),
      );
    }

    Widget field({
      required String keyName,
      required String title,
      required String suggested,
      required String original,
      required String moved,
      required String movedFrom,
      required Widget extra,
      List<(String, String)> lines = const [],
    }) {
      if (suggested.isEmpty) return const SizedBox.shrink();
      final same = suggested.trim() == original.trim();
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title.toUpperCase(),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1, color: muted)),
            const SizedBox(height: 4),
            if (lines.isEmpty)
              Text(suggested, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))
            else
              for (final line in lines)
                Padding(
                  key: Key('aiLine_${line.$1}'),
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(line.$1.toUpperCase(),
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: accent)),
                      Text(line.$2, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
            const SizedBox(height: 4),
            Text('Original: ${original.isEmpty ? '(empty)' : original}',
                style: TextStyle(fontSize: 12, color: muted)),
            if (moved.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Moved from $movedFrom: "$moved"',
                    style: const TextStyle(fontSize: 12, color: Color(0xFFE8590C))),
              ),
            extra,
            const SizedBox(height: 6),
            same
                ? Text('Same as the original.', style: TextStyle(fontSize: 12, color: muted))
                : FilledButton(
                    key: Key('aiUse_$keyName'),
                    style: FilledButton.styleFrom(backgroundColor: accent),
                    onPressed: () => Navigator.pop(context, keyName),
                    child: const Text('Use'),
                  ),
          ],
        ),
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome_rounded, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('AI suggestion', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      if (result.translatedFrom.isNotEmpty)
                        Padding(
                          key: const Key('aiTranslatedFrom'),
                          padding: const EdgeInsets.only(top: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.translate_rounded, size: 14, color: Color(0xFF1971C2)),
                              const SizedBox(width: 4),
                              Text('Translated from ${result.translatedFrom}',
                                  style: const TextStyle(
                                      fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF1971C2))),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: accent.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text('AI-assisted',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: accent)),
                ),
              ],
            ),
            const SizedBox(height: 14),
            field(
              keyName: 'remarks',
              title: 'Remarks',
              suggested: result.suggestedRemarks,
              original: originalRemarks,
              moved: result.movedToRemarks,
              movedFrom: 'Site Remarks',
              lines: result.remarkLines,
              extra: chips([
                ('Severity', result.severity == 'None' ? '' : result.severity),
                ('Follow-up', result.requiresFollowUp ? 'Needed' : ''),
              ]),
            ),
            field(
              keyName: 'location',
              title: 'Site Remarks',
              suggested: result.suggestedLocationRemarks,
              original: originalLocation,
              moved: result.movedToLocationRemarks,
              movedFrom: 'Remarks',
              extra: chips([
                ('Area', result.area),
                ('Side', result.side),
                ('Near', result.nearReference),
                ('Frame', result.frame),
              ]),
            ),
            Row(
              children: [
                if (hasBoth)
                  FilledButton(
                    key: const Key('aiUse_both'),
                    style: FilledButton.styleFrom(backgroundColor: accent),
                    onPressed: () => Navigator.pop(context, 'both'),
                    child: const Text('Use both'),
                  ),
                if (hasBoth) const SizedBox(width: 10),
                OutlinedButton(
                  key: const Key('aiKeep'),
                  onPressed: () => Navigator.pop(context, 'keep'),
                  child: const Text('Keep original'),
                ),
              ],
            ),
            if (result.notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(result.notice,
                    key: const Key('aiNotice'),
                    style: const TextStyle(fontSize: 12, color: Color(0xFFE8590C))),
              ),
            const SizedBox(height: 8),
            Text(
              'Check the suggestion${result.translatedFrom.isEmpty ? '' : ' (and the translation)'} before saving. It only changes the text; tap Save to keep it.'
              '${result.model.isEmpty ? '' : '  ·  ${result.model}'}',
              style: TextStyle(fontSize: 11, color: muted),
            ),
          ],
        ),
      ),
    );
  }
}
