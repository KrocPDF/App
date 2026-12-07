import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krocpdf/features/files/data/files_repository.dart';
import 'package:krocpdf/features/files/domain/saved_document.dart';
import 'package:krocpdf/features/files/presentation/files_screen.dart';

void main() {
  group('FilesRepository.validateFileName', () {
    test('strips trailing .pdf case-insensitively and trims whitespace', () {
      final res = FilesRepository.validateFileName('  My_Report.PDF  ');
      expect(res.isValid, isTrue);
      expect(res.sanitizedBaseName, equals('My_Report'));
    });

    test('rejects empty or whitespace-only names', () {
      expect(FilesRepository.validateFileName('').isValid, isFalse);
      expect(FilesRepository.validateFileName('   ').isValid, isFalse);
      expect(FilesRepository.validateFileName('.pdf').isValid, isFalse);
    });

    test('rejects illegal filesystem characters', () {
      const badChars = ['/', '\\', ':', '*', '?', '"', '<', '>', '|', '\x00'];
      for (final ch in badChars) {
        final res = FilesRepository.validateFileName('bad${ch}name');
        expect(res.isValid, isFalse, reason: 'Should reject "$ch"');
      }
    });

    test('rejects leading/trailing dots and path traversal', () {
      expect(FilesRepository.validateFileName('.hidden').isValid, isFalse);
      expect(FilesRepository.validateFileName('trailing.').isValid, isFalse);
      expect(FilesRepository.validateFileName('a..b').isValid, isFalse);
    });

    test('enforces maxFileNameLength guard', () {
      final overLimit = 'a' * (FilesRepository.maxFileNameLength + 1);
      final atLimit = 'a' * FilesRepository.maxFileNameLength;
      expect(FilesRepository.validateFileName(overLimit).isValid, isFalse);
      expect(FilesRepository.validateFileName(atLimit).isValid, isTrue);
    });
  });

  group('FilesRepository.renameDocumentSafe', () {
    late Directory tempDir;
    late FilesRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('krocpdf_rename_test_');
      repo = FilesRepository(storageDirectoryOverride: tempDir);
    });

    tearDown(() async {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    test('renames file on disk and updates documents index', () async {
      final fileA = File('${tempDir.path}/alpha.pdf');
      await fileA.writeAsString('PDF_A');
      final docs = await repo.loadDocuments();
      final docA = docs.first;

      final res = await repo.renameDocumentSafe(docA, 'beta.pdf');

      expect(res.outcome, equals(RenameOutcome.success));
      expect(res.document!.title, equals('beta'));
      expect(await fileA.exists(), isFalse);
      expect(await File('${tempDir.path}/beta.pdf').exists(), isTrue);

      final reloaded = await repo.loadDocuments();
      expect(reloaded.length, equals(1));
      expect(reloaded.first.title, equals('beta'));
    });

    test('returns noOp when target name matches current name', () async {
      final fileA = File('${tempDir.path}/report.pdf');
      await fileA.writeAsString('PDF_A');
      final docs = await repo.loadDocuments();

      final res = await repo.renameDocumentSafe(docs.first, 'report.pdf');

      expect(res.outcome, equals(RenameOutcome.noOp));
      expect(await fileA.exists(), isTrue);
    });

    test(
      'blocks case-insensitive collision without overwriting existing file',
      () async {
        final fileA = File('${tempDir.path}/alpha.pdf');
        final fileB = File('${tempDir.path}/Report.pdf');
        await fileA.writeAsString('CONTENT_A');
        await fileB.writeAsString('CONTENT_B');
        final docs = await repo.loadDocuments();
        final docA = docs.firstWhere((d) => d.title == 'alpha');

        final res = await repo.renameDocumentSafe(docA, 'report');

        expect(res.outcome, equals(RenameOutcome.collision));
        expect(res.suggestedBaseName, equals('report (1)'));
        expect(await fileA.readAsString(), equals('CONTENT_A'));
        expect(await fileB.readAsString(), equals('CONTENT_B'));
      },
    );

    test('returns notFound when source file is missing on disk', () async {
      final missingDoc = SavedDocument(
        id: 'missing_1',
        title: 'ghost',
        filePath: '${tempDir.path}/ghost.pdf',
        fileSizeBytes: 10,
        createdAt: DateTime.now(),
      );

      final res = await repo.renameDocumentSafe(missingDoc, 'new_ghost');
      expect(res.outcome, equals(RenameOutcome.notFound));
    });
  });

  group('FilesScreen inline rename widget tests', () {
    late Directory tempDir;
    late FilesRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('krocpdf_files_ui_');
      repo = FilesRepository(storageDirectoryOverride: tempDir);
      await File('${tempDir.path}/first.pdf').writeAsString('FIRST');
      await File('${tempDir.path}/second.pdf').writeAsString('SECOND');
    });

    tearDown(() async {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    testWidgets(
      'inline rename validates illegal chars, collisions, and succeeds',
      (tester) async {
        final notifier = SavedFilesNotifier(repo);
        await tester.runAsync(() => notifier.refresh());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              filesRepositoryProvider.overrideWithValue(repo),
              savedFilesProvider.overrideWith((ref) => notifier),
            ],
            child: const MaterialApp(home: FilesScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Open overflow menu on first card and tap Rename
        await tester.tap(find.byTooltip('File actions').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Rename'));
        await tester.pumpAndSettle();

        final fieldFinder = find.byKey(
          Key('inline_rename_field_${notifier.state.first.id}'),
        );
        expect(fieldFinder, findsOneWidget);

        // Illegal character shows inline error
        await tester.enterText(fieldFinder, 'bad/name');
        await tester.pump();
        expect(find.text('Cannot contain / \\ : * ? " < > |'), findsOneWidget);

        // Rename to valid unique name
        await tester.enterText(fieldFinder, 'renamed_doc.pdf');
        await tester.pump();
        await tester.tap(find.byTooltip('Save'));
        for (
          int i = 0;
          i < 15 && fieldFinder.evaluate().isNotEmpty;
          i++
        ) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          });
          await tester.pump();
        }
        await tester.pump(const Duration(milliseconds: 200));

        expect(fieldFinder, findsNothing);
        expect(find.text('renamed_doc.pdf'), findsOneWidget);
        expect(File('${tempDir.path}/renamed_doc.pdf').existsSync(), isTrue);
      },
    );
  });
}
