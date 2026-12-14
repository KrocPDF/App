import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart' as rx;

/// Formats a set of 1-based [pages] into compact comma-separated range syntax
/// (e.g. `{1, 2, 3, 5, 8, 9}` -> `"1-3, 5, 8-9"`).
String formatPageRanges(Set<int> pages) {
  if (pages.isEmpty) return '';
  final sorted = pages.toList()..sort();
  final parts = <String>[];
  var rangeStart = sorted.first;
  var prev = sorted.first;

  for (var i = 1; i < sorted.length; i++) {
    final current = sorted[i];
    if (current == prev + 1) {
      prev = current;
    } else {
      parts.add(rangeStart == prev ? '$rangeStart' : '$rangeStart-$prev');
      rangeStart = current;
      prev = current;
    }
  }
  parts.add(rangeStart == prev ? '$rangeStart' : '$rangeStart-$prev');
  return parts.join(', ');
}

/// Parses comma-separated range tokens (`"1-3, 5"`) into 1-based page numbers
/// clamped to `[1, maxPages]`. Invalid or out-of-bounds tokens are ignored.
Set<int> parsePageRangeSelection(String input, int maxPages) {
  if (maxPages <= 0 || input.trim().isEmpty) return <int>{};
  final result = <int>{};
  for (final rawToken in input.split(',')) {
    final token = rawToken.trim();
    if (token.isEmpty) continue;
    if (token.contains('-')) {
      final bounds = token.split('-');
      if (bounds.length != 2) continue;
      final start = int.tryParse(bounds[0].trim());
      final end = int.tryParse(bounds[1].trim());
      if (start == null || end == null || start > end) continue;
      if (start < 1 || end > maxPages) continue;
      for (var p = start; p <= end; p++) {
        result.add(p);
      }
    } else {
      final page = int.tryParse(token);
      if (page != null && page >= 1 && page <= maxPages) {
        result.add(page);
      }
    }
  }
  return result;
}

/// Lazy-loading, LRU-cached PDF page thumbnail selector for Split PDF.
class PdfPageThumbnailGrid extends StatefulWidget {
  final String filePath;
  final int totalPages;
  final Set<int> selectedPages;
  final ValueChanged<int> onTogglePage;
  final VoidCallback? onClearSelection;
  final String? password;
  final int maxCacheEntries;
  final int largeDocumentThreshold;

  const PdfPageThumbnailGrid({
    super.key,
    required this.filePath,
    required this.totalPages,
    required this.selectedPages,
    required this.onTogglePage,
    this.onClearSelection,
    this.password,
    this.maxCacheEntries = 30,
    this.largeDocumentThreshold = 120,
  });

  @override
  State<PdfPageThumbnailGrid> createState() => _PdfPageThumbnailGridState();
}

class _PdfPageThumbnailGridState extends State<PdfPageThumbnailGrid> {
  static const int _maxConcurrentRenders = 2;
  static const double _targetThumbWidth = 150.0;

  final LinkedHashMap<int, Uint8List> _thumbnailCache =
      LinkedHashMap<int, Uint8List>();
  final Set<int> _inFlightPages = <int>{};
  final List<int> _renderQueue = <int>[];

  rx.PdfDocument? _pdfDoc;
  bool _docLoadFailed = false;
  bool _useChipsOnly = false;
  int _activeRenders = 0;

  @override
  void initState() {
    super.initState();
    _openDocument();
  }

  @override
  void didUpdateWidget(covariant PdfPageThumbnailGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath ||
        oldWidget.password != widget.password) {
      _closeDocument();
      _openDocument();
    }
  }

  @override
  void dispose() {
    _closeDocument();
    super.dispose();
  }

  void _closeDocument() {
    _renderQueue.clear();
    _inFlightPages.clear();
    _thumbnailCache.clear();
    _pdfDoc?.dispose();
    _pdfDoc = null;
  }

  Future<void> _openDocument() async {
    if (_useChipsOnly || widget.totalPages <= 0) return;
    try {
      final doc = await rx.PdfDocument.openFile(
        widget.filePath,
        passwordProvider: widget.password != null
            ? () => widget.password!
            : null,
      );
      if (!mounted) {
        doc.dispose();
        return;
      }
      setState(() {
        _pdfDoc = doc;
        _docLoadFailed = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _docLoadFailed = true;
        });
      }
    }
  }

  void _requestThumbnail(int pageNumber) {
    if (_useChipsOnly || _docLoadFailed || _pdfDoc == null) return;
    if (_thumbnailCache.containsKey(pageNumber)) {
      // Touch for LRU order
      final bytes = _thumbnailCache.remove(pageNumber)!;
      _thumbnailCache[pageNumber] = bytes;
      return;
    }
    if (_inFlightPages.contains(pageNumber) ||
        _renderQueue.contains(pageNumber)) {
      return;
    }
    _renderQueue.add(pageNumber);
    _drainRenderQueue();
  }

  void _drainRenderQueue() {
    while (_activeRenders < _maxConcurrentRenders && _renderQueue.isNotEmpty) {
      final pageNumber = _renderQueue.removeAt(0);
      if (_thumbnailCache.containsKey(pageNumber) ||
          _inFlightPages.contains(pageNumber)) {
        continue;
      }
      _inFlightPages.add(pageNumber);
      _activeRenders++;
      _renderPageThumbnail(pageNumber);
    }
  }

  Future<void> _renderPageThumbnail(int pageNumber) async {
    rx.PdfImage? rendered;
    try {
      final doc = _pdfDoc;
      if (doc == null || pageNumber < 1 || pageNumber > doc.pages.length) {
        return;
      }
      final page = doc.pages[pageNumber - 1];
      final aspect = page.width > 0 ? page.height / page.width : 1.414;
      final targetHeight = (_targetThumbWidth * aspect).clamp(60.0, 260.0);

      rendered = await page.render(
        fullWidth: _targetThumbWidth,
        fullHeight: targetHeight,
      );
      if (rendered == null || !mounted) return;

      final decoded = img.Image.fromBytes(
        width: rendered.width,
        height: rendered.height,
        bytes: rendered.pixels.buffer,
        order: img.ChannelOrder.bgra,
      );
      final jpgBytes = Uint8List.fromList(img.encodeJpg(decoded, quality: 70));

      if (!mounted) return;
      setState(() {
        if (_thumbnailCache.length >= widget.maxCacheEntries) {
          _thumbnailCache.remove(_thumbnailCache.keys.first);
        }
        _thumbnailCache[pageNumber] = jpgBytes;
      });
    } catch (_) {
      // Keep placeholder card on individual page render failure
    } finally {
      rendered?.dispose();
      _inFlightPages.remove(pageNumber);
      _activeRenders = (_activeRenders - 1).clamp(0, _maxConcurrentRenders);
      if (mounted) {
        _drainRenderQueue();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = theme.colorScheme.outline;
    final isLargeDoc = widget.totalPages > widget.largeDocumentThreshold;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Visual Page Selector (${widget.selectedPages.length} selected)',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.selectedPages.isNotEmpty &&
                    widget.onClearSelection != null)
                  TextButton(
                    onPressed: widget.onClearSelection,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Clear', style: TextStyle(fontSize: 12)),
                  ),
                const SizedBox(width: 4),
                ChoiceChip(
                  label: Text(
                    _useChipsOnly ? 'Thumbnails' : 'Page Chips',
                    style: const TextStyle(fontSize: 11),
                  ),
                  selected: _useChipsOnly,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    setState(() {
                      _useChipsOnly = !_useChipsOnly;
                      if (_useChipsOnly) {
                        _closeDocument();
                      } else {
                        _openDocument();
                      }
                    });
                  },
                ),
              ],
            ),
          ],
        ),
        if (isLargeDoc) ...[
          const SizedBox(height: 6),
          Text(
            'Large document (${widget.totalPages} pages) — thumbnails load as you scroll, or switch to Page Chips.',
            style: TextStyle(
              fontSize: 11,
              color: isDark ? Colors.white54 : Colors.black54,
            ),
          ),
        ],
        const SizedBox(height: 8),
        Container(
          height: 290,
          decoration: BoxDecoration(
            border: Border.all(color: borderColor, width: 1),
            borderRadius: BorderRadius.circular(8),
            color: isDark ? const Color(0xFF0E0E0E) : const Color(0xFFFAFAFA),
          ),
          child: _useChipsOnly
              ? _buildPageChipsView(isDark, borderColor)
              : _buildThumbnailGridView(isDark, borderColor),
        ),
      ],
    );
  }

  Widget _buildThumbnailGridView(bool isDark, Color borderColor) {
    final activeBorder = isDark ? Colors.white : Colors.black;
    final activeText = isDark ? Colors.black : Colors.white;

    return GridView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: widget.totalPages,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
        childAspectRatio: 0.72,
      ),
      itemBuilder: (context, index) {
        final pageNumber = index + 1;
        final isSelected = widget.selectedPages.contains(pageNumber);
        final cachedBytes = _thumbnailCache[pageNumber];
        if (cachedBytes == null && !_docLoadFailed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _requestThumbnail(pageNumber);
          });
        }

        return InkWell(
          key: Key('split_thumb_page_$pageNumber'),
          onTap: () => widget.onTogglePage(pageNumber),
          borderRadius: BorderRadius.circular(6),
          child: Container(
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF171717) : Colors.white,
              border: Border.all(
                color: isSelected ? activeBorder : borderColor,
                width: isSelected ? 2 : 1,
              ),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (cachedBytes != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Image.memory(
                      cachedBytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                  )
                else
                  Center(
                    child: Icon(
                      Icons.description_outlined,
                      size: 26,
                      color: isDark ? Colors.white24 : Colors.black26,
                    ),
                  ),
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? activeBorder
                          : (isDark
                                ? Colors.black.withValues(alpha: 0.75)
                                : Colors.white.withValues(alpha: 0.9)),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: isSelected ? activeBorder : borderColor,
                        width: 0.8,
                      ),
                    ),
                    child: Text(
                      '$pageNumber',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isSelected
                            ? activeText
                            : (isDark ? Colors.white : Colors.black),
                      ),
                    ),
                  ),
                ),
                if (isSelected)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: activeBorder,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.check, size: 13, color: activeText),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPageChipsView(bool isDark, Color borderColor) {
    final activeBg = isDark ? Colors.white : Colors.black;
    final activeFg = isDark ? Colors.black : Colors.white;

    return GridView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: widget.totalPages,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 5,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
        childAspectRatio: 1.5,
      ),
      itemBuilder: (context, index) {
        final pageNumber = index + 1;
        final isSelected = widget.selectedPages.contains(pageNumber);
        return InkWell(
          key: Key('split_chip_page_$pageNumber'),
          onTap: () => widget.onTogglePage(pageNumber),
          borderRadius: BorderRadius.circular(6),
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isSelected
                  ? activeBg
                  : (isDark ? const Color(0xFF171717) : Colors.white),
              border: Border.all(
                color: isSelected ? activeBg : borderColor,
                width: isSelected ? 1.5 : 1,
              ),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '$pageNumber',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isSelected
                    ? activeFg
                    : (isDark ? Colors.white : Colors.black),
              ),
            ),
          ),
        );
      },
    );
  }
}
