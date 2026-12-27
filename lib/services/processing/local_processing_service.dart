import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as p;
import 'package:pdf/widgets.dart' as pw;

import '../../core/errors/app_error.dart';
import '../../core/result/result.dart';
import '../../features/files/data/files_repository.dart';
import '../../features/tool_flow/domain/scanned_document.dart';
import '../image_conversion_service.dart';
import '../pdf_compression_service.dart';
import '../pdf_merge_service.dart';
import '../pdf_split_service.dart';
import 'processing_service.dart';

class LocalProcessingService implements ProcessingService {
  const LocalProcessingService();

  @override
  Future<Result<ProcessingResult, AppError>> process(
    ProcessingRequest request,
  ) async {
    if (request.toolId == 'image_to_pdf' || request.toolId == 'scan_to_pdf') {
      try {
        final pages = request.filePaths.asMap().entries.map((e) {
          return ScannedPage(id: 'page_${e.key}', originalPath: e.value);
        }).toList();

        final baseName =
            (request.outputFileName != null &&
                request.outputFileName!.trim().isNotEmpty)
            ? request.outputFileName!.trim()
            : 'images_${DateTime.now().millisecondsSinceEpoch}';

        final outputPath = await compilePagesToPdf(
          pages: pages,
          outputFileName: baseName,
          applyExifOrientation: request.toolId == 'image_to_pdf',
        );

        return Success(
          ProcessingResult(
            outputFilePath: outputPath,
            message: 'PDF generated successfully.',
          ),
        );
      } catch (e) {
        return Failure(ProcessingFailed(reason: 'Failed to create PDF: $e'));
      }
    }

    if (request.toolId == 'image_convert') {
      try {
        if (request.filePaths.isEmpty) {
          return const Failure(
            ProcessingFailed(reason: 'No input image provided for conversion.'),
          );
        }
        final targetFormat = request.format ?? 'JPG';
        const converter = ImageConversionService();
        final result = await converter.convertImage(
          inputPath: request.filePaths.first,
          targetFormat: targetFormat,
        );
        return Success(
          ProcessingResult(
            outputFilePath: result.outputPath,
            message: 'Image converted to ${result.format} successfully.',
          ),
        );
      } catch (e) {
        return Failure(ProcessingFailed(reason: 'Failed to convert image: $e'));
      }
    }

    if (request.toolId == 'compress_pdf') {
      try {
        if (request.filePaths.isEmpty) {
          return const Failure(
            ProcessingFailed(reason: 'No input PDF provided for compression.'),
          );
        }
        const compressor = PdfCompressionService();
        final result = await compressor.compressPdf(
          inputPath: request.filePaths.first,
          quality: 65,
        );
        return Success(
          ProcessingResult(
            outputFilePath: result.outputPath,
            message:
                'PDF compressed successfully (${result.reductionPercentage.toStringAsFixed(1)}% reduction).',
          ),
        );
      } catch (e) {
        return Failure(ProcessingFailed(reason: 'Failed to compress PDF: $e'));
      }
    }

    if (request.toolId == 'merge_pdf') {
      try {
        if (request.filePaths.length != 2) {
          return const Failure(
            ProcessingFailed(
              reason: 'Merge PDF requires strictly 2 PDF files.',
            ),
          );
        }
        const merger = PdfMergeService();
        final result = await merger.mergePdfs(
          inputPaths: request.filePaths,
          passwords: request.passwords,
          outputFileName: request.outputFileName,
        );
        return Success(
          ProcessingResult(
            outputFilePath: result.outputPath,
            message:
                'Merged ${result.totalPageCount} pages into ${result.fileName}.',
          ),
        );
      } catch (e) {
        return Failure(ProcessingFailed(reason: 'Failed to merge PDFs: $e'));
      }
    }

    if (request.toolId == 'split_pdf') {
      try {
        if (request.filePaths.isEmpty) {
          return const Failure(
            ProcessingFailed(reason: 'No input PDF provided for splitting.'),
          );
        }
        final groups = request.splitGroups;
        if (groups == null || groups.isEmpty) {
          return const Failure(
            ProcessingFailed(reason: 'No split ranges or groups provided.'),
          );
        }
        const splitter = PdfSplitService();
        final password = request.passwords[request.filePaths.first];
        final result = await splitter.splitPdf(
          inputPath: request.filePaths.first,
          groups: groups,
          password: password,
        );
        return Success(
          ProcessingResult(
            outputFilePath: result.files.isNotEmpty
                ? result.files.first.outputPath
                : '',
            outputFilePaths: result.files.map((f) => f.outputPath).toList(),
            message: 'Successfully split into ${result.totalFiles} files.',
            splitResult: result,
          ),
        );
      } catch (e) {
        return Failure(ProcessingFailed(reason: 'Failed to split PDF: $e'));
      }
    }

    return const Failure(
      ProcessingFailed(reason: 'Unsupported tool operation.'),
    );
  }

  /// Compiles a list of ScannedPage objects into a single PDF document.
  /// Runs heavy operations inside Isolate.run() off the main thread.
  ///
  /// When [applyExifOrientation] is true (e.g. gallery-picked `image_to_pdf`),
  /// non-HEIC images with an EXIF orientation tag != 1 have their pixels rotated
  /// right-side-up before embedding into the PDF. Scanned pages keep this false.
  Future<String> compilePagesToPdf({
    required List<ScannedPage> pages,
    required String outputFileName,
    bool applyExifOrientation = false,
  }) async {
    // 1. Preprocess HEIC/HEIF files natively on main thread if encountered
    final rawDataList = <Map<String, dynamic>>[];
    for (final page in pages) {
      final path = page.activeFilePath;
      Uint8List? preloadedBytes;
      if (path.toLowerCase().endsWith('.heic') ||
          path.toLowerCase().endsWith('.heif')) {
        try {
          preloadedBytes = await FlutterImageCompress.compressWithFile(
            path,
            format: CompressFormat.jpeg,
            quality: 92,
          );
        } catch (_) {}
      }
      rawDataList.add({
        'path': path,
        'bytes': preloadedBytes,
        'rotation': page.rotationDegrees,
        'filter': page.filter.name,
        // HEIC/HEIF is already oriented natively by FlutterImageCompress above.
        'applyExif': applyExifOrientation && preloadedBytes == null,
      });
    }

    // 2. Offload raster transformations and PDF compilation to a dedicated background Isolate
    final pdfBytes = await Isolate.run(() => _isolateCompilePdf(rawDataList));

    // 3. Write output file to persistent KrocPDF_Documents directory
    final appDocsDir = await getApplicationDocumentsDirectory();
    final targetDir = Directory(
      '${appDocsDir.path}/${FilesRepository.documentsFolder}',
    );
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final sanitizedName = outputFileName.endsWith('.pdf')
        ? outputFileName
        : '$outputFileName.pdf';
    final outputFile = File('${targetDir.path}/$sanitizedName');
    await outputFile.writeAsBytes(pdfBytes);

    return outputFile.path;
  }
}

/// Normalizes image pixel orientation using EXIF metadata when present and != 1.
/// Returns [imageBytes] unchanged if no rotation/flip is needed.
@visibleForTesting
Uint8List bakeExifOrientationIfNeeded(Uint8List imageBytes) {
  final decoded = img.decodeImage(imageBytes);
  if (decoded == null) {
    return imageBytes;
  }
  final orientation = decoded.exif.imageIfd.orientation;
  if (!decoded.exif.imageIfd.hasOrientation ||
      orientation == null ||
      orientation == 1) {
    return imageBytes;
  }
  final baked = img.bakeOrientation(decoded);
  return Uint8List.fromList(img.encodeJpg(baked, quality: 90));
}

/// Top-level isolate worker for compiling PDF without freezing UI
Future<Uint8List> _isolateCompilePdf(
  List<Map<String, dynamic>> pageDataList,
) async {
  final pdfDocument = pw.Document();

  for (final data in pageDataList) {
    Uint8List? imageBytes = data['bytes'] as Uint8List?;
    final filePath = data['path'] as String;
    final rotation = data['rotation'] as int? ?? 0;
    final filterName = data['filter'] as String? ?? 'original';
    final applyExif = data['applyExif'] as bool? ?? false;

    if (imageBytes == null) {
      final file = File(filePath);
      if (file.existsSync()) {
        imageBytes = file.readAsBytesSync();
      } else {
        final placeholder = img.Image(width: 200, height: 200);
        img.fill(placeholder, color: img.ColorRgb8(240, 240, 240));
        imageBytes = Uint8List.fromList(img.encodeJpg(placeholder));
      }
    }

    // Apply EXIF orientation, manual rotation, or filter via package:image
    if (rotation != 0 || filterName != 'original') {
      final decoded = img.decodeImage(imageBytes);
      if (decoded != null) {
        img.Image transformed = decoded;
        if (applyExif &&
            transformed.exif.imageIfd.hasOrientation &&
            transformed.exif.imageIfd.orientation != null &&
            transformed.exif.imageIfd.orientation != 1) {
          transformed = img.bakeOrientation(transformed);
        }
        if (rotation != 0) {
          transformed = img.copyRotate(transformed, angle: rotation);
        }
        transformed = applyDocumentFilter(transformed, filterName);
        imageBytes = Uint8List.fromList(
          img.encodeJpg(transformed, quality: 90),
        );
      }
    } else if (applyExif) {
      imageBytes = bakeExifOrientationIfNeeded(imageBytes);
    }

    final memoryImage = pw.MemoryImage(imageBytes);
    pdfDocument.addPage(
      pw.Page(
        pageFormat: p.PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(16),
        build: (pw.Context context) {
          return pw.Center(
            child: pw.Image(memoryImage, fit: pw.BoxFit.contain),
          );
        },
      ),
    );
  }

  return await pdfDocument.save();
}

/// Applies the requested document filter preset to [input] off the UI thread.
img.Image applyDocumentFilter(img.Image input, String filterName) {
  switch (filterName) {
    case 'magicColor':
      return img.adjustColor(
        input,
        contrast: 1.35,
        saturation: 1.25,
        brightness: 1.05,
      );
    case 'grayscale':
      return img.grayscale(input);
    case 'blackAndWhite':
      final bw = img.grayscale(input);
      for (final pixel in bw) {
        final lum = pixel.r.toInt();
        final val = lum > 128 ? 255 : 0;
        pixel.r = val;
        pixel.g = val;
        pixel.b = val;
      }
      return bw;
    case 'original':
    default:
      return input;
  }
}
