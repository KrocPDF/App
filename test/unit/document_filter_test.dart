import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:krocpdf/features/tool_flow/domain/scanned_document.dart';
import 'package:krocpdf/features/tool_flow/presentation/document_editor_screen.dart';
import 'package:krocpdf/services/processing/local_processing_service.dart';

void main() {
  img.Image buildSampleImage() {
    final image = img.Image(width: 4, height: 1);
    image.setPixelRgb(0, 0, 40, 80, 120); // dark cool tone
    image.setPixelRgb(1, 0, 120, 120, 120); // mid gray (<= 128)
    image.setPixelRgb(2, 0, 180, 140, 100); // warm highlight (> 128)
    image.setPixelRgb(3, 0, 220, 230, 240); // bright highlight
    return image;
  }

  group('applyDocumentFilter', () {
    test('original leaves pixels unchanged', () {
      final src = buildSampleImage();
      final out = applyDocumentFilter(src, 'original');
      expect(out.getPixel(0, 0).r, 40);
      expect(out.getPixel(0, 0).b, 120);
    });

    test('grayscale equalizes RGB channels', () {
      final src = buildSampleImage();
      final out = applyDocumentFilter(src, 'grayscale');
      for (int x = 0; x < out.width; x++) {
        final px = out.getPixel(x, 0);
        expect(px.r, equals(px.g));
        expect(px.g, equals(px.b));
      }
    });

    test('blackAndWhite binarizes every pixel strictly to 0 or 255', () {
      final src = buildSampleImage();
      final out = applyDocumentFilter(src, 'blackAndWhite');
      for (int x = 0; x < out.width; x++) {
        final px = out.getPixel(x, 0);
        expect(px.r == 0 || px.r == 255, isTrue);
        expect(px.g, equals(px.r));
        expect(px.b, equals(px.r));
      }
      // Bright pixel (220,230,240) -> white (255); dark pixel (40,80,120) -> black (0)
      expect(out.getPixel(0, 0).r, 0);
      expect(out.getPixel(3, 0).r, 255);
    });

    test('magicColor boosts contrast/saturation relative to original', () {
      final src = buildSampleImage();
      final before = src.getPixel(2, 0);
      final beforeR = before.r.toInt();
      final beforeB = before.b.toInt();

      final out = applyDocumentFilter(src, 'magicColor');
      final after = out.getPixel(2, 0);

      expect(after.r.toInt(), greaterThan(beforeR));
      expect((after.r - after.b).abs(), greaterThan((beforeR - beforeB).abs()));
    });
  });

  group('DocumentEditorScreen filter sheet', () {
    testWidgets(
      'displays all 4 presets and applies Magic Color with ColorFiltered preview',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        container.read(documentEditorProvider.notifier).init([
          '/nonexistent/scan_1.jpg',
        ], title: 'FilterTest');

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: DocumentEditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Filter'));
        await tester.pumpAndSettle();

        expect(find.text('Original'), findsOneWidget);
        expect(find.text('Magic Color'), findsOneWidget);
        expect(find.text('Grayscale'), findsOneWidget);
        expect(find.text('Black & White (High Contrast)'), findsOneWidget);

        await tester.tap(find.text('Magic Color'));
        await tester.pumpAndSettle();

        final page = container.read(documentEditorProvider).currentPage!;
        expect(page.filter, PageFilter.magicColor);
        expect(page.isModified, isTrue);
        expect(find.byType(ColorFiltered), findsWidgets);
      },
    );
  });
}
