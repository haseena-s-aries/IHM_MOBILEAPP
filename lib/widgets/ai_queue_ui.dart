import 'package:Auras/service/ai_queue_service.dart';
import 'package:flutter/material.dart';

/// Asks whether to queue an AI request made without internet.
Future<bool> askToQueueAi(BuildContext context, {required String what}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('aiQueueDialog'),
      title: const Text('No internet'),
      content: Text(
        'Queue the $what for AI? It runs automatically after the next sync when you are back online. '
        'You will see "AI ready" here and on the dashboard. Nothing changes until you review it.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          key: const Key('aiQueueConfirm'),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Queue'),
        ),
      ],
    ),
  );
  return ok == true;
}

/// When the remarks changed after a request was queued: 'run' (ask again),
/// 'show' (show the queued result anyway) or null (cancel).
Future<String?> askQueuedRemarkChanged(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('aiQueueChangedDialog'),
      title: const Text('The remarks changed'),
      content: const Text(
          'The remarks changed since this AI request was queued. Run it again with the current remarks, '
          'or show the queued result anyway?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        TextButton(
          key: const Key('aiQueueShowAnyway'),
          onPressed: () => Navigator.pop(ctx, 'show'),
          child: const Text('Show anyway'),
        ),
        FilledButton(
          key: const Key('aiQueueRunAgain'),
          onPressed: () => Navigator.pop(ctx, 'run'),
          child: const Text('Run again'),
        ),
      ],
    ),
  );
}

/// Small status chip next to an AI button: pending / ready / failed.
class AiQueueStatusChip extends StatelessWidget {
  final int checkpointId;
  final String kind;
  final Color accent;
  final void Function(AiQueueItem item) onReview;

  const AiQueueStatusChip({
    super.key,
    required this.checkpointId,
    required this.kind,
    required this.onReview,
    this.accent = const Color(0xFF9B7FFF),
  });

  void _snack(BuildContext context, String text, {SnackBarAction? action}) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(text), action: action));
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<AiQueueItem>>(
      valueListenable: AiQueueService.items,
      builder: (context, _, __) {
        final item = checkpointId > 0 ? AiQueueService.latestFor(checkpointId, kind) : null;
        if (item == null) return const SizedBox.shrink();
        if (item.isReady) {
          return ActionChip(
            key: Key('aiQueueReady_$kind'),
            avatar: Icon(Icons.auto_awesome_rounded, size: 16, color: accent),
            label: const Text('AI ready · review'),
            labelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent),
            side: BorderSide(color: accent.withOpacity(0.6)),
            visualDensity: VisualDensity.compact,
            onPressed: () => onReview(item),
          );
        }
        if (item.isFailed) {
          return ActionChip(
            key: Key('aiQueueFailed_$kind'),
            avatar: const Icon(Icons.error_outline, size: 16, color: Color(0xFFC92A2A)),
            label: const Text('AI failed · retry'),
            labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFC92A2A)),
            visualDensity: VisualDensity.compact,
            onPressed: () {
              AiQueueService.retry(item.id);
              _snack(context, 'Trying again. ${item.error ?? ''}'.trim());
            },
          );
        }
        return ActionChip(
          key: Key('aiQueuePending_$kind'),
          avatar: const Icon(Icons.hourglass_top_rounded, size: 16),
          label: const Text('AI pending'),
          labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          visualDensity: VisualDensity.compact,
          onPressed: () => _snack(
            context,
            'Waiting for internet. It runs automatically after the next sync.',
            action: SnackBarAction(label: 'Cancel it', onPressed: () => AiQueueService.remove(item.id)),
          ),
        );
      },
    );
  }
}
