import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krocpdf/features/files/presentation/pdf_viewer_screen.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

void main() {
  group('parseValidPdfPageNumber', () {
    test('returns parsed page number when within 1..pageCount', () {
      expect(parseValidPdfPageNumber('1', 5), equals(1));
      expect(parseValidPdfPageNumber(' 3 ', 5), equals(3));
      expect(parseValidPdfPageNumber('5', 5), equals(5));
    });

    test('returns null when out of range or non-numeric', () {
      expect(parseValidPdfPageNumber('0', 5), isNull);
      expect(parseValidPdfPageNumber('-2', 5), isNull);
      expect(parseValidPdfPageNumber('6', 5), isNull);
      expect(parseValidPdfPageNumber('abc', 5), isNull);
      expect(parseValidPdfPageNumber('', 5), isNull);
      expect(parseValidPdfPageNumber('1', 0), isNull);
    });
  });

  group('PdfViewerScreen widget tests', () {
    late Directory tempDir;
    late File samplePdf;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('krocpdf_viewer_test_');
      samplePdf = File('${tempDir.path}/sample.pdf');
      final doc = sf.PdfDocument();
      for (int i = 0; i < 4; i++) {
        doc.pages.add();
      }
      await samplePdf.writeAsBytes(await doc.save());
      doc.dispose();
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('shows File Not Found when path does not exist', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: PdfViewerScreen(
            filePath: '/nonexistent/path/missing.pdf',
            title: 'missing',
          ),
        ),
      );

      expect(find.text('File Not Found'), findsOneWidget);
      expect(find.text('missing.pdf'), findsOneWidget);
      expect(find.text('Go Back'), findsOneWidget);
    });

    testWidgets('toggles full-screen mode and restores AppBar on exit', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PdfViewerScreen(filePath: samplePdf.path, title: 'sample'),
        ),
      );

      expect(find.text('sample.pdf'), findsOneWidget);
      expect(find.byKey(const Key('pdf_fullscreen_button')), findsOneWidget);
      expect(find.byKey(const Key('pdf_exit_fullscreen_button')), findsNothing);

      await tester.tap(find.byKey(const Key('pdf_fullscreen_button')));
      await tester.pump();

      expect(find.text('sample.pdf'), findsNothing);
      expect(
        find.byKey(const Key('pdf_exit_fullscreen_button')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('pdf_exit_fullscreen_button')));
      await tester.pump();

      expect(find.text('sample.pdf'), findsOneWidget);
      expect(find.byKey(const Key('pdf_fullscreen_button')), findsOneWidget);
      expect(find.byKey(const Key('pdf_exit_fullscreen_button')), findsNothing);
    });
  });
}
