import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krocpdf/features/files/data/files_repository.dart';
import 'package:krocpdf/features/files/domain/saved_document.dart';
import 'package:krocpdf/features/files/presentation/files_screen.dart';

import 'files_screen_test.dart';

void main() {
  final now = DateTime(2026, 12, 8, 10, 0);

  List<SavedDocument> buildDocs() => [
    SavedDocument(
      id: 'doc_1',
      title: 'Alpha_Report',
      filePath: '/tmp/Alpha_Report.pdf',
      fileSizeBytes: 1024,
      createdAt: now,
      sourceType: SavedDocumentSource.merge,
    ),
    SavedDocument(
      id: 'doc_2',
      title: 'Beta_Invoice',
      filePath: '/tmp/Beta_Invoice.pdf',
      fileSizeBytes: 2048,
      createdAt: now,
      sourceType: SavedDocumentSource.compress,
    ),
    SavedDocument(
      id: 'doc_3',
      title: 'Gamma_Scan',
      filePath: '/tmp/Gamma_Scan.pdf',
      fileSizeBytes: 512,
      createdAt: now,
      sourceType: SavedDocumentSource.scan,
    ),
  ];

  Future<void> pumpScreen(
    WidgetTester tester,
    FakeSavedFilesNotifier notifier,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [savedFilesProvider.overrideWith((ref) => notifier)],
        child: const MaterialApp(home: FilesScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('FilesScreen batch selection mode', () {
    testWidgets(
      'long-press enters selection mode, tap toggles, and cancel exits silently',
      (tester) async {
        final notifier = FakeSavedFilesNotifier(buildDocs());
        await pumpScreen(tester, notifier);

        expect(find.text('Files'), findsOneWidget);
        expect(find.byType(Checkbox), findsNothing);
        expect(find.byType(FloatingActionButton), findsOneWidget);

        // Long-press first file row
        await tester.longPress(find.text('Alpha_Report.pdf'));
        await tester.pumpAndSettle();

        expect(find.text('1 selected'), findsOneWidget);
        expect(find.byType(Checkbox), findsNWidgets(3));
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(find.byTooltip('Select all'), findsOneWidget);
        expect(find.byTooltip('Share selected'), findsOneWidget);
        expect(find.byTooltip('Delete selected'), findsOneWidget);

        // Tap second file to toggle selection on
        await tester.tap(find.text('Beta_Invoice.pdf'));
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsOneWidget);

        // Tap first file again to toggle selection off
        await tester.tap(find.text('Alpha_Report.pdf'));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);

        // Cancel exits selection mode silently without confirmation dialog
        await tester.tap(find.byTooltip('Cancel selection'));
        await tester.pumpAndSettle();

        expect(find.text('Files'), findsOneWidget);
        expect(find.byType(Checkbox), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(FloatingActionButton), findsOneWidget);
      },
    );

    testWidgets('Select All / Deselect All toggles visible filtered items', (
      tester,
    ) async {
      final notifier = FakeSavedFilesNotifier(buildDocs());
      await pumpScreen(tester, notifier);

      // Filter to only Beta_Invoice via search
      await tester.enterText(find.byType(TextField), 'Beta');
      await tester.pumpAndSettle();
      expect(find.text('Beta_Invoice.pdf'), findsOneWidget);
      expect(find.text('Alpha_Report.pdf'), findsNothing);

      await tester.longPress(find.text('Beta_Invoice.pdf'));
      await tester.pumpAndSettle();

      // Since only 1 visible item exists and it is selected, tooltip is Deselect all
      expect(find.byTooltip('Deselect all'), findsOneWidget);
      await tester.tap(find.byTooltip('Deselect all'));
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsOneWidget);

      // Tap Select all -> selects the visible filtered item
      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
    });

    testWidgets(
      'Batch Delete shows count confirmation dialog and deletes selected files',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('kroc_batch_del_');
        addTearDown(() {
          try {
            if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
          } catch (_) {}
        });

        final f1 = File('${tempDir.path}/A.pdf')..writeAsStringSync('a');
        final f2 = File('${tempDir.path}/B.pdf')..writeAsStringSync('b');
        final f3 = File('${tempDir.path}/C.pdf')..writeAsStringSync('c');

        final docs = [
          SavedDocument(
            id: 'd1',
            title: 'A',
            filePath: f1.path,
            fileSizeBytes: 1,
            createdAt: now,
          ),
          SavedDocument(
            id: 'd2',
            title: 'B',
            filePath: f2.path,
            fileSizeBytes: 1,
            createdAt: now,
          ),
          SavedDocument(
            id: 'd3',
            title: 'C',
            filePath: f3.path,
            fileSizeBytes: 1,
            createdAt: now,
          ),
        ];

        final notifier = FakeSavedFilesNotifier(docs);
        await pumpScreen(tester, notifier);

        await tester.longPress(find.text('A.pdf'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('B.pdf'));
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsOneWidget);

        await tester.tap(find.byTooltip('Delete selected'));
        await tester.pumpAndSettle();

        expect(find.text('Delete 2 Files?'), findsOneWidget);
        expect(
          find.text(
            'Are you sure you want to delete 2 selected files? This cannot be undone.',
          ),
          findsOneWidget,
        );

        await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
        await tester.pumpAndSettle();

        expect(find.text('Deleted 2 files'), findsOneWidget);
        expect(find.text('A.pdf'), findsNothing);
        expect(find.text('B.pdf'), findsNothing);
        expect(find.text('C.pdf'), findsOneWidget);
        expect(find.text('Files'), findsOneWidget);
      },
    );

    testWidgets(
      'External deletion drops vanished file silently from active selection',
      (tester) async {
        final notifier = FakeSavedFilesNotifier(buildDocs());
        await pumpScreen(tester, notifier);

        await tester.longPress(find.text('Alpha_Report.pdf'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Beta_Invoice.pdf'));
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsOneWidget);

        // Simulate external deletion updating provider state
        await notifier.delete(buildDocs().first);
        await tester.pumpAndSettle();

        expect(find.text('1 selected'), findsOneWidget);
        expect(find.text('Alpha_Report.pdf'), findsNothing);
        expect(find.text('Beta_Invoice.pdf'), findsOneWidget);
      },
    );

    testWidgets(
      'Batch Share handles missing files on disk gracefully with info feedback',
      (tester) async {
        final notifier = FakeSavedFilesNotifier(buildDocs());
        await pumpScreen(tester, notifier);

        await tester.longPress(find.text('Alpha_Report.pdf'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Share selected'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.text(
            'Selected files were deleted or moved from device storage.',
          ),
          findsOneWidget,
        );
      },
    );
  });
}
