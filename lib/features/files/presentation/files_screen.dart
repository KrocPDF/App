import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:file_picker/file_picker.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/errors/app_error.dart';
import '../../../core/result/result.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/storage_permission_helper.dart';
import '../../../services/file_validation_service.dart';
import '../../tool_flow/presentation/document_editor_screen.dart';
import '../data/files_repository.dart';
import '../domain/saved_document.dart';
import 'pdf_viewer_screen.dart';

class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen({super.key});

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen>
    with WidgetsBindingObserver {
  bool _isSelectionMode = false;
  final Set<String> _selectedDocIds = <String>{};
  String? _renamingDocId;
  final TextEditingController _renameController = TextEditingController();
  final FocusNode _renameFocusNode = FocusNode();
  String? _renameError;
  String? _renameSuggestion;
  bool _isRenaming = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  FileFilterCategory _selectedCategory = FileFilterCategory.all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() {
      ref.read(savedFilesProvider.notifier).refresh();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _renameController.dispose();
    _renameFocusNode.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedCategory = FileFilterCategory.all;
    });
  }

  void _enterSelectionMode(SavedDocument doc) {
    if (_renamingDocId != null) {
      _cancelInlineRename();
    }
    setState(() {
      _isSelectionMode = true;
      _selectedDocIds.add(doc.id);
    });
  }

  void _toggleDocSelection(SavedDocument doc) {
    setState(() {
      if (_selectedDocIds.contains(doc.id)) {
        _selectedDocIds.remove(doc.id);
      } else {
        _selectedDocIds.add(doc.id);
      }
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _isSelectionMode = false;
      _selectedDocIds.clear();
    });
  }

  void _toggleSelectAll(List<SavedDocument> visibleDocs) {
    if (visibleDocs.isEmpty) return;
    final allSelected = visibleDocs.every(
      (d) => _selectedDocIds.contains(d.id),
    );
    setState(() {
      if (allSelected) {
        _selectedDocIds.removeAll(visibleDocs.map((d) => d.id));
      } else {
        _selectedDocIds.addAll(visibleDocs.map((d) => d.id));
      }
    });
  }

  Future<void> _handleBatchShare(List<SavedDocument> selectedDocs) async {
    if (selectedDocs.isEmpty) return;
    final existing = <SavedDocument>[];
    var hasMissing = false;
    for (final doc in selectedDocs) {
      if (await File(doc.filePath).exists()) {
        existing.add(doc);
      } else {
        hasMissing = true;
      }
    }

    if (hasMissing) {
      await ref.read(savedFilesProvider.notifier).checkExternalDeletions();
      if (mounted) {
        final existingIds = existing.map((d) => d.id).toSet();
        setState(() {
          _selectedDocIds.retainAll(existingIds);
        });
      }
    }

    if (existing.isEmpty) {
      if (mounted) {
        AppFeedback.info(
          context,
          'Selected files were deleted or moved from device storage.',
        );
      }
      return;
    }

    try {
      // ignore: deprecated_member_use
      await Share.shareXFiles([
        for (final doc in existing) XFile(doc.filePath),
      ]);
    } catch (e) {
      if (mounted) {
        AppFeedback.error(context, 'Failed to share selected files: $e');
      }
    }
  }

  Future<void> _handleBatchDelete(List<SavedDocument> selectedDocs) async {
    final count = selectedDocs.length;
    if (count == 0) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $count ${count == 1 ? 'File' : 'Files'}?'),
        content: Text(
          'Are you sure you want to delete $count selected ${count == 1 ? 'file' : 'files'}? This cannot be undone.',
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await ref.read(savedFilesProvider.notifier).deleteMany(selectedDocs);
      if (!mounted) return;
      _exitSelectionMode();
      AppFeedback.success(
        context,
        'Deleted $count ${count == 1 ? 'file' : 'files'}',
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(savedFilesProvider.notifier).checkExternalDeletions();
    }
  }

  Future<void> _handleView(SavedDocument doc) async {
    final file = File(doc.filePath);
    if (!await file.exists()) {
      _showFileNotFoundSnackBar();
      ref.read(savedFilesProvider.notifier).checkExternalDeletions();
      return;
    }
    if (doc.filePath.toLowerCase().endsWith('.pdf')) {
      if (mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) =>
                PdfViewerScreen(filePath: doc.filePath, title: doc.title),
          ),
        );
      }
    } else {
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.all(16),
            child: Stack(
              alignment: Alignment.topRight,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    color: Colors.black,
                    child: InteractiveViewer(
                      child: Image.file(file, fit: BoxFit.contain),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
          ),
        );
      }
    }
  }

  Future<void> _handleShare(SavedDocument doc) async {
    final file = File(doc.filePath);
    if (!await file.exists()) {
      _showFileNotFoundSnackBar();
      ref.read(savedFilesProvider.notifier).checkExternalDeletions();
      return;
    }
    // ignore: deprecated_member_use
    await Share.shareXFiles([XFile(doc.filePath)]);
  }

  Future<void> _handlePrint(SavedDocument doc) async {
    final file = File(doc.filePath);
    if (!await file.exists()) {
      _showFileNotFoundSnackBar();
      ref.read(savedFilesProvider.notifier).checkExternalDeletions();
      return;
    }
    try {
      final bytes = await file.readAsBytes();
      await Printing.layoutPdf(onLayout: (_) => bytes, name: doc.title);
    } catch (e) {
      if (mounted) {
        AppFeedback.error(context, 'Print failed: $e');
      }
    }
  }

  Future<void> _handleEdit(SavedDocument doc) async {
    final file = File(doc.filePath);
    if (!file.existsSync()) {
      _showFileNotFoundSnackBar();
      ref.read(savedFilesProvider.notifier).checkExternalDeletions();
      return;
    }

    // Case 1: Raw scan pages captured in app -> reopen in editor for re-cropping & filters
    if (doc.originalPagePaths.isNotEmpty) {
      ref
          .read(documentEditorProvider.notifier)
          .init(doc.originalPagePaths, title: doc.title);
      if (mounted) {
        context.push('/edit-document');
      }
      return;
    }

    // Case 2: Single image file -> preload into document editor for cropping, rotating & filters
    final lower = doc.filePath.toLowerCase();
    final isImage =
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.heic') ||
        lower.endsWith('.heif');

    if (isImage) {
      ref.read(documentEditorProvider.notifier).init([
        doc.filePath,
      ], title: doc.title);
      if (mounted) {
        context.push('/edit-document');
      }
      return;
    }

    // Case 3: Compiled PDF -> open tool action sheet (Compress, Split, Merge)
    if (mounted) {
      _showPdfEditActionSheet(doc);
    }
  }

  void _showPdfEditActionSheet(SavedDocument doc) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = theme.colorScheme.outline;

    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF262626)
                              : const Color(0xFFEEEEEE),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.picture_as_pdf, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              doc.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${doc.pageCount} ${doc.pageCount == 1 ? 'page' : 'pages'} • ${doc.formattedSize}',
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? Colors.white60 : Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                ),
                Divider(color: borderColor, height: 1),
                const SizedBox(height: 6),
                ListTile(
                  leading: const Icon(Icons.compress_outlined),
                  title: const Text('Compress PDF'),
                  subtitle: const Text(
                    'Reduce file size with compression settings',
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    final encoded = Uri.encodeComponent(doc.filePath);
                    context.push(
                      '/tool/compress_pdf/flow?initialFilePath=$encoded',
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.call_split_outlined),
                  title: const Text('Split PDF'),
                  subtitle: const Text(
                    'Extract or separate pages from this document',
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    final encoded = Uri.encodeComponent(doc.filePath);
                    context.push(
                      '/tool/split_pdf/flow?initialFilePath=$encoded',
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.call_merge_outlined),
                  title: const Text('Merge with Another PDF'),
                  subtitle: const Text(
                    'Combine this PDF with additional documents',
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    final encoded = Uri.encodeComponent(doc.filePath);
                    context.push(
                      '/tool/merge_pdf/flow?initialFilePath=$encoded',
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _startInlineRename(SavedDocument doc) {
    final ext = FilesRepository.extensionOf(doc.filePath);
    final baseName = FilesRepository.stripExtension(doc.title, ext);
    _renameController.text = baseName;
    _renameController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: baseName.length,
    );
    setState(() {
      _renamingDocId = doc.id;
      _renameError = null;
      _renameSuggestion = null;
      _isRenaming = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _renameFocusNode.requestFocus();
      }
    });
  }

  void _cancelInlineRename() {
    setState(() {
      _renamingDocId = null;
      _renameError = null;
      _renameSuggestion = null;
      _isRenaming = false;
    });
  }

  void _onRenameTextChanged(SavedDocument doc, String value) {
    final ext = FilesRepository.extensionOf(doc.filePath);
    final validation = FilesRepository.validateFileName(value, extension: ext);
    setState(() {
      _renameError = validation.isValid ? null : validation.errorMessage;
      _renameSuggestion = null;
    });
  }

  Future<void> _commitInlineRename(SavedDocument doc) async {
    if (_isRenaming) return;

    final ext = FilesRepository.extensionOf(doc.filePath);
    final validation = FilesRepository.validateFileName(
      _renameController.text,
      extension: ext,
    );
    if (!validation.isValid) {
      setState(() {
        _renameError = validation.errorMessage;
        _renameSuggestion = null;
      });
      return;
    }

    setState(() {
      _isRenaming = true;
      _renameError = null;
      _renameSuggestion = null;
    });

    final result = await ref
        .read(savedFilesProvider.notifier)
        .renameSafe(doc, _renameController.text);

    if (!mounted) return;

    switch (result.outcome) {
      case RenameOutcome.success:
        final updated = result.document!;
        setState(() {
          _renamingDocId = null;
          _renameError = null;
          _renameSuggestion = null;
          _isRenaming = false;
        });
        AppFeedback.success(context, 'Renamed to "${updated.title}$ext"');
        break;
      case RenameOutcome.noOp:
        _cancelInlineRename();
        break;
      case RenameOutcome.invalidName:
      case RenameOutcome.failed:
        setState(() {
          _isRenaming = false;
          _renameError = result.errorMessage;
        });
        break;
      case RenameOutcome.collision:
        setState(() {
          _isRenaming = false;
          _renameError = result.errorMessage;
          _renameSuggestion = result.suggestedBaseName;
        });
        break;
      case RenameOutcome.notFound:
        _cancelInlineRename();
        _showFileNotFoundSnackBar();
        break;
    }
  }

  Future<void> _handleRename(SavedDocument doc) async {
    _startInlineRename(doc);
  }

  Future<void> _handleDelete(SavedDocument doc) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete File?'),
        content: Text(
          'Are you sure you want to delete "${doc.title}.pdf"? This cannot be undone.',
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await ref.read(savedFilesProvider.notifier).delete(doc);
      if (mounted) {
        AppFeedback.success(context, 'Deleted "${doc.title}.pdf"');
      }
    }
  }

  Future<void> _handleImportFile() async {
    final hasPermission =
        await StoragePermissionHelper.ensureStoragePermission();
    if (!hasPermission) {
      if (mounted) {
        AppFeedback.error(
          context,
          'Storage permission is required to import files.',
        );
      }
      return;
    }

    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );

      if (picked == null || picked.path == null) {
        return;
      }

      final file = File(picked.path!);
      const validator = LocalFileValidationService();
      final validation = validator.validateFile(
        file,
        allowedExtensions: ['pdf'],
      );

      if (validation is Failure<bool, AppError>) {
        if (mounted) {
          AppFeedback.error(context, validation.error.message);
        }
        return;
      }

      final originalName = picked.name;
      final doc = await ref
          .read(savedFilesProvider.notifier)
          .addExternalFile(file, customTitle: originalName);

      if (mounted) {
        AppFeedback.success(
          context,
          'Imported "${doc.title}.pdf" successfully',
          actionLabel: 'View',
          onAction: () => _handleView(doc),
        );
      }
    } catch (e) {
      if (mounted) {
        AppFeedback.error(context, 'Failed to import file: $e');
      }
    }
  }

  void _showFileNotFoundSnackBar() {
    if (mounted) {
      AppFeedback.info(
        context,
        'File was deleted or moved from device storage.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = theme.colorScheme.outline;
    final files = ref.watch(savedFilesProvider);
    final filteredFiles = FilesRepository.filterDocuments(
      files,
      query: _searchQuery,
      category: _selectedCategory,
    );
    final validIds = files.map((d) => d.id).toSet();
    final activeSelectedIds = _selectedDocIds.intersection(validIds);
    final selectedDocs = files
        .where((d) => activeSelectedIds.contains(d.id))
        .toList();
    final inSelectionMode = _isSelectionMode && files.isNotEmpty;
    final allVisibleSelected =
        filteredFiles.isNotEmpty &&
        filteredFiles.every((d) => activeSelectedIds.contains(d.id));

    return PopScope(
      canPop: !inSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inSelectionMode) {
          _exitSelectionMode();
        }
      },
      child: Scaffold(
        appBar: inSelectionMode
            ? AppBar(
                leading: IconButton(
                  tooltip: 'Cancel selection',
                  icon: const Icon(Icons.close),
                  onPressed: _exitSelectionMode,
                ),
                title: Text('${selectedDocs.length} selected'),
                actions: [
                  IconButton(
                    tooltip: allVisibleSelected ? 'Deselect all' : 'Select all',
                    icon: Icon(
                      allVisibleSelected
                          ? Icons.deselect_outlined
                          : Icons.select_all,
                    ),
                    onPressed: filteredFiles.isEmpty
                        ? null
                        : () => _toggleSelectAll(filteredFiles),
                  ),
                  IconButton(
                    tooltip: 'Share selected',
                    icon: const Icon(Icons.share_outlined),
                    onPressed: selectedDocs.isEmpty
                        ? null
                        : () => _handleBatchShare(selectedDocs),
                  ),
                  IconButton(
                    tooltip: 'Delete selected',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: selectedDocs.isEmpty
                        ? null
                        : () => _handleBatchDelete(selectedDocs),
                  ),
                  const SizedBox(width: 8),
                ],
              )
            : AppBar(
                title: const Text('Files'),
                actions: [
                  IconButton(
                    tooltip: 'Refresh',
                    icon: const Icon(Icons.refresh_outlined),
                    onPressed: () =>
                        ref.read(savedFilesProvider.notifier).refresh(),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
        floatingActionButton: (files.isNotEmpty && !inSelectionMode)
            ? FloatingActionButton.extended(
                onPressed: _handleImportFile,
                icon: const Icon(Icons.add),
                label: const Text('Import PDF'),
              )
            : null,
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: files.isEmpty
                ? _buildEmptyState(context, isDark, borderColor)
                : Column(
                    children: [
                      _buildSearchAndFilters(context, isDark, borderColor),
                      Expanded(
                        child: filteredFiles.isEmpty
                            ? _buildNoMatchesState(context, isDark, borderColor)
                            : ListView.separated(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  8,
                                  16,
                                  88,
                                ),
                                itemCount: filteredFiles.length,
                                separatorBuilder: (context, index) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (context, index) {
                                  final doc = filteredFiles[index];
                                  return _buildFileCard(
                                    context,
                                    doc,
                                    isDark,
                                    borderColor,
                                    inSelectionMode: inSelectionMode,
                                    isSelected: activeSelectedIds.contains(
                                      doc.id,
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchAndFilters(
    BuildContext context,
    bool isDark,
    Color borderColor,
  ) {
    final activeBg = isDark ? Colors.white : Colors.black;
    final activeFg = isDark ? Colors.black : Colors.white;
    final inactiveBg = isDark
        ? const Color(0xFF141414)
        : const Color(0xFFF5F5F5);
    final inactiveFg = isDark ? Colors.white70 : Colors.black87;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _searchController,
            onChanged: (value) {
              setState(() {
                _searchQuery = value;
              });
            },
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search saved files...',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() {
                          _searchQuery = '';
                        });
                      },
                    )
                  : null,
              isDense: true,
              filled: true,
              fillColor: inactiveBg,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: borderColor, width: 1),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: borderColor, width: 1),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: activeBg, width: 1.4),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < FileFilterCategory.values.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(FileFilterCategory.values[i].label),
                    selected: _selectedCategory == FileFilterCategory.values[i],
                    showCheckmark: false,
                    onSelected: (_) {
                      setState(() {
                        _selectedCategory = FileFilterCategory.values[i];
                      });
                    },
                    selectedColor: activeBg,
                    backgroundColor: inactiveBg,
                    side: BorderSide(
                      color: _selectedCategory == FileFilterCategory.values[i]
                          ? activeBg
                          : borderColor,
                      width: 1,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _selectedCategory == FileFilterCategory.values[i]
                          ? activeFg
                          : inactiveFg,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoMatchesState(
    BuildContext context,
    bool isDark,
    Color borderColor,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                border: Border.all(color: borderColor, width: 1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.search_off_outlined, size: 32),
            ),
            const SizedBox(height: 16),
            const Text(
              'No Matching Files',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'No saved documents match your current search or filter.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: _clearFilters,
              icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
              label: const Text('Clear filters'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    bool isDark,
    Color borderColor,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                border: Border.all(color: borderColor, width: 1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.folder_open_outlined, size: 36),
            ),
            const SizedBox(height: 20),
            const Text(
              'No Saved Files Yet',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Documents you scan, import, or convert will appear here automatically on your device.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _handleImportFile,
              icon: const Icon(Icons.file_upload_outlined),
              label: const Text('Import from Device'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFileCard(
    BuildContext context,
    SavedDocument doc,
    bool isDark,
    Color borderColor, {
    bool inSelectionMode = false,
    bool isSelected = false,
  }) {
    final formattedDate =
        '${doc.createdAt.year}-${doc.createdAt.month.toString().padLeft(2, '0')}-${doc.createdAt.day.toString().padLeft(2, '0')} ${doc.createdAt.hour.toString().padLeft(2, '0')}:${doc.createdAt.minute.toString().padLeft(2, '0')}';
    final isRenamingThis = !inSelectionMode && _renamingDocId == doc.id;
    final ext = FilesRepository.extensionOf(doc.filePath);

    return Container(
      decoration: BoxDecoration(
        color: isSelected
            ? (isDark ? const Color(0xFF1C1C1C) : const Color(0xFFF3F3F3))
            : (isDark ? const Color(0xFF111111) : Colors.white),
        border: Border.all(
          color: isSelected
              ? (isDark ? Colors.white : Colors.black)
              : borderColor,
          width: isSelected ? 1.8 : 1,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isRenamingThis) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: Key('inline_rename_field_${doc.id}'),
                    controller: _renameController,
                    focusNode: _renameFocusNode,
                    autofocus: true,
                    enabled: !_isRenaming,
                    decoration: InputDecoration(
                      labelText: 'Rename file',
                      suffixText: ext,
                      errorText: _renameError,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (val) => _onRenameTextChanged(doc, val),
                    onSubmitted: (_) => _commitInlineRename(doc),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  key: Key('inline_rename_save_${doc.id}'),
                  tooltip: 'Save',
                  icon: _isRenaming
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check, size: 20),
                  onPressed:
                      (_isRenaming ||
                          _renameError != null ||
                          _renameController.text.trim().isEmpty)
                      ? null
                      : () => _commitInlineRename(doc),
                ),
                IconButton(
                  key: Key('inline_rename_cancel_${doc.id}'),
                  tooltip: 'Cancel',
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: _isRenaming ? null : _cancelInlineRename,
                ),
              ],
            ),
            if (_renameSuggestion != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: ActionChip(
                  key: Key('inline_rename_suggestion_${doc.id}'),
                  label: Text('Use "$_renameSuggestion$ext"'),
                  onPressed: _isRenaming
                      ? null
                      : () {
                          _renameController.text = _renameSuggestion!;
                          _commitInlineRename(doc);
                        },
                ),
              ),
          ] else
            Row(
              children: [
                if (inSelectionMode) ...[
                  Checkbox(
                    value: isSelected,
                    onChanged: (_) => _toggleDocSelection(doc),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: InkWell(
                    onTap: inSelectionMode
                        ? () => _toggleDocSelection(doc)
                        : () => _handleView(doc),
                    onLongPress: inSelectionMode
                        ? () => _toggleDocSelection(doc)
                        : () => _enterSelectionMode(doc),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          // File icon (PDF or Image)
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF1E1E1E)
                                  : const Color(0xFFF3F3F3),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color:
                                    doc.filePath.toLowerCase().endsWith('.pdf')
                                    ? const Color(
                                        0xFFFF9500,
                                      ).withValues(alpha: 0.4)
                                    : const Color(
                                        0xFF007AFF,
                                      ).withValues(alpha: 0.4),
                                width: 1,
                              ),
                            ),
                            child: Icon(
                              doc.filePath.toLowerCase().endsWith('.pdf')
                                  ? Icons.picture_as_pdf_outlined
                                  : Icons.image_outlined,
                              size: 20,
                              color: doc.filePath.toLowerCase().endsWith('.pdf')
                                  ? const Color(0xFFFF9500)
                                  : const Color(0xFF007AFF),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  doc.filePath.toLowerCase().endsWith('.pdf')
                                      ? (doc.title.toLowerCase().endsWith(
                                              '.pdf',
                                            )
                                            ? doc.title
                                            : '${doc.title}.pdf')
                                      : (doc.title.contains('.')
                                            ? doc.title
                                            : '${doc.title}${doc.filePath.substring(doc.filePath.lastIndexOf('.'))}'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  doc.filePath.toLowerCase().endsWith('.pdf')
                                      ? '${doc.formattedSize} • ${doc.pageCount} ${doc.pageCount == 1 ? 'page' : 'pages'} • $formattedDate'
                                      : '${doc.formattedSize} • ${doc.filePath.split('.').last.toUpperCase()} • $formattedDate',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: isDark
                                        ? Colors.white54
                                        : Colors.black54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Overflow popup menu for quick actions (hidden in selection mode)
                if (!inSelectionMode)
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert, size: 20),
                    tooltip: 'File actions',
                    onSelected: (action) {
                      switch (action) {
                        case 'view':
                          _handleView(doc);
                          break;
                        case 'share':
                          _handleShare(doc);
                          break;
                        case 'edit':
                          _handleEdit(doc);
                          break;
                        case 'print':
                          _handlePrint(doc);
                          break;
                        case 'rename':
                          _handleRename(doc);
                          break;
                        case 'delete':
                          _handleDelete(doc);
                          break;
                      }
                    },
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(
                        value: 'view',
                        child: _ActionRow(
                          icon: Icons.visibility_outlined,
                          text: 'View',
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'share',
                        child: _ActionRow(
                          icon: Icons.share_outlined,
                          text: 'Share',
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'edit',
                        child: _ActionRow(
                          icon: Icons.edit_outlined,
                          text: 'Edit',
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'print',
                        child: _ActionRow(
                          icon: Icons.print_outlined,
                          text: 'Print',
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'rename',
                        child: _ActionRow(
                          icon: Icons.drive_file_rename_outline,
                          text: 'Rename',
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: _ActionRow(
                          icon: Icons.delete_outline,
                          text: 'Delete',
                          isDestructive: true,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          if (!inSelectionMode) ...[
            const SizedBox(height: 8),
            const Divider(height: 1),
            const SizedBox(height: 6),
            // Direct action buttons row for fast 1-tap usage
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _QuickActionButton(
                  icon: Icons.visibility_outlined,
                  label: 'View',
                  onTap: () => _handleView(doc),
                ),
                _QuickActionButton(
                  icon: Icons.share_outlined,
                  label: 'Share',
                  onTap: () => _handleShare(doc),
                ),
                _QuickActionButton(
                  icon: Icons.edit_outlined,
                  label: 'Edit',
                  onTap: () => _handleEdit(doc),
                ),
                _QuickActionButton(
                  icon: Icons.print_outlined,
                  label: 'Print',
                  onTap: () => _handlePrint(doc),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool isDestructive;

  const _ActionRow({
    required this.icon,
    required this.text,
    this.isDestructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = isDestructive ? Colors.red.shade400 : null;
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Text(text, style: TextStyle(color: color)),
      ],
    );
  }
}

class _QuickActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _QuickActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
