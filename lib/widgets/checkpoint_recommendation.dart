import 'package:Auras/model/checkpoint_recommendation.dart';
import 'package:Auras/service/IhmOfflineService.dart';
import 'package:Auras/service/ai_queue_service.dart';
import 'package:Auras/service/api_service.dart';
import 'package:Auras/widgets/ai_queue_ui.dart';
import 'package:flutter/material.dart';

typedef RecommendationLoader = Future<CheckpointRecommendation?> Function(int checkpointId);
typedef RecommendationSuggester = Future<RecommendationSuggestion> Function({
  required int checkpointId,
  required String remarks,
  required String locationRemarks,
});
typedef RecommendationSaver = Future<CheckpointRecommendation> Function(
  CheckpointRecommendation rec, {
  int? surveyJobId,
});
typedef RecommendationDeleter = Future<void> Function(int checkpointId, {int? surveyJobId});

/// Checkpoint "Recommendation" section: AI draft (needs internet) or written
/// by hand, then reviewed and approved by the surveyor. Approving works
/// offline and is sent on the next sync.
class CheckpointRecommendationCard extends StatefulWidget {
  final int checkpointId;
  final int? surveyJobId;
  final TextEditingController remarks;
  final TextEditingController locationRemarks;
  final Color accent;
  final Color? textColor;
  final Color? mutedColor;
  final Color? cardColor;
  final Color? borderColor;

  /// Shown on the dashboard list when a request is queued offline.
  final String? checkpointLabel;

  /// Replaceable for tests.
  final RecommendationLoader load;
  final RecommendationSuggester suggest;
  final RecommendationSaver save;
  final RecommendationDeleter delete;

  const CheckpointRecommendationCard({
    super.key,
    required this.checkpointId,
    this.surveyJobId,
    required this.remarks,
    required this.locationRemarks,
    this.accent = const Color(0xFF9B7FFF),
    this.textColor,
    this.mutedColor,
    this.cardColor,
    this.borderColor,
    this.checkpointLabel,
    this.load = IhmOfflineService.getRecommendation,
    this.suggest = ApiService.suggestRecommendation,
    this.save = IhmOfflineService.saveRecommendation,
    this.delete = IhmOfflineService.deleteRecommendation,
  });

  @override
  State<CheckpointRecommendationCard> createState() => _CheckpointRecommendationCardState();
}

class _CheckpointRecommendationCardState extends State<CheckpointRecommendationCard> {
  CheckpointRecommendation? _saved;
  bool _loading = true;
  bool _editing = false;
  bool _busy = false;
  bool _saving = false;
  String? _message;
  bool _messageIsError = false;

  // Form
  final _action = TextEditingController();
  final List<TextEditingController> _steps = [];
  String _priority = 'Medium';
  bool _followUp = false;
  Map<String, dynamic>? _aiDraft; // set while reviewing an AI draft
  String? _aiModel;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _action.dispose();
    for (final c in _steps) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rec = await widget.load(widget.checkpointId);
      if (mounted) setState(() => _saved = rec);
    } catch (_) {
      // The card still works for a new recommendation.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setMessage(String? text, {bool error = false}) {
    setState(() {
      _message = text;
      _messageIsError = error;
    });
  }

  void _openForm(CheckpointRecommendation? values, {Map<String, dynamic>? aiDraft, String? model}) {
    _action.text = values?.action ?? '';
    for (final c in _steps) {
      c.dispose();
    }
    _steps
      ..clear()
      ..addAll(((values?.steps.isNotEmpty ?? false) ? values!.steps : const ['']).map((s) => TextEditingController(text: s)));
    setState(() {
      _priority = values?.priority ?? 'Medium';
      _followUp = values?.requiresFollowUp ?? false;
      _aiDraft = aiDraft;
      _aiModel = model;
      _editing = true;
    });
  }

  Future<void> _suggest() async {
    final remarks = widget.remarks.text.trim();
    final location = widget.locationRemarks.text.trim();
    if (remarks.isEmpty && location.isEmpty) {
      _setMessage('Write the remarks first, then ask for a recommendation.');
      return;
    }
    if (_editing && _action.text.trim().isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: const Text('Replace what you are writing with a new AI draft?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Replace')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    String? offline;
    try {
      final result = await widget.suggest(
        checkpointId: widget.checkpointId,
        remarks: remarks,
        locationRemarks: location,
      );
      if (!mounted) return;
      _applySuggestion(result);
    } on AiOfflineException catch (e) {
      offline = e.message;
    } on AiSuggestionException catch (e) {
      if (mounted) _setMessage(e.message, error: true);
    } catch (_) {
      if (mounted) {
        _setMessage('AI suggestions are not available right now. You can still write the recommendation yourself.',
            error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (offline != null && mounted) await _offerQueue(remarks, location, offline);
  }

  /// Offline: offer to queue the request for after the next sync.
  Future<void> _offerQueue(String remarks, String location, String message) async {
    if (widget.checkpointId <= 0 || !await askToQueueAi(context, what: 'recommendation request')) {
      if (mounted) _setMessage(message, error: true);
      return;
    }
    try {
      await AiQueueService.enqueue(
        kind: AiQueueItem.recommendation,
        checkpointId: widget.checkpointId,
        surveyJobId: widget.surveyJobId,
        label: widget.checkpointLabel ?? '',
        input: {'remarks': remarks, 'locationRemarks': location},
      );
      if (mounted) {
        _setMessage('Queued. The AI draft runs automatically after the next sync. You can still write the recommendation yourself.');
      }
    } catch (_) {
      if (mounted) _setMessage(message, error: true);
    }
  }

  /// Opens a draft that was prepared from the offline queue.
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
    if (_editing && _action.text.trim().isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: const Text('Replace what you are writing with the queued AI draft?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Replace')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    _applySuggestion(RecommendationSuggestion.fromJson(item.result!, widget.checkpointId));
    await AiQueueService.remove(item.id);
  }

  void _applySuggestion(RecommendationSuggestion result) {
    {
      if (!result.needed) {
        _setMessage(result.message.isNotEmpty ? result.message : 'No recommendation is needed.');
        return;
      }
      final draft = result.draft;
      if (draft == null) {
        _setMessage(
          result.message.isNotEmpty
              ? result.message
              : 'A safe suggestion could not be prepared. Please write the recommendation yourself.',
          error: true,
        );
        _openForm(_saved);
        return;
      }
      _openForm(draft, aiDraft: {
        'action': draft.action,
        'steps': draft.steps,
        'priority': draft.priority,
        'requiresFollowUp': draft.requiresFollowUp,
      }, model: result.model);
      _setMessage('Check the AI draft, change anything that is not right, then tap Approve. Nothing is saved yet.');
    }
  }

  Future<void> _approve() async {
    final action = _action.text.trim();
    if (action.isEmpty) {
      _setMessage('Write the required action first.', error: true);
      return;
    }
    final rec = CheckpointRecommendation(
      checkpointId: widget.checkpointId,
      action: action,
      steps: CheckpointRecommendation.cleanSteps(_steps.map((c) => c.text)),
      priority: _priority,
      requiresFollowUp: _followUp,
      // A new AI draft is AI-assisted; editing a saved one keeps its label.
      isAiAssisted: _aiDraft != null || (_saved?.isAiAssisted ?? false),
      model: _aiDraft != null ? _aiModel : null,
      aiDraft: _aiDraft,
      remarksAtApproval: widget.remarks.text,
      approvedAt: DateTime.now(),
    );
    setState(() => _saving = true);
    try {
      final saved = await widget.save(rec, surveyJobId: widget.surveyJobId);
      if (!mounted) return;
      setState(() {
        _saved = saved;
        _editing = false;
        _aiDraft = null;
      });
      _setMessage(saved.pendingSync
          ? 'Recommendation approved. It is saved on this phone and will be sent on the next sync.'
          : 'Recommendation approved and saved.');
    } catch (e) {
      if (mounted) _setMessage('The recommendation could not be saved: $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: const Text('Remove the approved recommendation for this checkpoint?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.delete(widget.checkpointId, surveyJobId: widget.surveyJobId);
      if (!mounted) return;
      setState(() {
        _saved = null;
        _editing = false;
      });
      _setMessage('Recommendation removed.');
    } catch (e) {
      if (mounted) _setMessage('The recommendation could not be removed: $e', error: true);
    }
  }

  Color _priorityColor(String p) => switch (p) {
        'High' => const Color(0xFFD64545),
        'Low' => const Color(0xFF2E9E5B),
        _ => const Color(0xFFD9822B),
      };

  Widget _chip(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(999)),
        child: Text(text, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = widget.textColor ?? theme.textTheme.bodyMedium?.color ?? Colors.black87;
    final muted = widget.mutedColor ?? text.withOpacity(0.65);
    final saved = _saved;

    return Container(
      key: const Key('recommendationCard'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: widget.cardColor ?? theme.cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: widget.borderColor ?? muted.withOpacity(0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.fact_check_outlined, size: 18, color: muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Recommendation',
                    style: TextStyle(color: text, fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const Key('recSuggestButton'),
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
                label: Text(_busy ? 'Preparing...' : 'Suggest recommendation'),
              ),
              AiQueueStatusChip(
                checkpointId: widget.checkpointId,
                kind: AiQueueItem.recommendation,
                accent: widget.accent,
                onReview: _reviewQueued,
              ),
              if (saved == null && !_editing)
                TextButton(
                  key: const Key('recWriteButton'),
                  onPressed: () => _openForm(null),
                  child: const Text('Write manually'),
                ),
            ],
          ),
          if (_message != null) ...[
            const SizedBox(height: 10),
            Container(
              key: const Key('recMessage'),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (_messageIsError ? const Color(0xFFD9822B) : widget.accent).withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(_message!, style: TextStyle(color: text, fontSize: 12.5)),
            ),
          ],
          if (_loading)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(minHeight: 2),
            )
          else if (_editing)
            _buildForm(text, muted)
          else if (saved != null)
            _buildView(saved, text, muted),
        ],
      ),
    );
  }

  Widget _buildView(CheckpointRecommendation saved, Color text, Color muted) {
    final when = saved.approvedAt?.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    final whenText = when == null ? '' : ', ${two(when.day)}/${two(when.month)}/${when.year} ${two(when.hour)}:${two(when.minute)}';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        key: const Key('recView'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (saved.remarksChanged)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('The remarks changed after this recommendation was approved. Please review it again.',
                  style: TextStyle(color: const Color(0xFFD9822B), fontSize: 12.5, fontWeight: FontWeight.w600)),
            ),
          Text(saved.action, style: TextStyle(color: text, fontSize: 14, fontWeight: FontWeight.w700)),
          for (var i = 0; i < saved.steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4),
              child: Text('${i + 1}. ${saved.steps[i]}', style: TextStyle(color: text, fontSize: 13)),
            ),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            _chip('${saved.priority} priority', _priorityColor(saved.priority)),
            _chip(saved.requiresFollowUp ? 'Follow-up needed' : 'No follow-up',
                saved.requiresFollowUp ? const Color(0xFF3B6FD8) : muted),
            if (saved.isAiAssisted) _chip('AI-assisted', widget.accent),
            if (saved.pendingSync) _chip('Waiting to sync', const Color(0xFFD9822B)),
          ]),
          const SizedBox(height: 8),
          Text(
            saved.pendingSync
                ? 'Approved on this phone$whenText.'
                : 'Approved${saved.approvedBy != null ? ' by ${saved.approvedBy}' : ''}$whenText.',
            style: TextStyle(color: muted, fontSize: 11.5),
          ),
          Row(children: [
            TextButton(key: const Key('recEditButton'), onPressed: () => _openForm(saved), child: const Text('Edit')),
            TextButton(
              key: const Key('recRemoveButton'),
              onPressed: _remove,
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFD64545)),
              child: const Text('Remove'),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _buildForm(Color text, Color muted) {
    InputDecoration deco(String hint) => InputDecoration(
          hintText: hint,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        );
    TextStyle label() => TextStyle(color: muted, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .4);

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        key: const Key('recForm'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_aiDraft != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                Icon(Icons.auto_awesome_rounded, size: 14, color: widget.accent),
                const SizedBox(width: 6),
                Text('AI draft - please review before approving',
                    style: TextStyle(color: widget.accent, fontSize: 12, fontWeight: FontWeight.w700)),
              ]),
            ),
          Text('REQUIRED ACTION', style: label()),
          const SizedBox(height: 6),
          TextField(
            key: const Key('recActionField'),
            controller: _action,
            minLines: 1,
            maxLines: 3,
            style: TextStyle(color: text, fontSize: 13),
            decoration: deco('e.g. Remove the corrosion and repair the affected area.'),
          ),
          const SizedBox(height: 12),
          Text('INSPECTION / REPAIR STEPS', style: label()),
          const SizedBox(height: 6),
          for (var i = 0; i < _steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                SizedBox(width: 22, child: Text('${i + 1}.', style: TextStyle(color: text, fontSize: 13))),
                Expanded(
                  child: TextField(
                    key: Key('recStep$i'),
                    controller: _steps[i],
                    style: TextStyle(color: text, fontSize: 13),
                    decoration: deco('Step'),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove step',
                  icon: Icon(Icons.close_rounded, size: 18, color: muted),
                  onPressed: () => setState(() => _steps.removeAt(i).dispose()),
                ),
              ]),
            ),
          TextButton.icon(
            key: const Key('recAddStep'),
            onPressed: () => setState(() => _steps.add(TextEditingController())),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add step'),
          ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                key: const Key('recPriority'),
                value: _priority,
                decoration: deco('').copyWith(labelText: 'Priority'),
                items: CheckpointRecommendation.priorities
                    .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                    .toList(),
                onChanged: (v) => setState(() => _priority = v ?? 'Medium'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<bool>(
                key: const Key('recFollowUp'),
                value: _followUp,
                decoration: deco('').copyWith(labelText: 'Follow-up'),
                items: const [
                  DropdownMenuItem(value: true, child: Text('Needed')),
                  DropdownMenuItem(value: false, child: Text('Not needed')),
                ],
                onChanged: (v) => setState(() => _followUp = v ?? false),
              ),
            ),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            FilledButton.icon(
              key: const Key('recApproveButton'),
              onPressed: _saving ? null : _approve,
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2E9E5B), shape: const StadiumBorder()),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(_saving ? 'Saving...' : 'Approve'),
            ),
            const SizedBox(width: 10),
            OutlinedButton(
              key: const Key('recDiscardButton'),
              onPressed: () => setState(() {
                _editing = false;
                _aiDraft = null;
                _message = null;
              }),
              style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
              child: const Text('Discard'),
            ),
          ]),
        ],
      ),
    );
  }
}
