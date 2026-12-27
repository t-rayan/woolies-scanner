import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_colors.dart';
import '../../core/services/pdf_scanner.dart';
import '../../widgets/cage_fab_button.dart';
import '../../widgets/search_fab_button.dart';
import '../products/product_database_provider.dart';
import '../products/product_provider.dart';
import '../../core/services/gemini_scanner_provider.dart';
import './pdf_scanner_screen.dart';

class ScannerScreen extends ConsumerStatefulWidget {
  const ScannerScreen({super.key});

  @override
  ConsumerState<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends ConsumerState<ScannerScreen> {
  final PdfPageExtractor _pdfExtractor = PdfPageExtractor();

  bool _isProcessing = false;
  double? _progressFraction;
  String? _statusMessage;
  String? _foundSummary;
  String? _errorMessage;
  final List<String> _progressLog = [];

  void _resetProgress(String initialMessage) {
    _progressFraction = null;
    _foundSummary = null;
    _progressLog.clear();
    _statusMessage = initialMessage;
    _errorMessage = null;
  }

  void _appendLog(String line) {
    if (_progressLog.isEmpty || _progressLog.last != line) {
      _progressLog.add(line);
      if (_progressLog.length > 5) {
        _progressLog.removeAt(0);
      }
    }
  }

  Future<void> _refreshAndFinish(String successMessage) async {
    ref.invalidate(planogramDatesProvider);
    ref.invalidate(totalDatabaseItemsProvider);
    ref.invalidate(groupedProductsBySheetProvider);
    ref.invalidate(sheetCountsProvider);
    ref.invalidate(groupedProductsBySheetOnlyProvider);

    await Future.wait([
      ref.read(planogramDatesProvider.future),
      ref.read(totalDatabaseItemsProvider.future),
    ]);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(successMessage),
        backgroundColor: Colors.indigo,
      ),
    );
    context.pop();
  }

  Future<bool> _scanImageWithGemini({
    required Uint8List bytes,
    required String mimeType,
  }) async {
    await ref.read(geminiPlanogramProvider.notifier).scanSheet(
          imageBytes: bytes,
          mimeType: mimeType,
          onStatus: (msg) {
            if (!mounted) return;
            setState(() {
              _statusMessage = msg;
              _appendLog(msg);
            });
          },
        );

    if (!mounted) return false;

    final result = ref.read(geminiPlanogramProvider);
    return result.maybeWhen(
      data: (planogram) => planogram != null,
      error: (e, _) => throw Exception(e.toString()),
      orElse: () => false,
    );
  }

  Future<void> _pickAndScanPdf() async {
    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (file == null || !mounted) return;

      setState(() {
        _isProcessing = true;
        _resetProgress('Reading ${file.name}...');
      });

      final Uint8List pdfBytes = await file.readAsBytes();

      int? fgePage;
      int? ogePage;

      final ExtractedPlanogramPages extracted =
          await _pdfExtractor.extractGondolaSheetsAsPng(
        pdfBytes,
        dpi: 180,
        onProgress: (p) {
          if (!mounted) return;
          fgePage = p.fgePageIndex;
          ogePage = p.ogePageIndex;

          setState(() {
            _statusMessage = p.message;
            _progressFraction =
                p.stage == PdfExtractStage.searchingPages ? p.fraction : null;
            _foundSummary = [
              if (fgePage != null) 'FGE: p.${fgePage! + 1}',
              if (ogePage != null) 'OGE: p.${ogePage! + 1}',
            ].join('  •  ');
            _appendLog(p.message);
          });
        },
      );

      if (!mounted) return;

      setState(() {
        _isProcessing = false;
      });

      if (!extracted.hasAnySheet) {
        setState(() {
          _errorMessage =
              'Could not find FRONT GONDOLA ENDS or BACK GONDOLA ENDS in ${file.name}.';
        });
        return;
      }

      final PdfPreviewSelection? selection =
          await Navigator.of(context).push<PdfPreviewSelection>(
        MaterialPageRoute(
          builder: (_) => PdfPreviewScreen(
            fileName: file.name,
            extracted: extracted,
          ),
        ),
      );

      if (!mounted) return;

      if (selection == null || !selection.hasSelection) {
        return;
      }

      final List<String> scannedSheets = [];
      final int totalToScan = (selection.fgePngBytes != null ? 1 : 0) +
          (selection.ogePngBytes != null ? 1 : 0);
      int completedScans = 0;

      setState(() {
        _isProcessing = true;
        _resetProgress('Starting Gemini scan...');
      });

      if (selection.fgePngBytes != null) {
        final msg = 'Gemini scanning FGE (page ${(fgePage ?? 0) + 1})...';
        setState(() {
          _statusMessage = msg;
          _progressFraction = completedScans / totalToScan;
          _appendLog(msg);
        });

        final bool ok = await _scanImageWithGemini(
          bytes: selection.fgePngBytes!,
          mimeType: 'image/png',
        );
        completedScans++;
        if (ok) scannedSheets.add('FGE');
      }

      if (selection.ogePngBytes != null) {
        final msg = 'Gemini scanning OGE (page ${(ogePage ?? 0) + 1})...';
        setState(() {
          _statusMessage = msg;
          _progressFraction = completedScans / totalToScan;
          _appendLog(msg);
        });

        final bool ok = await _scanImageWithGemini(
          bytes: selection.ogePngBytes!,
          mimeType: 'image/png',
        );
        completedScans++;
        if (ok) scannedSheets.add('OGE');
      }

      if (!mounted) return;

      if (scannedSheets.isEmpty) {
        setState(() {
          _isProcessing = false;
          _errorMessage =
              'Gemini returned no planogram data for the selected sheets.';
        });
        return;
      }

      setState(() {
        _progressFraction = 1.0;
        _statusMessage = 'Refreshing database...';
      });

      await _refreshAndFinish('SCANNED ${scannedSheets.join(' & ')}');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage =
            'PDF Scan Error: ${e.toString().replaceFirst('Exception: ', '')}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      floatingActionButton: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CageFabButton(),
          SizedBox(height: 16),
          SearchFabButton(),
        ],
      ),
      appBar: AppBar(
        title: const Text(
          'NEW SCAN',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: AppColors.lightGrey,
        foregroundColor: Colors.black,
        elevation: 0,
      ),
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Center(
          child: _isProcessing
              ? ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      LinearProgressIndicator(
                        value: _progressFraction,
                        color: Colors.black,
                        backgroundColor: AppColors.lightGrey,
                        minHeight: 8,
                      ),
                      const SizedBox(height: 12),
                      if (_progressFraction != null)
                        Text(
                          '${(_progressFraction! * 100).round()}%',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                      const SizedBox(height: 12),
                      Text(
                        _statusMessage ?? 'Processing...',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      if (_foundSummary != null &&
                          _foundSummary!.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Chip(label: Text(_foundSummary!)),
                      ],
                      if (_progressLog.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.lightGrey,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: _progressLog
                                .map(
                                  (line) => Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      '• $line',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (_errorMessage != null) ...[
                      const Icon(
                        Icons.error_outline_rounded,
                        size: 64,
                        color: Colors.red,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _errorMessage!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.red,
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 32),
                    ],
                    const Icon(
                      Icons.document_scanner_rounded,
                      size: 100,
                      color: Colors.grey,
                    ),
                    const SizedBox(height: 32),
                    const Text(
                      'Upload Promo Sheet',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 48),
                    ElevatedButton.icon(
                      onPressed: _pickAndScanPdf,
                      icon: const Icon(Icons.picture_as_pdf_rounded),
                      label: const Text('SCAN PDF'),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
