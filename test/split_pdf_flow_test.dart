import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krocpdf/features/files/data/files_repository.dart';
import 'package:krocpdf/features/tool_flow/presentation/tool_flow_screen.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'files_screen_test.dart';

File _createSplitFlowPdf(Directory dir, String name, int pageCount) {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14);
  for (int i = 0; i < pageCount; i++) {
    final page = doc.pages.add();
    page.graphics.drawString(
      'Page ${i + 1}',
      font,
      bounds: const Rect.fromLTWH(40, 40, 200, 40),
    );
  }
  final bytes = doc.saveSync();
  doc.dispose();
  final file = File('${dir.path}/$name');
  file.writeAsBytesSync(bytes);
  return file;
}

void main() {
  group('ToolFlowScreen Split PDF dialogs and validation', () {
    late Directory tempDir;
    const pathProviderChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('kroc_split_flow_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async {
            return tempDir.path;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> openSplitOptions(
      WidgetTester tester,
      String filePath,
      int expectedPages,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            savedFilesProvider.overrideWith(
              (ref) => FakeSavedFilesNotifier(const []),
            ),
          ],
          child: MaterialApp(
            home: ToolFlowScreen(
              toolId: 'split_pdf',
              initialFilePath: filePath,
            ),
          ),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (find.textContaining('1-$expectedPages').evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();
    }

    testWidgets(
      'shows Omitted Pages Detected gap dialog, Cancel aborts and Continue runs split',
      (tester) async {
        final pdf = _createSplitFlowPdf(tempDir, 'gap_10p.pdf', 10);
        await openSplitOptions(tester, pdf.path, 10);

        // Enter gapped range (omits pages 3-7)
        await tester.enterText(
          find.widgetWithText(TextField, 'e.g. 1-3, 5, 8-10'),
          '1-2, 8-10',
        );
        await tester.pumpAndSettle();

        final splitBtn = find.widgetWithText(ElevatedButton, 'Split PDF');
        await tester.ensureVisible(splitBtn);
        await tester.tap(splitBtn);
        await tester.pumpAndSettle();

        expect(find.text('Omitted Pages Detected'), findsOneWidget);
        expect(
          find.text(
            "Pages 3–7 won't be included in any output file.\n\nDo you want to continue?",
          ),
          findsOneWidget,
        );

        // Cancel stays on Options
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Omitted Pages Detected'), findsNothing);
        expect(
          find.widgetWithText(ElevatedButton, 'Split PDF'),
          findsOneWidget,
        );

        // Tap Split PDF again -> Continue executes split
        await tester.tap(splitBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
        for (var i = 0; i < 30; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump(const Duration(milliseconds: 100));
          if (find
              .textContaining('Successfully split into')
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }

        expect(
          find.text('Successfully split into 2 PDF files'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'shows High File Count confirmation dialog for 15+ output files',
      (tester) async {
        final pdf = _createSplitFlowPdf(tempDir, 'many_16p.pdf', 16);
        await openSplitOptions(tester, pdf.path, 16);

        await tester.tap(find.widgetWithText(ChoiceChip, 'Extract All Pages'));
        await tester.pumpAndSettle();

        final splitBtn = find.widgetWithText(ElevatedButton, 'Split PDF');
        await tester.ensureVisible(splitBtn);
        await tester.tap(splitBtn);
        await tester.pumpAndSettle();

        expect(find.text('High File Count'), findsOneWidget);
        expect(
          find.textContaining('create 16 separate PDF files'),
          findsOneWidget,
        );

        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('High File Count'), findsNothing);

        await tester.tap(splitBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Proceed'));
        for (var i = 0; i < 30; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump(const Duration(milliseconds: 100));
          if (find
              .textContaining('Successfully split into')
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }

        expect(
          find.text('Successfully split into 16 PDF files'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'displays validation error and disables Split PDF for malformed or out-of-bounds ranges',
      (tester) async {
        final pdf = _createSplitFlowPdf(tempDir, 'val_5p.pdf', 5);
        await openSplitOptions(tester, pdf.path, 5);

        final rangeField = find.widgetWithText(TextField, 'e.g. 1-3, 5, 8-10');

        await tester.enterText(rangeField, '1--4');
        await tester.pumpAndSettle();
        expect(find.textContaining('Invalid range syntax'), findsOneWidget);
        var splitBtn = tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Split PDF'),
        );
        expect(splitBtn.onPressed, isNull);

        await tester.enterText(rangeField, '1-9');
        await tester.pumpAndSettle();
        expect(
          find.textContaining('exceeds document page count of 5'),
          findsOneWidget,
        );
        splitBtn = tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Split PDF'),
        );
        expect(splitBtn.onPressed, isNull);
      },
    );
  });
}
