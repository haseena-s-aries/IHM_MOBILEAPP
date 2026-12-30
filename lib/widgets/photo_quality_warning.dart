import 'dart:typed_data';

import 'package:Auras/service/photo_quality.dart';
import 'package:flutter/material.dart';

enum PhotoQualityChoice { use, retake }

class PhotoQualityItem {
  final Uint8List bytes;
  final PhotoQualityResult result;
  const PhotoQualityItem(this.bytes, this.result);
}

/// Warning only: "Use this photo" keeps it, "Retake" / "Choose again"
/// discards it. Closing the dialog any other way keeps the photo.
Future<PhotoQualityChoice> showPhotoQualityWarning(
  BuildContext context, {
  required List<PhotoQualityItem> items,
  required int total,
  required bool fromCamera,
}) async {
  final single = total == 1;
  final choice = await showDialog<PhotoQualityChoice>(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return AlertDialog(
        key: const Key('photoQualityDialog'),
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
        contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        title: Row(children: [
          const Icon(Icons.warning_amber_rounded, color: Color(0xFFD9822B)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              single ? 'Photo quality warning' : '${items.length} of $total photos may not be clear',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ]),
        content: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.55),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(item.bytes,
                              width: single ? 96 : 64, height: single ? 96 : 64, fit: BoxFit.cover, cacheWidth: 200,
                              errorBuilder: (_, __, ___) => const SizedBox(width: 64, height: 64)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(item.result.message,
                              style: TextStyle(fontSize: 13.5, color: theme.textTheme.bodyMedium?.color)),
                        ),
                      ],
                    ),
                  ),
                Text(
                  PhotoQualityResult(PhotoIssue.values
                          .where((i) => items.any((item) => item.result.issues.contains(i)))
                          .toList())
                      .tip,
                  style: TextStyle(fontSize: 12.5, color: theme.hintColor),
                ),
                const SizedBox(height: 6),
                Text(
                  single
                      ? 'You can still use this photo.'
                      : 'You can still use all the photos.',
                  style: TextStyle(fontSize: 12.5, color: theme.hintColor),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const Key('photoQualityRetake'),
            onPressed: () => Navigator.pop(ctx, PhotoQualityChoice.retake),
            child: Text(fromCamera ? 'Retake' : 'Choose again'),
          ),
          FilledButton(
            key: const Key('photoQualityUse'),
            onPressed: () => Navigator.pop(ctx, PhotoQualityChoice.use),
            child: Text(single ? 'Use this photo' : 'Use all'),
          ),
        ],
      );
    },
  );
  return choice ?? PhotoQualityChoice.use;
}
