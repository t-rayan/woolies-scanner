import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:woolies_scanner/features/products/product_database_provider.dart';

import '../../../core/models/planogram_model.dart';
import '../../../core/models/product_model.dart';
import '../../../core/services/supabase_service.dart';

/// Paste the URL printed by `firebase deploy --only functions:analyzeSheetProxy`
const String _proxyUrl = 'https://analyzesheetproxy-jothe3t62a-uc.a.run.app';

final geminiPlanogramProvider =
    StateNotifierProvider<GeminiPlanogramNotifier, AsyncValue<Planogram?>>(
  (ref) {
    final supabase = ref.read(supabaseServiceProvider);
    return GeminiPlanogramNotifier(supabase);
  },
);

class GeminiPlanogramNotifier extends StateNotifier<AsyncValue<Planogram?>> {
  final SupabaseService _supabase;
  final http.Client _httpClient;

  GeminiPlanogramNotifier(
    this._supabase, {
    http.Client? httpClient,
  })  : _httpClient = httpClient ?? http.Client(),
        super(const AsyncValue.data(null));

  static const String _prompt = '''
You are an expert retail planogram and promo sheet analyst. Extract EVERY visible product from the entire image—including the very top header/banner band, side columns, and main gondola grid. Never skip a section because it looks like a header, callout, or border.

1. SCAN ORDER (TOP TO BOTTOM, LEFT TO RIGHT):
   - Start at the top edge of the sheet before reading the main grid.
   - Always check for an ENT (Entrance / top-of-sheet) section or banner above the main gondola columns. If ENT items are present, emit them as their own aisle object with `id: "ENT"` (and `level: 1` if shelf levels are not numbered).
   - Then extract all remaining aisles/columns (such as FGE, POS, BIN, FLEXI, OGE, or numbered aisles) and every shelf/level inside them.
   - If a sheet has no explicit aisle IDs, use `id: "GENERAL"` and `level: 1`.

2. SHEET & CATEGORY CLASSIFICATION:
   - Identify the sheet category from the title/headers: use "FGE" for FRONT GONDOLA ENDS (which may include ENT, POS, BIN, or FLEXI blocks) and "OGE" for BACK GONDOLA ENDS.
   - Preserve exact aisle/block codes in `aisles[].id` (e.g., "ENT", "FGE001", "OGE001", "POS", "BIN").

3. DATE EXTRACTION:
   - Extract `planogram_date` from "Sales Plan WC" followed by a date (e.g., "08/07/26"), or any visible week-commencing/sheet date. Keep the date string as shown if unsure.

4. PRODUCT & REFERENCE EXTRACTION:
   - For every visible product in every aisle/shelf/ENT block, extract:
     - `name`: full product name/description as printed (do not merge multiple distinct products into one unless they share a single entry).
     - `ref`: list of any visible barcode, SKU, article, or reference codes (e.g., FGE/OGE codes, APN/GTINs).
   - Put any remaining side-column or footer notes (such as "Vendor Bin" instructions that are not standalone products) into `side_notes`, while still ensuring products inside ENT/BIN/POS blocks are captured in `aisles`.

5. STRICT OUTPUT RULES:
   - Return ONLY valid JSON (no markdown fences) with this exact shape:
     {"planogram_date": string|null, "category": string|null, "side_notes": string|null, "aisles": [{"id": string, "promo_type": string|null, "shelves": [{"level": number|null, "products": [{"name": string, "ref": string[]|null}]}]}]}
   - Use `null` only when a field is genuinely absent. Never fabricate products, codes, or dates.
''';

  Future<String> _callProxyWithRetry({
    required Uint8List imageBytes,
    required String mimeType,
    void Function(String status)? onStatus,
    int maxRetries = 2,
  }) async {
    final base64Image = base64Encode(imageBytes);
    Object? lastError;

    for (int attempt = 0; attempt <= maxRetries; attempt++) {
      try {
        final response = await _httpClient.post(
          Uri.parse(_proxyUrl),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'base64Image': base64Image,
            'mimeType': mimeType,
            'prompt': _prompt,
          }),
        );

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final text = (data['text'] as String?)?.trim();
          if (text == null || text.isEmpty) {
            throw Exception('No data returned from analyzeSheetProxy.');
          }
          return text;
        }

        final isTransient =
            response.statusCode == 503 || response.statusCode == 429;
        lastError = Exception(
          'Proxy error (${response.statusCode}): ${response.body}',
        );

        if (isTransient && attempt < maxRetries) {
          final delay = Duration(seconds: 2 * (attempt + 1));
          onStatus?.call('Server busy. Retrying in ${delay.inSeconds}s...');
          await Future<void>.delayed(delay);
          continue;
        }
        throw lastError;
      } catch (e) {
        lastError = e;
        if (attempt < maxRetries) {
          final delay = Duration(seconds: 2 * (attempt + 1));
          onStatus?.call('Retrying in ${delay.inSeconds}s...');
          await Future<void>.delayed(delay);
          continue;
        }
      }
    }

    throw lastError ?? Exception('Gemini proxy request failed.');
  }

  /// Strips ```json ... ``` fences if Gemini ever wraps its response.
  String _cleanJsonText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('```')) {
      final firstNewline = trimmed.indexOf('\n');
      final lastFence = trimmed.lastIndexOf('```');
      if (firstNewline != -1 && lastFence > firstNewline) {
        return trimmed.substring(firstNewline + 1, lastFence).trim();
      }
    }
    return trimmed;
  }

  Future<void> scanSheet({
    required Uint8List imageBytes,
    required String mimeType,
    void Function(String status)? onStatus,
  }) async {
    state = const AsyncValue.loading();

    String rawText;
    try {
      rawText = await _callProxyWithRetry(
        imageBytes: imageBytes,
        mimeType: mimeType,
        onStatus: onStatus,
      );
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return;
    }

    final cleanedJson = _cleanJsonText(rawText);
    debugPrint('Gemini raw JSON: $cleanedJson');

    try {
      final decoded = jsonDecode(cleanedJson);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Expected a JSON object from Gemini.');
      }

      final planogram = Planogram.fromMap(decoded);
      final List<Product> productsToSave = [];
      final String today = DateFormat('dd/MM/yyyy').format(DateTime.now());
      final DateTime now = DateTime.now();

      for (final aisle in planogram.aisles) {
        final String aisleId = (aisle.id ?? 'GENERAL').toUpperCase().trim();
        final String sheetName = (aisleId.startsWith('FGE') ||
                aisleId.startsWith('ENT') ||
                aisleId.startsWith('POS') ||
                aisleId.startsWith('BIN') ||
                aisleId.contains('FLEXI'))
            ? 'FGE'
            : 'OGE';

        for (final shelf in aisle.shelves) {
          for (final item in shelf.products) {
            final String productName = (item.name ?? '').trim();
            if (productName.isEmpty) continue;

            productsToSave.add(
              Product(
                name: productName,
                barcode: item.ref.isNotEmpty ? item.ref.first : null,
                aisle: aisleId.isEmpty ? 'GENERAL' : aisleId,
                planogramDate: (planogram.planogramDate == null ||
                        planogram.planogramDate!.trim().isEmpty)
                    ? today
                    : planogram.planogramDate!.trim(),
                sheetName: sheetName,
                scanDate: now,
              ),
            );
          }
        }
      }

      if (productsToSave.isEmpty) {
        final preview = cleanedJson.length > 180
            ? '${cleanedJson.substring(0, 180)}...'
            : cleanedJson;
        throw Exception(
          'No products found in parsed planogram. Raw: $preview',
        );
      }

      await _supabase.insertProducts(productsToSave);
      state = AsyncValue.data(planogram);
    } catch (e, st) {
      state = AsyncValue.error('Failed to parse or save data: $e', st);
    }
  }
}
