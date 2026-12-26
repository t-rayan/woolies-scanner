import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/services/pdf_scanner.dart';

class PdfPreviewSelection {
  final Uint8List? fgePngBytes;
  final Uint8List? ogePngBytes;

  const PdfPreviewSelection({
    this.fgePngBytes,
    this.ogePngBytes,
  });

  bool get hasSelection => fgePngBytes != null || ogePngBytes != null;
}

class PdfPreviewScreen extends StatefulWidget {
  final String fileName;
  final ExtractedPlanogramPages extracted;

  const PdfPreviewScreen({
    super.key,
    required this.fileName,
    required this.extracted,
  });

  @override
  State<PdfPreviewScreen> createState() => _PdfPreviewScreenState();
}

class _PdfPreviewScreenState extends State<PdfPreviewScreen> {
  late bool _includeFge;
  late bool _includeOge;

  @override
  void initState() {
    super.initState();
    _includeFge = widget.extracted.fgePngBytes != null;
    _includeOge = widget.extracted.ogePngBytes != null;
  }

  void _onConfirmScan() {
    Navigator.of(context).pop(
      PdfPreviewSelection(
        fgePngBytes: _includeFge ? widget.extracted.fgePngBytes : null,
        ogePngBytes: _includeOge ? widget.extracted.ogePngBytes : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool canScan =
        (_includeFge && widget.extracted.fgePngBytes != null) ||
            (_includeOge && widget.extracted.ogePngBytes != null);

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text(
          'PREVIEW SHEETS',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: AppColors.lightGrey,
        foregroundColor: Colors.black,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            widget.fileName,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Colors.black54,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Confirm the detected Gondola End sheets before scanning with Gemini.',
            style: TextStyle(fontSize: 14),
          ),
          const SizedBox(height: 16),
          _SheetPreviewCard(
            title: 'FRONT GONDOLA ENDS (FGE)',
            pageIndex: widget.extracted.fgePageIndex,
            bytes: widget.extracted.fgePngBytes,
            enabled: _includeFge,
            onToggle: widget.extracted.fgePngBytes == null
                ? null
                : (val) => setState(() => _includeFge = val),
          ),
          const SizedBox(height: 16),
          _SheetPreviewCard(
            title: 'BACK GONDOLA ENDS (OGE)',
            pageIndex: widget.extracted.ogePageIndex,
            bytes: widget.extracted.ogePngBytes,
            enabled: _includeOge,
            onToggle: widget.extracted.ogePngBytes == null
                ? null
                : (val) => setState(() => _includeOge = val),
          ),
          const SizedBox(height: 88),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: AppColors.lightGrey)),
          ),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(null),
                  child: const Text('CANCEL'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  onPressed: canScan ? _onConfirmScan : null,
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: const Text('SCAN WITH GEMINI'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetPreviewCard extends StatelessWidget {
  final String title;
  final int? pageIndex;
  final Uint8List? bytes;
  final bool enabled;
  final ValueChanged<bool>? onToggle;

  const _SheetPreviewCard({
    required this.title,
    required this.pageIndex,
    required this.bytes,
    required this.enabled,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final bool found = bytes != null && pageIndex != null;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.lightGrey, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            subtitle: Text(
              found
                  ? 'Detected on PDF page ${pageIndex! + 1}'
                  : 'Not found in PDF',
            ),
            trailing: Switch(
              value: found && enabled,
              onChanged: onToggle,
            ),
          ),
          if (found)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Opacity(
                opacity: enabled ? 1.0 : 0.4,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 4.0,
                    child: Image.memory(
                      bytes!,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
