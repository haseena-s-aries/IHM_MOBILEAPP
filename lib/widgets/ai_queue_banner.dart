import 'package:Auras/ihm_checkpoint_detail_screen.dart';
import 'package:Auras/service/IhmOfflineService.dart';
import 'package:Auras/service/ai_queue_service.dart';
import 'package:flutter/material.dart';

/// Dashboard banner for the offline AI queue: "3 AI suggestions are ready to
/// review". Hidden when the queue is empty.
class AiQueueBanner extends StatelessWidget {
  const AiQueueBanner({super.key});

  static const _accent = Color(0xFF7B61FF);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<AiQueueItem>>(
      valueListenable: AiQueueService.items,
      builder: (context, items, _) {
        if (items.isEmpty) return const SizedBox.shrink();
        final ready = items.where((i) => i.isReady).length;
        final pending = items.where((i) => i.isPending).length;
        final failed = items.where((i) => i.isFailed).length;
        final title = ready > 0
            ? '$ready AI suggestion${ready == 1 ? ' is' : 's are'} ready to review'
            : failed > 0
                ? '$failed AI request${failed == 1 ? '' : 's'} failed'
                : '$pending AI request${pending == 1 ? '' : 's'} waiting for internet';
        final sub = [
          if (ready > 0 && pending > 0) '$pending waiting',
          if (ready > 0 && failed > 0) '$failed failed',
          if (ready == 0 && failed > 0 && pending > 0) '$pending waiting',
          if (ready == 0 && failed == 0) 'They run automatically after the next sync',
        ].join(' · ');
        return Material(
          color: _accent.withOpacity(0.10),
          child: InkWell(
            key: const Key('aiQueueBanner'),
            onTap: () => _showList(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Icon(ready > 0 ? Icons.auto_awesome_rounded : Icons.hourglass_top_rounded, color: _accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                        if (sub.isNotEmpty)
                          Text(sub, style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static Future<void> _showList(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => ValueListenableBuilder<List<AiQueueItem>>(
        valueListenable: AiQueueService.items,
        builder: (sheet, items, _) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(sheet).size.height * 0.7),
            child: items.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Nothing in the AI queue.'),
                  )
                : ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 12),
                    children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                        child: Text('AI queue', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      ),
                      for (final i in items)
                        ListTile(
                          key: Key('aiQueueItem_${i.id}'),
                          leading: Icon(
                            i.kind == AiQueueItem.photos
                                ? Icons.photo_library_outlined
                                : i.kind == AiQueueItem.recommendation
                                    ? Icons.fact_check_outlined
                                    : Icons.notes_rounded,
                            color: _accent,
                          ),
                          title: Text(i.label.isEmpty ? 'Checkpoint ${i.checkpointId}' : i.label),
                          subtitle: Text('${i.kindName} · ${i.isReady ? 'Ready to review' : i.isFailed ? 'Failed: ${i.error ?? ''}' : 'Waiting for internet'}'),
                          trailing: i.isReady
                              ? const Icon(Icons.chevron_right_rounded)
                              : IconButton(
                                  tooltip: 'Remove',
                                  icon: const Icon(Icons.close_rounded),
                                  onPressed: () => AiQueueService.remove(i.id),
                                ),
                          onTap: () => _open(sheet, i),
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  /// Opens the checkpoint where the result can be reviewed.
  static Future<void> _open(BuildContext context, AiQueueItem item) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final checkpoint = await IhmOfflineService.getLocalCheckpoint(item.checkpointId);
    if (checkpoint == null) {
      messenger?.showSnackBar(const SnackBar(content: Text('This checkpoint is not on the phone. Sync first.')));
      return;
    }
    navigator.pop();
    await navigator.push(MaterialPageRoute(
      builder: (_) => IhmCheckpointDetailScreen(
        checkpoint: checkpoint,
        displayLabel: checkpoint.sampleNo,
        initialTabIndex: item.kind == AiQueueItem.photos ? 2 : 0,
      ),
    ));
  }
}
