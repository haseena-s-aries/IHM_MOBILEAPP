import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Quick, offline check of an inspection photo: too dark, too bright,
/// blurry or very small. Only gives warnings; the photo is never changed.
///
/// The same rules (and limits) are used by the website
/// (wwwroot/js/ihm-photo-quality.js). Limits are deliberately loose so a
/// normal engine-room photo does not warn.
class PhotoQuality {
  static const int analysisSize = 512;

  /// Average brightness (0-255) below this is "too dark" ...
  static const double darkMean = 35;

  /// ... or below [dimMean] when even the brightest parts stay dim.
  static const double dimMean = 50;
  static const double dimP95 = 90;

  /// More than this share of pure-white pixels is "too bright".
  static const double clippedShare = 0.5;
  static const double brightMean = 235;

  /// Sharpness of the sharpest part of the photo below this is "blurry".
  static const double blurSharpness = 100;

  /// Only call a photo blurry when it has visible content (a plain wall
  /// has low contrast and little detail, but is not blurry).
  static const double blurMinContrast = 10;

  /// Shorter side (pixels) below this is "very small".
  static const int minSide = 600;

  /// Runs in a background isolate so the screen does not freeze.
  static Future<PhotoQualityResult> check(Uint8List bytes) async {
    try {
      return await compute(analyze, bytes);
    } catch (_) {
      return PhotoQualityResult.ok;
    }
  }

  /// Never throws: an unreadable image gives no warning.
  static PhotoQualityResult analyze(Uint8List bytes) {
    try {
      return _analyze(bytes);
    } catch (_) {
      return PhotoQualityResult.ok;
    }
  }

  static PhotoQualityResult _analyze(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return PhotoQualityResult.ok;
    final image = img.bakeOrientation(decoded);
    final width = image.width, height = image.height;
    final full = Float64List(width * height);
    for (final p in image) {
      full[p.y * width + p.x] = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
    }
    final scale = math.min(1.0, analysisSize / math.max(width, height));
    final w = math.max(1, (width * scale).round()), h = math.max(1, (height * scale).round());
    final gray = boxResize(full, width, height, w, h);
    return evaluate(gray, w, h, width, height);
  }

  /// Area average resize (the website uses the same formula, so both give
  /// the same result for the same photo).
  static Float64List boxResize(Float64List src, int sw, int sh, int w, int h) {
    if (sw == w && sh == h) return src;
    final out = Float64List(w * h);
    for (var y = 0; y < h; y++) {
      final y0 = y * sh ~/ h, y1 = math.max(y0 + 1, (y + 1) * sh ~/ h);
      for (var x = 0; x < w; x++) {
        final x0 = x * sw ~/ w, x1 = math.max(x0 + 1, (x + 1) * sw ~/ w);
        var sum = 0.0;
        for (var yy = y0; yy < y1; yy++) {
          final row = yy * sw;
          for (var xx = x0; xx < x1; xx++) {
            sum += src[row + xx];
          }
        }
        out[y * w + x] = sum / ((y1 - y0) * (x1 - x0));
      }
    }
    return out;
  }

  /// Shared rules on a grayscale buffer (0-255).
  @visibleForTesting
  static PhotoQualityResult evaluate(Float64List gray, int w, int h, int originalWidth, int originalHeight) {
    final n = gray.length;
    if (n == 0) return PhotoQualityResult.ok;
    final hist = List<int>.filled(256, 0);
    var sum = 0.0;
    var clipped = 0;
    for (final g in gray) {
      sum += g;
      final v = g.round().clamp(0, 255);
      hist[v]++;
      if (v >= 250) clipped++;
    }
    final mean = sum / n;
    var sq = 0.0;
    for (final g in gray) {
      sq += (g - mean) * (g - mean);
    }
    final contrast = math.sqrt(sq / n);
    var acc = 0, p95 = 255;
    for (var v = 0; v < 256; v++) {
      acc += hist[v];
      if (acc >= n * 0.95) {
        p95 = v;
        break;
      }
    }

    // Sharpness: variance of the Laplacian in a 4x4 grid; the sharpest tile
    // counts, so a plain wall with one sharp bolt is not called blurry.
    var sharpness = 0.0;
    if (w >= 8 && h >= 8) {
      const tiles = 4;
      for (var ty = 0; ty < tiles; ty++) {
        for (var tx = 0; tx < tiles; tx++) {
          final x0 = math.max(1, tx * w ~/ tiles), x1 = math.min(w - 1, (tx + 1) * w ~/ tiles);
          final y0 = math.max(1, ty * h ~/ tiles), y1 = math.min(h - 1, (ty + 1) * h ~/ tiles);
          var s = 0.0, s2 = 0.0;
          var count = 0;
          for (var y = y0; y < y1; y++) {
            final row = y * w;
            for (var x = x0; x < x1; x++) {
              final i = row + x;
              final lap = 4 * gray[i] - gray[i - 1] - gray[i + 1] - gray[i - w] - gray[i + w];
              s += lap;
              s2 += lap * lap;
              count++;
            }
          }
          if (count > 0) {
            final m = s / count;
            sharpness = math.max(sharpness, s2 / count - m * m);
          }
        }
      }
    }

    final issues = <PhotoIssue>[];
    if (mean < darkMean || (mean < dimMean && p95 < dimP95)) issues.add(PhotoIssue.dark);
    if (clipped / n > clippedShare || mean > brightMean) issues.add(PhotoIssue.bright);
    if (w >= 8 && h >= 8 && sharpness < blurSharpness && contrast >= blurMinContrast) issues.add(PhotoIssue.blurry);
    if (math.min(originalWidth, originalHeight) < minSide) issues.add(PhotoIssue.small);
    return PhotoQualityResult(issues, brightness: mean, sharpness: sharpness, contrast: contrast);
  }
}

enum PhotoIssue { dark, bright, blurry, small }

class PhotoQualityResult {
  final List<PhotoIssue> issues;
  final double brightness;
  final double sharpness;
  final double contrast;

  const PhotoQualityResult(this.issues, {this.brightness = 0, this.sharpness = 0, this.contrast = 0});
  static const ok = PhotoQualityResult([]);

  bool get hasIssues => issues.isNotEmpty;

  /// e.g. "This photo is too dark and blurry."
  String get message {
    final parts = <String>[
      if (issues.contains(PhotoIssue.dark)) 'too dark',
      if (issues.contains(PhotoIssue.bright)) 'too bright (washed out)',
      if (issues.contains(PhotoIssue.blurry)) 'blurry or out of focus',
      if (issues.contains(PhotoIssue.small)) 'very small, so details may not be visible',
    ];
    if (parts.isEmpty) return '';
    final joined = parts.length == 1
        ? parts.first
        : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
    return 'This photo is $joined.';
  }

  /// What to do differently.
  String get tip {
    final tips = <String>[
      if (issues.contains(PhotoIssue.dark)) 'turn on the flash or use a torch',
      if (issues.contains(PhotoIssue.bright)) 'avoid pointing at a light or strong sunlight',
      if (issues.contains(PhotoIssue.blurry)) 'hold the phone steady and tap the screen to focus',
      if (issues.contains(PhotoIssue.small)) 'use the camera instead of a small or cropped image',
    ];
    if (tips.isEmpty) return '';
    final first = tips.first;
    return '${first[0].toUpperCase()}${first.substring(1)}'
        '${tips.length > 1 ? ', ${tips.skip(1).join(', ')}' : ''}, and move closer to the affected area.';
  }
}
