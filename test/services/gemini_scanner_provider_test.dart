import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';
import 'package:woolies_scanner/core/models/product_model.dart';
import 'package:woolies_scanner/core/services/gemini_scanner_provider.dart';
import 'package:woolies_scanner/core/services/supabase_service.dart';
import 'package:woolies_scanner/core/services/gemini_scanner_provider.dart';

class FakeSupabaseService extends Fake implements SupabaseService {
  final List<Product> inserted = [];
  bool shouldThrowOnInsert = false;

  @override
  Future<void> insertProducts(List<Product> products) async {
    if (shouldThrowOnInsert) {
      throw Exception('Database write failed');
    }
    inserted.addAll(products);
  }
}

void main() {
  final fakeImageBytes = Uint8List.fromList([137, 80, 78, 71]);

  void expectNoError(GeminiPlanogramNotifier notifier) {
    notifier.state.whenOrNull(
      error: (err, st) => fail('Unexpected state error: $err\n$st'),
    );
  }

  group('GeminiPlanogramNotifier', () {
    test('parses valid 200 JSON, strips markdown fences, and saves products',
        () async {
      final fakeSupabase = FakeSupabaseService();
      final mockClient = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['mimeType'], 'image/png');
        expect(body['base64Image'], base64Encode(fakeImageBytes));

        final payload = {
          'planogram_date': '08/07/2026',
          'category': 'FGE',
          'side_notes': null,
          'aisles': [
            {
              'id': 'ent',
              'promo_type': null,
              'shelves': [
                {
                  'level': 1,
                  'products': [
                    {
                      'name': '  Tim Tam Original  ',
                      'ref': ['9310072000123'],
                    },
                  ],
                },
              ],
            },
            {
              'id': 'OGE004',
              'promo_type': null,
              'shelves': [
                {
                  'level': 2,
                  'products': [
                    {
                      'name': 'Coca Cola 1.25L',
                      'ref': <String>[],
                    },
                  ],
                },
              ],
            },
          ],
        };

        return http.Response(
          jsonEncode({'text': '```json\n${jsonEncode(payload)}\n```'}),
          200,
        );
      });

      final notifier = GeminiPlanogramNotifier(
        fakeSupabase,
        httpClient: mockClient,
      );

      await notifier.scanSheet(
        imageBytes: fakeImageBytes,
        mimeType: 'image/png',
      );

      expectNoError(notifier);
      expect(notifier.state.value?.totalProducts, 2);
      expect(fakeSupabase.inserted.length, 2);
      expect(fakeSupabase.inserted[0].aisle, 'ENT');
      expect(fakeSupabase.inserted[0].sheetName, 'FGE');
      expect(fakeSupabase.inserted[0].name, 'Tim Tam Original');
      expect(fakeSupabase.inserted[0].barcode, '9310072000123');
      expect(fakeSupabase.inserted[1].aisle, 'OGE004');
      expect(fakeSupabase.inserted[1].sheetName, 'OGE');
      expect(fakeSupabase.inserted[1].barcode, isNull);
    });

    test('falls back to today date when planogram_date is null', () async {
      final fakeSupabase = FakeSupabaseService();
      final mockClient = MockClient((_) async {
        final payload = {
          'planogram_date': null,
          'category': 'FGE',
          'side_notes': null,
          'aisles': [
            {
              'id': 'FGE001',
              'promo_type': null,
              'shelves': [
                {
                  'level': 1,
                  'products': [
                    {'name': 'Smiths Chips', 'ref': null},
                  ],
                },
              ],
            },
          ],
        };
        return http.Response(jsonEncode({'text': jsonEncode(payload)}), 200);
      });

      final notifier = GeminiPlanogramNotifier(
        fakeSupabase,
        httpClient: mockClient,
      );

      await notifier.scanSheet(
        imageBytes: fakeImageBytes,
        mimeType: 'image/png',
      );

      expectNoError(notifier);
      final today = DateFormat('dd/MM/yyyy').format(DateTime.now());
      expect(fakeSupabase.inserted.single.planogramDate, today);
    });

    test('retries transient 503 error and succeeds on next attempt', () async {
      final fakeSupabase = FakeSupabaseService();
      final statuses = <String>[];
      var attempts = 0;

      final mockClient = MockClient((_) async {
        attempts++;
        if (attempts == 1) {
          return http.Response('Service Unavailable', 503);
        }
        final payload = {
          'planogram_date': '08/07/2026',
          'category': 'OGE',
          'side_notes': null,
          'aisles': [
            {
              'id': 'OGE002',
              'promo_type': null,
              'shelves': [
                {
                  'level': 1,
                  'products': [
                    {
                      'name': 'V Energy 250ml',
                      'ref': ['9310011']
                    },
                  ],
                },
              ],
            },
          ],
        };
        return http.Response(jsonEncode({'text': jsonEncode(payload)}), 200);
      });

      final notifier = GeminiPlanogramNotifier(
        fakeSupabase,
        httpClient: mockClient,
      );

      await notifier.scanSheet(
        imageBytes: fakeImageBytes,
        mimeType: 'image/png',
        onStatus: statuses.add,
      );

      expect(attempts, 2);
      expect(statuses.any((s) => s.contains('Retrying')), isTrue);
      expectNoError(notifier);
      expect(fakeSupabase.inserted.single.sheetName, 'OGE');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('sets error state when parsed planogram has no products', () async {
      final fakeSupabase = FakeSupabaseService();
      final mockClient = MockClient((_) async {
        final payload = {
          'planogram_date': '08/07/2026',
          'category': 'FGE',
          'side_notes': null,
          'aisles': [],
        };
        return http.Response(jsonEncode({'text': jsonEncode(payload)}), 200);
      });

      final notifier = GeminiPlanogramNotifier(
        fakeSupabase,
        httpClient: mockClient,
      );

      await notifier.scanSheet(
        imageBytes: fakeImageBytes,
        mimeType: 'image/png',
      );

      expect(notifier.state.hasError, isTrue);
      expect(fakeSupabase.inserted, isEmpty);
    });

    test('sets error state when proxy returns malformed JSON', () async {
      final fakeSupabase = FakeSupabaseService();
      final mockClient = MockClient((_) async {
        return http.Response(jsonEncode({'text': 'not valid json {'}), 200);
      });

      final notifier = GeminiPlanogramNotifier(
        fakeSupabase,
        httpClient: mockClient,
      );

      await notifier.scanSheet(
        imageBytes: fakeImageBytes,
        mimeType: 'image/png',
      );

      expect(notifier.state.hasError, isTrue);
      expect(fakeSupabase.inserted, isEmpty);
    });

    test('sets error state when Supabase insert fails', () async {
      final fakeSupabase = FakeSupabaseService()..shouldThrowOnInsert = true;
      final mockClient = MockClient((_) async {
        final payload = {
          'planogram_date': '08/07/2026',
          'category': 'FGE',
          'side_notes': null,
          'aisles': [
            {
              'id': 'FGE001',
              'promo_type': null,
              'shelves': [
                {
                  'level': 1,
                  'products': [
                    {
                      'name': 'Pepsi Max',
                      'ref': ['123']
                    },
                  ],
                },
              ],
            },
          ],
        };
        return http.Response(jsonEncode({'text': jsonEncode(payload)}), 200);
      });

      final notifier = GeminiPlanogramNotifier(
        fakeSupabase,
        httpClient: mockClient,
      );

      await notifier.scanSheet(
        imageBytes: fakeImageBytes,
        mimeType: 'image/png',
      );

      expect(notifier.state.hasError, isTrue);
    });
  });
}
