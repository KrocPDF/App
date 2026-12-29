import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../domain/saved_document.dart';

enum RenameOutcome { success, noOp, invalidName, collision, notFound, failed }

class RenameDocumentResult {
  final RenameOutcome outcome;
  final SavedDocument? document;
  final String? errorMessage;
  final String? suggestedBaseName;

  const RenameDocumentResult._({
    required this.outcome,
    this.document,
    this.errorMessage,
    this.suggestedBaseName,
  });

  factory RenameDocumentResult.success(SavedDocument doc) =>
      RenameDocumentResult._(outcome: RenameOutcome.success, document: doc);

  factory RenameDocumentResult.noOp(SavedDocument doc) =>
      RenameDocumentResult._(outcome: RenameOutcome.noOp, document: doc);

  factory RenameDocumentResult.invalidName(String message) =>
      RenameDocumentResult._(
        outcome: RenameOutcome.invalidName,
        errorMessage: message,
      );

  factory RenameDocumentResult.collision({
    required String message,
    required String suggestedBaseName,
  }) => RenameDocumentResult._(
    outcome: RenameOutcome.collision,
    errorMessage: message,
    suggestedBaseName: suggestedBaseName,
  );

  factory RenameDocumentResult.notFound() => const RenameDocumentResult._(
    outcome: RenameOutcome.notFound,
    errorMessage: 'Original file could not be found on disk.',
  );

  factory RenameDocumentResult.failed(String message) => RenameDocumentResult._(
    outcome: RenameOutcome.failed,
    errorMessage: message,
  );
}

class FileNameValidation {
  final bool isValid;
  final String? sanitizedBaseName;
  final String? errorMessage;

  const FileNameValidation({
    required this.isValid,
    this.sanitizedBaseName,
    this.errorMessage,
  });
}

/// Filter categories shown in [FilesScreen] for filtering saved documents.
enum FileFilterCategory {
  all('All'),
  merged('Merged'),
  compressed('Compressed'),
  scanned('Scanned'),
  converted('Converted');

  const FileFilterCategory(this.label);

  /// Display label rendered on the filter chip.
  final String label;
}

class FilesRepository {
  static const String documentsFolder = 'KrocPDF_Documents';
  static const String indexFileName = 'documents_index.json';
  static const int maxFileNameLength = 120;
  static final RegExp _illegalCharsPattern = RegExp(r'[\/\\:\*\?"<>|\x00]');

  /// Optional directory override for unit testing without path_provider channels.
  final Directory? storageDirectoryOverride;

  FilesRepository({this.storageDirectoryOverride});

  /// Extracts the extension (including leading dot, e.g. `.pdf`) from [filePath].
  static String extensionOf(String filePath) {
    final fileName = filePath
        .split(Platform.pathSeparator)
        .last
        .split('/')
        .last;
    final extIndex = fileName.lastIndexOf('.');
    return extIndex > 0 ? fileName.substring(extIndex) : '.pdf';
  }

  /// Strips a matching trailing extension (case-insensitive) from [rawTitle].
  static String stripExtension(String rawTitle, String ext) {
    var clean = rawTitle.trim();
    if (ext.isNotEmpty && clean.toLowerCase().endsWith(ext.toLowerCase())) {
      clean = clean.substring(0, clean.length - ext.length).trim();
    }
    return clean;
  }

  /// Validates [rawInput] as a safe base filename across Android/iOS filesystems.
  static FileNameValidation validateFileName(
    String rawInput, {
    String extension = '.pdf',
  }) {
    final clean = stripExtension(rawInput, extension);
    if (clean.isEmpty) {
      return const FileNameValidation(
        isValid: false,
        errorMessage: 'Filename cannot be empty.',
      );
    }
    if (_illegalCharsPattern.hasMatch(clean)) {
      return const FileNameValidation(
        isValid: false,
        errorMessage: 'Cannot contain / \\ : * ? " < > |',
      );
    }
    if (clean.startsWith('.') || clean.endsWith('.') || clean.contains('..')) {
      return const FileNameValidation(
        isValid: false,
        errorMessage: 'Cannot start/end with "." or contain "..".',
      );
    }
    if (clean.length > maxFileNameLength) {
      return const FileNameValidation(
        isValid: false,
        errorMessage: 'Max $maxFileNameLength characters allowed.',
      );
    }
    return FileNameValidation(isValid: true, sanitizedBaseName: clean);
  }

  Future<Directory> getStorageDirectory() async {
    final override = storageDirectoryOverride;
    if (override != null) {
      if (!await override.exists()) {
        await override.create(recursive: true);
      }
      return override;
    }
    final appDocsDir = await getApplicationDocumentsDirectory();
    final dir = Directory('${appDocsDir.path}/$documentsFolder');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Maps an explicit [SavedDocumentSource] to its [FileFilterCategory], or
  /// `null` when it belongs only under [FileFilterCategory.all].
  static FileFilterCategory? categoryForSource(SavedDocumentSource source) {
    switch (source) {
      case SavedDocumentSource.merge:
        return FileFilterCategory.merged;
      case SavedDocumentSource.compress:
        return FileFilterCategory.compressed;
      case SavedDocumentSource.scan:
        return FileFilterCategory.scanned;
      case SavedDocumentSource.convert:
        return FileFilterCategory.converted;
      case SavedDocumentSource.split:
      case SavedDocumentSource.importFile:
        return null;
    }
  }

  /// Resolves the effective [FileFilterCategory] for [doc], using its stored
  /// `sourceType` or falling back to filename-based inference for legacy/imported
  /// files.
  static FileFilterCategory? resolveDocumentCategory(SavedDocument doc) {
    final direct = categoryForSource(doc.sourceType);
    if (direct != null) return direct;
    if (doc.sourceType == SavedDocumentSource.importFile) {
      return categoryForSource(SavedDocument.inferSourceFromName(doc.title));
    }
    return null;
  }

  /// Filters [documents] by [query] (case-insensitive substring match against
  /// title and filename) and [category] using AND logic, without mutating [documents].
  static List<SavedDocument> filterDocuments(
    List<SavedDocument> documents, {
    String query = '',
    FileFilterCategory category = FileFilterCategory.all,
  }) {
    final normalizedQuery = query.trim().toLowerCase();
    return documents.where((doc) {
      if (category != FileFilterCategory.all &&
          resolveDocumentCategory(doc) != category) {
        return false;
      }
      if (normalizedQuery.isNotEmpty) {
        final titleMatch = doc.title.toLowerCase().contains(normalizedQuery);
        final fileName = doc.filePath
            .split(RegExp(r'[/\\]'))
            .last
            .toLowerCase();
        final fileNameMatch = fileName.contains(normalizedQuery);
        if (!titleMatch && !fileNameMatch) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  Future<File> _getIndexFile() async {
    final dir = await getStorageDirectory();
    return File('${dir.path}/$indexFileName');
  }

  Future<List<SavedDocument>> loadDocuments() async {
    final dir = await getStorageDirectory();
    final indexFile = await _getIndexFile();
    final Map<String, SavedDocument> indexedDocs = {};

    if (await indexFile.exists()) {
      try {
        final content = await indexFile.readAsString();
        final List<dynamic> list = jsonDecode(content) as List<dynamic>;
        for (final item in list) {
          final doc = SavedDocument.fromJson(item as Map<String, dynamic>);
          if (File(doc.filePath).existsSync()) {
            indexedDocs[doc.filePath] = doc;
          }
        }
      } catch (_) {
        // Fallback to directory scan on parse error
      }
    }

    // Discover any unindexed or externally placed files in the directory
    try {
      final entities = dir.listSync();
      for (final entity in entities) {
        if (entity is File && !entity.path.endsWith(indexFileName)) {
          if (!indexedDocs.containsKey(entity.path)) {
            final stat = entity.statSync();
            final name = entity.uri.pathSegments.last;
            final dotIdx = name.lastIndexOf('.');
            final baseName = dotIdx > 0 ? name.substring(0, dotIdx) : name;
            indexedDocs[entity.path] = SavedDocument(
              id: 'doc_${DateTime.now().microsecondsSinceEpoch}_${indexedDocs.length}',
              title: baseName,
              filePath: entity.path,
              fileSizeBytes: stat.size,
              createdAt: stat.modified,
              pageCount: 1,
              sourceType: SavedDocument.inferSourceFromName(baseName),
            );
          }
        }
      }
    } catch (_) {}

    final result = indexedDocs.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    // Save cleaned index back
    await _saveIndex(result);
    return result;
  }

  Future<void> _saveIndex(List<SavedDocument> documents) async {
    try {
      final indexFile = await _getIndexFile();
      final jsonList = documents.map((e) => e.toJson()).toList();
      await indexFile.writeAsString(jsonEncode(jsonList));
    } catch (_) {}
  }

  Future<SavedDocument> addDocument({
    required String title,
    required String sourceFilePath,
    required int pageCount,
    SavedDocumentSource sourceType = SavedDocumentSource.scan,
    List<String> originalPages = const [],
  }) async {
    final dir = await getStorageDirectory();
    var cleanTitle = title.trim();
    if (cleanTitle.isEmpty) cleanTitle = 'Document';

    var destinationPath = '${dir.path}/$cleanTitle.pdf';
    var counter = 1;
    while (File(destinationPath).existsSync()) {
      destinationPath = '${dir.path}/${cleanTitle}_$counter.pdf';
      counter++;
    }

    final sourceFile = File(sourceFilePath);
    File finalFile;
    if (sourceFile.path != destinationPath) {
      finalFile = await sourceFile.copy(destinationPath);
    } else {
      finalFile = sourceFile;
    }

    final stat = await finalFile.stat();
    final newDoc = SavedDocument(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}',
      title: destinationPath
          .split(Platform.pathSeparator)
          .last
          .replaceAll('.pdf', ''),
      filePath: finalFile.path,
      fileSizeBytes: stat.size,
      createdAt: DateTime.now(),
      pageCount: pageCount,
      sourceType: sourceType,
      originalPagePaths: originalPages,
    );

    final currentDocs = await loadDocuments();
    final updatedList = [newDoc, ...currentDocs];
    await _saveIndex(updatedList);
    return newDoc;
  }

  Future<SavedDocument> addExternalFile(
    File externalFile, {
    String? customTitle,
    SavedDocumentSource sourceType = SavedDocumentSource.importFile,
  }) async {
    final dir = await getStorageDirectory();

    final extIndex = externalFile.path.lastIndexOf('.');
    final ext = extIndex != -1 ? externalFile.path.substring(extIndex) : '.pdf';

    // Derive base title from customTitle or the external file's name
    String baseTitle;
    if (customTitle != null && customTitle.trim().isNotEmpty) {
      baseTitle = customTitle.trim();
    } else {
      final name = externalFile.uri.pathSegments.isNotEmpty
          ? externalFile.uri.pathSegments.last
          : 'Imported_File';
      baseTitle = name;
    }
    // Remove extension if present at end for clean title
    if (baseTitle.toLowerCase().endsWith(ext.toLowerCase())) {
      baseTitle = baseTitle.substring(0, baseTitle.length - ext.length);
    }
    if (baseTitle.isEmpty) {
      baseTitle = 'Imported_File';
    }

    // Duplicate-name handling
    var destinationPath = '${dir.path}/$baseTitle$ext';
    var counter = 1;
    while (File(destinationPath).existsSync()) {
      destinationPath = '${dir.path}/${baseTitle}_$counter$ext';
      counter++;
    }

    // Copy imported file into KrocPDF_Documents
    final copiedFile = await externalFile.copy(destinationPath);
    final stat = await copiedFile.stat();

    int pageCount = 1;
    if (copiedFile.path.toLowerCase().endsWith('.pdf')) {
      try {
        final bytes = await copiedFile.readAsBytes();
        final pdfDoc = PdfDocument(inputBytes: bytes);
        pageCount = pdfDoc.pages.count;
        pdfDoc.dispose();
      } catch (_) {
        pageCount = 1;
      }
    }

    final finalFileName = destinationPath.split(Platform.pathSeparator).last;
    final dotIndex = finalFileName.lastIndexOf('.');
    final finalTitle = dotIndex > 0
        ? finalFileName.substring(0, dotIndex)
        : finalFileName;

    final newDoc = SavedDocument(
      id: 'doc_${DateTime.now().microsecondsSinceEpoch}',
      title: finalTitle,
      filePath: copiedFile.path,
      fileSizeBytes: stat.size,
      createdAt: DateTime.now(),
      pageCount: pageCount,
      sourceType: sourceType,
    );

    final currentDocs = await loadDocuments();
    final updatedList = [newDoc, ...currentDocs];
    await _saveIndex(updatedList);
    return newDoc;
  }

  Future<SavedDocument?> renameDocument(
    SavedDocument doc,
    String newTitle,
  ) async {
    final res = await renameDocumentSafe(doc, newTitle);
    return res.document;
  }

  /// Safely renames [doc] to [newTitle] with strict validation, case-insensitive
  /// collision detection, atomic disk rename, and index synchronization.
  Future<RenameDocumentResult> renameDocumentSafe(
    SavedDocument doc,
    String newTitle,
  ) async {
    final ext = extensionOf(doc.filePath);
    final validation = validateFileName(newTitle, extension: ext);
    if (!validation.isValid || validation.sanitizedBaseName == null) {
      return RenameDocumentResult.invalidName(
        validation.errorMessage ?? 'Invalid filename.',
      );
    }

    final cleanTitle = validation.sanitizedBaseName!;
    final currentBaseTitle = stripExtension(doc.title, ext);
    if (cleanTitle == currentBaseTitle) {
      return RenameDocumentResult.noOp(doc);
    }

    final dir = await getStorageDirectory();
    final targetFileName = '$cleanTitle$ext';
    final newPath = '${dir.path}/$targetFileName';

    final oldFile = File(doc.filePath);
    if (!await oldFile.exists()) {
      return RenameDocumentResult.notFound();
    }

    // Check case-insensitive collision against all other files in storage.
    final existingNamesLower = <String>{};
    SavedDocument? collidingDoc;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final name = entity.uri.pathSegments.isNotEmpty
              ? entity.uri.pathSegments.last
              : entity.path.split(Platform.pathSeparator).last;
          if (name == indexFileName) continue;
          existingNamesLower.add(name.toLowerCase());
          if (entity.path != doc.filePath &&
              name.toLowerCase() == targetFileName.toLowerCase()) {
            collidingDoc = doc;
          }
        }
      }
    } catch (_) {}

    if (collidingDoc != null) {
      var counter = 1;
      var candidateBase = '$cleanTitle ($counter)';
      while (existingNamesLower.contains('$candidateBase$ext'.toLowerCase())) {
        counter++;
        candidateBase = '$cleanTitle ($counter)';
      }
      return RenameDocumentResult.collision(
        message: 'A file named "$targetFileName" already exists.',
        suggestedBaseName: candidateBase,
      );
    }

    try {
      final renamedFile = await oldFile.rename(newPath);
      final updatedDoc = doc.copyWith(
        title: cleanTitle,
        filePath: renamedFile.path,
      );

      final currentDocs = await loadDocuments();
      final index = currentDocs.indexWhere((e) => e.id == doc.id);
      if (index != -1) {
        currentDocs[index] = updatedDoc;
        await _saveIndex(currentDocs);
      }
      return RenameDocumentResult.success(updatedDoc);
    } on FileSystemException catch (e) {
      return RenameDocumentResult.failed('Could not rename file: ${e.message}');
    } catch (e) {
      return RenameDocumentResult.failed('Could not rename file: $e');
    }
  }

  Future<void> deleteDocument(SavedDocument doc) async {
    try {
      final file = File(doc.filePath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}

    final currentDocs = await loadDocuments();
    currentDocs.removeWhere((e) => e.id == doc.id);
    await _saveIndex(currentDocs);
  }
}

class SavedFilesNotifier extends StateNotifier<List<SavedDocument>> {
  final FilesRepository _repository;

  SavedFilesNotifier(this._repository) : super(const []) {
    refresh();
  }

  Future<void> refresh() async {
    final docs = await _repository.loadDocuments();
    state = docs;
  }

  Future<SavedDocument> registerSavedPdf({
    required String title,
    required String tempPdfPath,
    required int pageCount,
    SavedDocumentSource sourceType = SavedDocumentSource.scan,
    List<String> originalPages = const [],
  }) async {
    final doc = await _repository.addDocument(
      title: title,
      sourceFilePath: tempPdfPath,
      pageCount: pageCount,
      sourceType: sourceType,
      originalPages: originalPages,
    );
    state = [doc, ...state.where((e) => e.id != doc.id)];
    return doc;
  }

  Future<SavedDocument> addExternalFile(
    File externalFile, {
    String? customTitle,
    SavedDocumentSource sourceType = SavedDocumentSource.importFile,
  }) async {
    final doc = await _repository.addExternalFile(
      externalFile,
      customTitle: customTitle,
      sourceType: sourceType,
    );
    state = [doc, ...state.where((e) => e.id != doc.id)];
    return doc;
  }

  Future<void> rename(SavedDocument doc, String newTitle) async {
    await renameSafe(doc, newTitle);
  }

  Future<RenameDocumentResult> renameSafe(
    SavedDocument doc,
    String newTitle,
  ) async {
    final res = await _repository.renameDocumentSafe(doc, newTitle);
    if (res.outcome == RenameOutcome.success && res.document != null) {
      state = [
        for (final item in state)
          if (item.id == doc.id) res.document! else item,
      ];
    } else if (res.outcome == RenameOutcome.notFound) {
      await checkExternalDeletions();
    }
    return res;
  }

  Future<void> delete(SavedDocument doc) async {
    await _repository.deleteDocument(doc);
    state = state.where((e) => e.id != doc.id).toList();
  }

  /// Deletes multiple [docs] from disk and removes them from the in-app index.
  Future<void> deleteMany(List<SavedDocument> docs) async {
    if (docs.isEmpty) return;
    final deletedIds = <String>{};
    for (final doc in docs) {
      await _repository.deleteDocument(doc);
      deletedIds.add(doc.id);
    }
    state = state.where((e) => !deletedIds.contains(e.id)).toList();
  }

  Future<void> checkExternalDeletions() async {
    final beforeCount = state.length;
    final valid = state.where((doc) => doc.exists).toList();
    if (valid.length != beforeCount) {
      state = valid;
      await _repository.loadDocuments();
    }
  }
}

final filesRepositoryProvider = Provider<FilesRepository>((ref) {
  return FilesRepository();
});

final savedFilesProvider =
    StateNotifierProvider<SavedFilesNotifier, List<SavedDocument>>((ref) {
      final repo = ref.watch(filesRepositoryProvider);
      return SavedFilesNotifier(repo);
    });
