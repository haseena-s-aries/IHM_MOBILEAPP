import 'package:Auras/service/api_service.dart';
import 'package:flutter/material.dart';

typedef AiSuggestionUseRecorder = Future<int?> Function({
  required int checkpointId,
  required String appliedTo,
  required String originalRemarks,
  required String originalLocationRemarks,
  required AiRemarkSuggestion suggestion,
});

typedef AiSuggestionUndoRecorder = Future<void> Function(int id);

typedef RemarkTranslator = Future<RemarkTranslation> Function({
  required String remarks,
  required String locationRemarks,
});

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

  /// Replaceable for tests.
  final RemarkSuggestionFetcher fetcher;
  final AiSuggestionUseRecorder recordUse;
  final AiSuggestionUndoRecorder recordUndo;

  /// "Translate to English" instead of "AI suggestion".
  final bool translate;
  final RemarkTranslator translator;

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
    this.fetcher = ApiService.fetchRemarkSuggestion,
    this.recordUse = ApiService.recordAiSuggestionUse,
    this.recordUndo = ApiService.undoAiSuggestionUse,
    this.translate = false,
    this.translator = ApiService.translateRemarks,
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
    try {
      if (widget.translate) {
        final t = await widget.translator(remarks: remarks, locationRemarks: location);
        if (!mounted) return;
        if (t.isEnglish && t.message.isEmpty) {
          _snack('This text is already in English. Use AI suggestion to tidy it up.');
          return;
        }
        if (t.remarks.isEmpty && t.locationRemarks.isEmpty) {
          _snack(t.message.isNotEmpty ? t.message : 'No translation for this text.');
          return;
        }
        result = AiRemarkSuggestion(
          suggestedRemarks: t.remarks,
          suggestedLocationRemarks: t.locationRemarks,
          translatedFrom: t.language.isEmpty ? 'another language' : t.language,
          notice: t.message,
          model: t.model.isEmpty ? 'translation' : '${t.model} (translation)',
        );
      } else {
      result = await widget.fetcher(
        remarks: remarks,
        locationRemarks: location,
        equipmentName: widget.equipmentName,
        component: widget.component,
        location: widget.location,
        hazardousMaterial: widget.hazardousMaterial,
      );
      }
    } on AiSuggestionException catch (e) {
      if (mounted) _snack(e.message);
      return;
    } catch (_) {
      if (mounted) {
        _snack(widget.translate
            ? 'Translation is not available right now.'
            : 'AI suggestions are not available right now.');
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;

    if (result.isEmpty) {
      _snack('No suggestion for this text. You can keep it as it is.');
      return;
    }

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
      widget.translate
          ? 'English translation applied. Tap Save to keep it.'
          : 'AI suggestion applied. Tap Save to keep it.',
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
      child: OutlinedButton.icon(
        key: Key(widget.translate ? 'aiTranslateButton' : 'aiSuggestButton'),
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
            : Icon(widget.translate ? Icons.translate_rounded : Icons.auto_awesome_rounded, size: 18),
        label: Text(widget.translate
            ? (_busy ? 'Translating...' : 'Translate to English')
            : (_busy ? 'Thinking...' : 'AI suggestion')),
      ),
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
                Icon(result.translatedFrom.isEmpty ? Icons.auto_awesome_rounded : Icons.translate_rounded,
                    color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    result.translatedFrom.isEmpty
                        ? 'AI suggestion'
                        : 'English translation (from ${result.translatedFrom})',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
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
              'Check the ${result.translatedFrom.isEmpty ? 'suggestion' : 'translation'} before saving. It only changes the text; tap Save to keep it.'
              '${result.model.isEmpty ? '' : '  ·  ${result.model}'}',
              style: TextStyle(fontSize: 11, color: muted),
            ),
          ],
        ),
      ),
    );
  }
}
