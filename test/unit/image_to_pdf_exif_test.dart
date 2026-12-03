import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:krocpdf/services/processing/local_processing_service.dart';

Uint8List _createJpegWithExifOrientation({
  required int width,
  required int height,
  int? orientation,
}) {
  final image = img.Image(width: width, height: height);
  // Paint top-left quadrant red and bottom-right blue so pixel orientation is verifiable.
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      if (x < width ~/ 2 && y < height ~/ 2) {
        image.setPixelRgba(x, y, 255, 0, 0, 255);
      } else {
        image.setPixelRgba(x, y, 0, 0, 255, 255);
      }
    }
  }
  if (orientation != null) {
    image.exif.imageIfd.orientation = orientation;
  }
  return Uint8List.fromList(img.encodeJpg(image, quality: 95));
}

void main() {
  group('Image to PDF EXIF orientation normalization', () {
    test(
      'rotates landscape JPEG with EXIF orientation 6 (90 CW) to portrait',
      () {
        final rawBytes = _createJpegWithExifOrientation(
          width: 200,
          height: 100,
          orientation: 6,
        );

        final bakedBytes = bakeExifOrientationIfNeeded(rawBytes);
        final decoded = img.decodeImage(bakedBytes);

        expect(decoded, isNotNull);
        expect(decoded!.width, equals(100));
        expect(decoded.height, equals(200));
        expect(decoded.exif.imageIfd.orientation, isNull);
      },
    );

    test(
      'rotates landscape JPEG with EXIF orientation 8 (270 CW) to portrait',
      () {
        final rawBytes = _createJpegWithExifOrientation(
          width: 200,
          height: 100,
          orientation: 8,
        );

        final bakedBytes = bakeExifOrientationIfNeeded(rawBytes);
        final decoded = img.decodeImage(bakedBytes);

        expect(decoded, isNotNull);
        expect(decoded!.width, equals(100));
        expect(decoded.height, equals(200));
        expect(decoded.exif.imageIfd.orientation, isNull);
      },
    );

    test('rotates JPEG with EXIF orientation 3 (180) and clears tag', () {
      final rawBytes = _createJpegWithExifOrientation(
        width: 120,
        height: 80,
        orientation: 3,
      );

      final bakedBytes = bakeExifOrientationIfNeeded(rawBytes);
      final decoded = img.decodeImage(bakedBytes);

      expect(decoded, isNotNull);
      expect(decoded!.width, equals(120));
      expect(decoded.height, equals(80));
      expect(decoded.exif.imageIfd.orientation, isNull);
      // Top-left red block should have moved to bottom-right after 180 rotation.
      final bottomRight = decoded.getPixel(110, 70);
      expect(bottomRight.r.toInt(), greaterThan(200));
      expect(bottomRight.b.toInt(), lessThan(60));
    });

    test('leaves bytes untouched when orientation is 1 or absent', () {
      final normalBytes = _createJpegWithExifOrientation(
        width: 160,
        height: 100,
        orientation: 1,
      );
      final noExifBytes = _createJpegWithExifOrientation(
        width: 160,
        height: 100,
        orientation: null,
      );

      expect(
        identical(bakeExifOrientationIfNeeded(normalBytes), normalBytes),
        isTrue,
      );
      expect(
        identical(bakeExifOrientationIfNeeded(noExifBytes), noExifBytes),
        isTrue,
      );
    });
  });
}
