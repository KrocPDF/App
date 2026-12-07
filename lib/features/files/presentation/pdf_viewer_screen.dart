import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

/// Validates a user-entered page number string against [pageCount].
/// Returns the 1-based page number if valid, or `null` if invalid/out of range.
int? parseValidPdfPageNumber(String rawInput, int pageCount) {
  if (pageCount <= 0) {
    return null;
  }
  final parsed = int.tryParse(rawInput.trim());
  if (parsed == null || parsed < 1 || parsed > pageCount) {
    return null;
  }
  return parsed;
}

class PdfViewerScreen extends StatefulWidget {
  final String filePath;
  final String title;

  const PdfViewerScreen({
    super.key,
    required this.filePath,
    required this.title,
  });

  @override
  State<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<PdfViewerScreen> {
  late final PdfViewerController _pdfController;
  int _pageCount = 0;
  int _currentPage = 1;
  int? _scrubPage;
  bool _isFullScreen = false;

  @override
  void initState() {
    super.initState();
    _pdfController = PdfViewerController();
  }

  @override
  void dispose() {
    if (_isFullScreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  void _toggleFullScreen() {
    final next = !_isFullScreen;
    setState(() {
      _isFullScreen = next;
    });
    SystemChrome.setEnabledSystemUIMode(
      next ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  void _jumpToPage(int pageNumber) {
    if (_pageCount <= 0) {
      return;
    }
    final clamped = pageNumber.clamp(1, _pageCount);
    setState(() {
      _currentPage = clamped;
      _scrubPage = null;
    });
    if (_pdfController.isReady) {
      _pdfController.goToPage(
        pageNumber: clamped,
        duration: const Duration(milliseconds: 150),
      );
    }
  }

  Future<void> _showJumpToPageDialog() async {
    if (_pageCount <= 0) {
      return;
    }
    final controller = TextEditingController(text: '$_currentPage');
    String? errorText;

    final targetPage = await showDialog<int>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            void submit() {
              final parsed = parseValidPdfPageNumber(
                controller.text,
                _pageCount,
              );
              if (parsed == null) {
                setDialogState(() {
                  errorText = 'Enter a page between 1 and $_pageCount';
                });
                return;
              }
              Navigator.of(ctx).pop(parsed);
            }

            return AlertDialog(
              title: const Text('Jump to Page'),
              content: TextField(
                key: const Key('pdf_page_jump_input'),
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Page number (1–$_pageCount)',
                  errorText: errorText,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) {
                  if (errorText != null) {
                    setDialogState(() => errorText = null);
                  }
                },
                onSubmitted: (_) => submit(),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  key: const Key('pdf_page_jump_confirm'),
                  onPressed: submit,
                  child: const Text('Go'),
                ),
              ],
            );
          },
        );
      },
    );

    Future.delayed(const Duration(milliseconds: 300), controller.dispose);
    if (targetPage != null && mounted) {
      _jumpToPage(targetPage);
    }
  }

  Future<void> _handleShare() async {
    final file = File(widget.filePath);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('File not found.')));
      }
      return;
    }
    // ignore: deprecated_member_use
    await Share.shareXFiles([XFile(widget.filePath)]);
  }

  Future<void> _handlePrint() async {
    final file = File(widget.filePath);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('File not found.')));
      }
      return;
    }
    try {
      final bytes = await file.readAsBytes();
      await Printing.layoutPdf(onLayout: (_) => bytes, name: widget.title);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Print failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = theme.colorScheme.outline;
    final file = File(widget.filePath);

    final displayTitle = widget.title.endsWith('.pdf')
        ? widget.title
        : '${widget.title}.pdf';

    if (!file.existsSync()) {
      return Scaffold(
        appBar: AppBar(title: Text(displayTitle)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.error_outline,
                  size: 48,
                  color: Colors.redAccent,
                ),
                const SizedBox(height: 16),
                const Text(
                  'File Not Found',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  'The document at "${widget.filePath}" could not be located on device storage.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 20),
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Go Back'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final activePage = (_scrubPage ?? _currentPage).clamp(
      1,
      _pageCount > 0 ? _pageCount : 1,
    );

    return Scaffold(
      appBar: _isFullScreen
          ? null
          : AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_pageCount > 0)
                    InkWell(
                      key: const Key('pdf_page_jump_trigger'),
                      onTap: _showJumpToPageDialog,
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Page $activePage of $_pageCount',
                              style: TextStyle(
                                fontSize: 11,
                                color: isDark ? Colors.white60 : Colors.black54,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.unfold_more,
                              size: 12,
                              color: isDark ? Colors.white54 : Colors.black45,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              actions: [
                IconButton(
                  key: const Key('pdf_fullscreen_button'),
                  tooltip: 'Full screen',
                  icon: const Icon(Icons.fullscreen_outlined, size: 22),
                  onPressed: _toggleFullScreen,
                ),
                IconButton(
                  tooltip: 'Share',
                  icon: const Icon(Icons.share_outlined, size: 20),
                  onPressed: _handleShare,
                ),
                IconButton(
                  tooltip: 'Print',
                  icon: const Icon(Icons.print_outlined, size: 20),
                  onPressed: _handlePrint,
                ),
                const SizedBox(width: 4),
              ],
            ),
      body: Column(
        children: [
          if (!_isFullScreen && _pageCount > 1)
            Container(
              key: const Key('pdf_page_slider_bar'),
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: theme.scaffoldBackgroundColor,
                border: Border(
                  bottom: BorderSide(color: borderColor, width: 1),
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Previous page',
                    icon: const Icon(Icons.chevron_left, size: 22),
                    onPressed: activePage > 1
                        ? () => _jumpToPage(activePage - 1)
                        : null,
                  ),
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 2.5,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 7,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 14,
                          ),
                          activeTrackColor: isDark
                              ? Colors.white
                              : Colors.black,
                          inactiveTrackColor: borderColor,
                          thumbColor: isDark ? Colors.white : Colors.black,
                        ),
                        child: Slider(
                          key: const Key('pdf_page_slider'),
                          min: 1,
                          max: _pageCount.toDouble(),
                          divisions: _pageCount > 1 ? _pageCount - 1 : null,
                          value: activePage.toDouble(),
                          onChanged: (value) {
                            setState(() {
                              _scrubPage = value.round();
                            });
                          },
                          onChangeEnd: (value) {
                            _jumpToPage(value.round());
                          },
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next page',
                    icon: const Icon(Icons.chevron_right, size: 22),
                    onPressed: activePage < _pageCount
                        ? () => _jumpToPage(activePage + 1)
                        : null,
                  ),
                  InkWell(
                    key: const Key('pdf_bottom_page_pill'),
                    onTap: _showJumpToPageDialog,
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: borderColor, width: 1),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$activePage / $_pageCount',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                PdfViewer.file(
                  widget.filePath,
                  controller: _pdfController,
                  params: PdfViewerParams(
                    backgroundColor: isDark
                        ? const Color(0xFF121212)
                        : const Color(0xFFEBEBEB),
                    loadingBannerBuilder:
                        (context, bytesDownloaded, totalBytes) => Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              CircularProgressIndicator(
                                color: isDark ? Colors.white : Colors.black,
                                strokeWidth: 2.5,
                              ),
                              const SizedBox(height: 16),
                              const Text(
                                'Loading document...',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                    errorBannerBuilder:
                        (context, error, stackTrace, documentRef) => Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24.0),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.broken_image_outlined,
                                  size: 44,
                                  color: Colors.redAccent,
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  'Failed to render PDF',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '$error',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    onViewerReady: (document, controller) {
                      if (mounted) {
                        setState(() {
                          _pageCount = document.pages.length;
                        });
                      }
                    },
                    onPageChanged: (pageNumber) {
                      if (mounted && pageNumber != null && _scrubPage == null) {
                        setState(() {
                          _currentPage = pageNumber;
                        });
                      }
                    },
                  ),
                ),
                if (_isFullScreen)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: SafeArea(
                      child: Material(
                        color: (isDark ? Colors.black : Colors.white)
                            .withValues(alpha: 0.88),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: BorderSide(color: borderColor, width: 1),
                        ),
                        child: InkWell(
                          key: const Key('pdf_exit_fullscreen_button'),
                          borderRadius: BorderRadius.circular(20),
                          onTap: _toggleFullScreen,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.fullscreen_exit,
                                  size: 18,
                                  color: isDark ? Colors.white : Colors.black,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Exit',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isDark ? Colors.white : Colors.black,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
