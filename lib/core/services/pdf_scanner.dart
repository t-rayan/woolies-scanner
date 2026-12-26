import 'dart:typed_data';

import 'package:printing/printing.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

class ExtractedPlanogramPages {
  final int? fgePageIndex;
  final int? ogePageIndex;
  final Uint8List? fgePngBytes;
  final Uint8List? ogePngBytes;

  const ExtractedPlanogramPages({
    required this.fgePageIndex,
    required this.ogePageIndex,
    required this.fgePngBytes,
    required this.ogePngBytes,
  });

  bool get hasAnySheet => fgePngBytes != null || ogePngBytes != null;
}

enum PdfExtractStage {
  searchingPages,
  foundFge,
  foundOge,
  rasterizingFge,
  rasterizingOge,
  done,
}

class PdfExtractProgress {
  final PdfExtractStage stage;
  final int currentPage;
  final int totalPages;
  final int? fgePageIndex;
  final int? ogePageIndex;
  final String message;

  const PdfExtractProgress({
    required this.stage,
    required this.currentPage,
    required this.totalPages,
    required this.message,
    this.fgePageIndex,
    this.ogePageIndex,
  });

  double? get fraction =>
      totalPages > 0 ? (currentPage / totalPages).clamp(0.0, 1.0) : null;
}

class PdfPageExtractor {
  static const String _frontHeader = 'FRONT GONDOLA ENDS';
  static const String _backHeader = 'BACK GONDOLA ENDS';

  Future<ExtractedPlanogramPages> extractGondolaSheetsAsPng(
    Uint8List pdfBytes, {
    double dpi = 180,
    void Function(PdfExtractProgress progress)? onProgress,
  }) async {
    final PdfDocument document = PdfDocument(inputBytes: pdfBytes);
    final PdfTextExtractor extractor = PdfTextExtractor(document);

    final int totalPages = document.pages.count;
    int? fgeIndex;
    int? ogeIndex;

    try {
      for (int i = 0; i < totalPages; i++) {
        onProgress?.call(
          PdfExtractProgress(
            stage: PdfExtractStage.searchingPages,
            currentPage: i + 1,
            totalPages: totalPages,
            fgePageIndex: fgeIndex,
            ogePageIndex: ogeIndex,
            message: 'Searching PDF pages (${i + 1}/$totalPages)...',
          ),
        );

        await Future<void>.delayed(Duration.zero);

        final String text = extractor
            .extractText(startPageIndex: i, endPageIndex: i)
            .toUpperCase()
            .replaceAll(RegExp(r'\s+'), ' ');

        if (fgeIndex == null && text.contains(_frontHeader)) {
          fgeIndex = i;
          onProgress?.call(
            PdfExtractProgress(
              stage: PdfExtractStage.foundFge,
              currentPage: i + 1,
              totalPages: totalPages,
              fgePageIndex: fgeIndex,
              ogePageIndex: ogeIndex,
              message: 'Found FRONT GONDOLA ENDS on page ${i + 1}',
            ),
          );
        }

        if (ogeIndex == null && text.contains(_backHeader)) {
          ogeIndex = i;
          onProgress?.call(
            PdfExtractProgress(
              stage: PdfExtractStage.foundOge,
              currentPage: i + 1,
              totalPages: totalPages,
              fgePageIndex: fgeIndex,
              ogePageIndex: ogeIndex,
              message: 'Found BACK GONDOLA ENDS on page ${i + 1}',
            ),
          );
        }

        if (fgeIndex != null && ogeIndex != null) {
          break;
        }
      }
    } finally {
      document.dispose();
    }

    Uint8List? fgePng;
    if (fgeIndex != null) {
      onProgress?.call(
        PdfExtractProgress(
          stage: PdfExtractStage.rasterizingFge,
          currentPage: fgeIndex + 1,
          totalPages: totalPages,
          fgePageIndex: fgeIndex,
          ogePageIndex: ogeIndex,
          message: 'Rendering FGE (page ${fgeIndex + 1}) to PNG...',
        ),
      );
      fgePng =
          await _rasterizeSinglePage(pdfBytes, pageIndex: fgeIndex, dpi: dpi);
    }

    Uint8List? ogePng;
    if (ogeIndex != null) {
      onProgress?.call(
        PdfExtractProgress(
          stage: PdfExtractStage.rasterizingOge,
          currentPage: ogeIndex + 1,
          totalPages: totalPages,
          fgePageIndex: fgeIndex,
          ogePageIndex: ogeIndex,
          message: 'Rendering OGE (page ${ogeIndex + 1}) to PNG...',
        ),
      );
      ogePng =
          await _rasterizeSinglePage(pdfBytes, pageIndex: ogeIndex, dpi: dpi);
    }

    onProgress?.call(
      PdfExtractProgress(
        stage: PdfExtractStage.done,
        currentPage: totalPages,
        totalPages: totalPages,
        fgePageIndex: fgeIndex,
        ogePageIndex: ogeIndex,
        message: 'Extraction complete.',
      ),
    );

    return ExtractedPlanogramPages(
      fgePageIndex: fgeIndex,
      ogePageIndex: ogeIndex,
      fgePngBytes: fgePng,
      ogePngBytes: ogePng,
    );
  }

  Future<Uint8List?> _rasterizeSinglePage(
    Uint8List pdfBytes, {
    required int pageIndex,
    required double dpi,
  }) async {
    await for (final PdfRaster page in Printing.raster(
      pdfBytes,
      pages: [pageIndex],
      dpi: dpi,
    )) {
      return page.toPng();
    }
    return null;
  }
}
