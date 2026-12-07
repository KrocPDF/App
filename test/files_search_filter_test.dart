import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krocpdf/features/files/data/files_repository.dart';
import 'package:krocpdf/features/files/domain/saved_document.dart';
import 'package:krocpdf/features/files/presentation/files_screen.dart';

import 'files_screen_test.dart';

void main() {
  final now = DateTime(2026, 12, 5, 12, 0);

  List<SavedDocument> buildSampleDocs() => [
    SavedDocument(
      id: '1',
      title: 'Q4_Report',
      filePath: '/docs/Q4_Report.pdf',
      fileSizeBytes: 1024,
      createdAt: now,
      sourceType: SavedDocumentSource.merge,
    ),
    SavedDocument(
      id: '2',
      title: 'Invoice_2026',
      filePath: '/docs/Invoice_2026.pdf',
      fileSizeBytes: 2048,
      createdAt: now,
      sourceType: SavedDocumentSource.compress,
    ),
    SavedDocument(
      id: '3',
      title: 'Receipt_Scan',
      filePath: '/docs/Receipt_Scan.pdf',
      fileSizeBytes: 512,
      createdAt: now,
      sourceType: SavedDocumentSource.scan,
    ),
    SavedDocument(
      id: '4',
      title: 'Photo_Album',
      filePath: '/docs/Photo_Album.pdf',
      fileSizeBytes: 4096,
      createdAt: now,
      sourceType: SavedDocumentSource.convert,
    ),
    SavedDocument(
      id: '5',
      title: 'Legacy_Notes',
      filePath: '/docs/Legacy_Notes.pdf',
      fileSizeBytes: 300,
      createdAt: now,
      sourceType: SavedDocumentSource.importFile,
    ),
    SavedDocument(
      id: '6',
      title: 'Compressed_Invoice_Old',
      filePath: '/docs/Compressed_Invoice_Old.pdf',
      fileSizeBytes: 800,
      createdAt: now,
      sourceType: SavedDocumentSource.importFile,
    ),
  ];

  group('FileFilterCategory & FilesRepository.filterDocuments', () {
    test('exposes all 5 expected category labels', () {
      expect(FileFilterCategory.values.map((c) => c.label).toList(), [
        'All',
        'Merged',
        'Compressed',
        'Scanned',
        'Converted',
      ]);
    });

    test(
      'filters by query case-insensitively without mutating source list',
      () {
        final docs = buildSampleDocs();
        final originalLength = docs.length;

        final invoiceMatches = FilesRepository.filterDocuments(
          docs,
          query: 'invoice',
        );
        expect(invoiceMatches.map((d) => d.title), [
          'Invoice_2026',
          'Compressed_Invoice_Old',
        ]);

        final pdfMatches = FilesRepository.filterDocuments(
          docs,
          query: 'report.pdf',
        );
        expect(pdfMatches.map((d) => d.title), ['Q4_Report']);
        expect(docs.length, originalLength);
      },
    );

    test('filters by each category and handles legacy files gracefully', () {
      final docs = buildSampleDocs();

      expect(
        FilesRepository.filterDocuments(
          docs,
          category: FileFilterCategory.all,
        ).length,
        6,
      );
      expect(
        FilesRepository.filterDocuments(
          docs,
          category: FileFilterCategory.merged,
        ).map((d) => d.title),
        ['Q4_Report'],
      );
      expect(
        FilesRepository.filterDocuments(
          docs,
          category: FileFilterCategory.compressed,
        ).map((d) => d.title),
        ['Invoice_2026', 'Compressed_Invoice_Old'],
      );
      expect(
        FilesRepository.filterDocuments(
          docs,
          category: FileFilterCategory.scanned,
        ).map((d) => d.title),
        ['Receipt_Scan'],
      );
      expect(
        FilesRepository.filterDocuments(
          docs,
          category: FileFilterCategory.converted,
        ).map((d) => d.title),
        ['Photo_Album'],
      );
    });

    test('combines search query and category filter with AND logic', () {
      final docs = buildSampleDocs();

      final result = FilesRepository.filterDocuments(
        docs,
        query: 'old',
        category: FileFilterCategory.compressed,
      );
      expect(result.map((d) => d.title), ['Compressed_Invoice_Old']);

      final mismatch = FilesRepository.filterDocuments(
        docs,
        query: 'old',
        category: FileFilterCategory.merged,
      );
      expect(mismatch, isEmpty);
    });

    test(
      'SavedDocument.fromJson falls back gracefully when sourceType is absent',
      () {
        final legacyCompressed = SavedDocument.fromJson({
          'id': 'legacy_1',
          'title': 'Compressed_Doc',
          'filePath': '/docs/Compressed_Doc.pdf',
          'fileSizeBytes': 100,
          'createdAt': now.toIso8601String(),
        });
        expect(legacyCompressed.sourceType, SavedDocumentSource.compress);

        final legacyUntyped = SavedDocument.fromJson({
          'id': 'legacy_2',
          'title': 'Plain_File',
          'filePath': '/docs/Plain_File.pdf',
          'fileSizeBytes': 100,
          'createdAt': now.toIso8601String(),
        });
        expect(legacyUntyped.sourceType, SavedDocumentSource.importFile);
        expect(FilesRepository.resolveDocumentCategory(legacyUntyped), isNull);
      },
    );

    test('loadDocuments infers category for unindexed files on disk', () async {
      final tempDir = Directory.systemTemp.createTempSync('kroc_filter_repo_');
      addTearDown(() {
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      File('${tempDir.path}/Merged_Deck.pdf').writeAsStringSync('pdf');
      File('${tempDir.path}/Untyped_File.pdf').writeAsStringSync('pdf');
      File(
        '${tempDir.path}/${FilesRepository.indexFileName}',
      ).writeAsStringSync(jsonEncode([]));

      final repo = FilesRepository(storageDirectoryOverride: tempDir);
      final loaded = await repo.loadDocuments();
      final byTitle = {for (final d in loaded) d.title: d};

      expect(byTitle['Merged_Deck']?.sourceType, SavedDocumentSource.merge);
      expect(
        byTitle['Untyped_File']?.sourceType,
        SavedDocumentSource.importFile,
      );
    });
  });

  group('FilesScreen search and category filter UI', () {
    Future<void> pumpFilesScreen(
      WidgetTester tester,
      List<SavedDocument> docs,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            savedFilesProvider.overrideWith(
              (ref) => FakeSavedFilesNotifier(docs),
            ),
          ],
          child: const MaterialApp(home: FilesScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('supports real-time search, clear button, and all 5 chips', (
      tester,
    ) async {
      await pumpFilesScreen(tester, buildSampleDocs());

      // All 5 filter chips are rendered
      for (final category in FileFilterCategory.values) {
        expect(find.widgetWithText(ChoiceChip, category.label), findsOneWidget);
      }

      // Initially first items are visible, and scrolling reveals Legacy_Notes.pdf
      expect(find.text('Q4_Report.pdf'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Legacy_Notes.pdf'),
        200,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Legacy_Notes.pdf'), findsOneWidget);

      // Search filters in real time
      await tester.enterText(find.byType(TextField), 'invoice');
      await tester.pumpAndSettle();
      expect(find.text('Invoice_2026.pdf'), findsOneWidget);
      expect(find.text('Compressed_Invoice_Old.pdf'), findsOneWidget);
      expect(find.text('Q4_Report.pdf'), findsNothing);

      // Clear search (X) restores all results
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Q4_Report.pdf'), findsOneWidget);

      // Switch across category chips
      await tester.tap(find.widgetWithText(ChoiceChip, 'Merged'));
      await tester.pumpAndSettle();
      expect(find.text('Q4_Report.pdf'), findsOneWidget);
      expect(find.text('Invoice_2026.pdf'), findsNothing);
      expect(find.text('Legacy_Notes.pdf'), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Compressed'));
      await tester.pumpAndSettle();
      expect(find.text('Invoice_2026.pdf'), findsOneWidget);
      expect(find.text('Compressed_Invoice_Old.pdf'), findsOneWidget);
      expect(find.text('Q4_Report.pdf'), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Scanned'));
      await tester.pumpAndSettle();
      expect(find.text('Receipt_Scan.pdf'), findsOneWidget);
      expect(find.text('Invoice_2026.pdf'), findsNothing);

      final convertedChip = find.widgetWithText(ChoiceChip, 'Converted');
      await tester.ensureVisible(convertedChip);
      await tester.pumpAndSettle();
      await tester.tap(convertedChip);
      await tester.pumpAndSettle();
      expect(find.text('Photo_Album.pdf'), findsOneWidget);
      expect(find.text('Receipt_Scan.pdf'), findsNothing);
    });

    testWidgets(
      'combines search and chip with AND logic and Clear filters resets both',
      (tester) async {
        await pumpFilesScreen(tester, buildSampleDocs());

        await tester.tap(find.widgetWithText(ChoiceChip, 'Compressed'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'invoice');
        await tester.pumpAndSettle();

        expect(find.text('Invoice_2026.pdf'), findsOneWidget);
        expect(find.text('Compressed_Invoice_Old.pdf'), findsOneWidget);

        // Narrow further with AND logic to no matches
        await tester.enterText(find.byType(TextField), 'nonexistent_xyz');
        await tester.pumpAndSettle();

        expect(find.text('No Matching Files'), findsOneWidget);
        expect(find.text('No Saved Files Yet'), findsNothing);
        expect(find.text('Clear filters'), findsOneWidget);

        // Tap Clear filters -> resets search text and selects All
        await tester.tap(find.text('Clear filters'));
        await tester.pumpAndSettle();

        expect(find.text('Q4_Report.pdf'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Legacy_Notes.pdf'),
          200,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        expect(find.text('Legacy_Notes.pdf'), findsOneWidget);
        final textField = tester.widget<TextField>(find.byType(TextField));
        expect(textField.controller?.text, isEmpty);
        final allChip = tester.widget<ChoiceChip>(
          find.widgetWithText(ChoiceChip, 'All'),
        );
        expect(allChip.selected, isTrue);
      },
    );
  });
}
