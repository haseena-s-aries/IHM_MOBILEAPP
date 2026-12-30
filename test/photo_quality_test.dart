import 'dart:math';
import 'dart:typed_data';

import 'package:Auras/service/photo_quality.dart';
import 'package:Auras/widgets/photo_quality_warning.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

img.Image scene(int w, int h, {double light = 1, int noise = 6}) {
  final r = Random(1);
  final im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8(120, 125, 130));
  for (var i = 0; i < 40; i++) {
    final x = r.nextInt(w), y = r.nextInt(h);
    img.fillRect(im,
        x1: x, y1: y, x2: x + r.nextInt(w ~/ 4), y2: y + r.nextInt(h ~/ 4),
        color: img.ColorRgb8(r.nextInt(200) + 30, r.nextInt(200) + 30, r.nextInt(200) + 30));
  }
  for (var i = 0; i < 30; i++) {
    img.drawLine(im,
        x1: r.nextInt(w), y1: r.nextInt(h), x2: r.nextInt(w), y2: r.nextInt(h),
        color: img.ColorRgb8(20, 20, 20), thickness: 3);
  }
  for (final p in im) {
    double f(num v) => (v * light + r.nextInt(noise * 2 + 1) - noise).clamp(0, 255).toDouble();
    p
      ..r = f(p.r)
      ..g = f(p.g)
      ..b = f(p.b);
  }
  return im;
}

img.Image plainWall({bool bolt = false}) {
  final im = img.Image(width: 1800, height: 1350);
  img.fill(im, color: img.ColorRgb8(140, 145, 150));
  final r = Random(3);
  for (final p in im) {
    final n = r.nextInt(7) - 3;
    p
      ..r = (p.r + n).clamp(0, 255)
      ..g = (p.g + n).clamp(0, 255)
      ..b = (p.b + n).clamp(0, 255);
  }
  if (bolt) img.fillCircle(im, x: 600, y: 675, radius: 40, color: img.ColorRgb8(40, 40, 40));
  return im;
}

List<PhotoIssue> issues(img.Image im) =>
    PhotoQuality.analyze(Uint8List.fromList(img.encodeJpg(im, quality: 75))).issues;

void main() {
  test('good photos give no warning', () {
    expect(issues(scene(1800, 1350)), isEmpty);
    expect(issues(scene(1800, 1350, light: 0.45)), isEmpty, reason: 'dim engine room is not too dark');
    expect(issues(img.gaussianBlur(scene(1800, 1350), radius: 4)), isEmpty, reason: 'slight softness is OK');
    expect(issues(plainWall()), isEmpty, reason: 'plain wall is not blurry');
    expect(issues(plainWall(bolt: true)), isEmpty);
  });

  test('bad photos are flagged', () {
    expect(issues(scene(1800, 1350, light: 0.2, noise: 4)), [PhotoIssue.dark]);
    expect(issues(img.gaussianBlur(scene(1800, 1350), radius: 10)), [PhotoIssue.blurry]);
    expect(issues(img.gaussianBlur(scene(1800, 1350), radius: 6)), [PhotoIssue.blurry], reason: 'moderate blur');
    expect(issues(scene(1800, 1350, light: 2.5)), contains(PhotoIssue.bright));
    expect(issues(scene(400, 300)), [PhotoIssue.small]);
    // Very dark photos have too little detail to judge focus: "too dark" is enough.
    expect(issues(img.gaussianBlur(scene(1800, 1350, light: 0.2, noise: 2), radius: 12)), contains(PhotoIssue.dark));
  });

  test('same resize as the website (area average)', () {
    final src = Float64List.fromList(List.generate(16, (i) => i.toDouble()));
    expect(PhotoQuality.boxResize(src, 4, 4, 2, 2), [2.5, 4.5, 10.5, 12.5]);
  });

  test('unreadable file gives no warning', () {
    expect(PhotoQuality.analyze(Uint8List.fromList([1, 2, 3])).hasIssues, isFalse);
  });

  test('message and tip', () {
    const r = PhotoQualityResult([PhotoIssue.dark, PhotoIssue.blurry]);
    expect(r.message, 'This photo is too dark and blurry or out of focus.');
    expect(r.tip,
        'Turn on the flash or use a torch, hold the phone steady and tap the screen to focus, and move closer to the affected area.');
  });

  group('dialog', () {
    final bytes = Uint8List.fromList(img.encodeJpg(scene(200, 150)));
    Future<PhotoQualityChoice?> open(WidgetTester tester, {int total = 1, bool camera = true}) async {
      PhotoQualityChoice? result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async => result = await showPhotoQualityWarning(context,
                items: [PhotoQualityItem(bytes, const PhotoQualityResult([PhotoIssue.dark]))],
                total: total,
                fromCamera: camera),
            child: const Text('go'),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('camera: Use this photo / Retake', (tester) async {
      await open(tester);
      expect(find.text('Photo quality warning'), findsOneWidget);
      expect(find.text('This photo is too dark.'), findsOneWidget);
      expect(find.text('Retake'), findsOneWidget);
      await tester.tap(find.text('Use this photo'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('photoQualityDialog')), findsNothing);
    });

    testWidgets('returns retake and defaults to use when dismissed', (tester) async {
      PhotoQualityChoice? result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async => result = await showPhotoQualityWarning(context,
                items: [PhotoQualityItem(bytes, const PhotoQualityResult([PhotoIssue.blurry]))],
                total: 3,
                fromCamera: false),
            child: const Text('go'),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('1 of 3 photos may not be clear'), findsOneWidget);
      expect(find.text('Use all'), findsOneWidget);
      await tester.tap(find.text('Choose again'));
      await tester.pumpAndSettle();
      expect(result, PhotoQualityChoice.retake);

      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5)); // outside the dialog
      await tester.pumpAndSettle();
      expect(result, PhotoQualityChoice.use);
    });
  });
}
