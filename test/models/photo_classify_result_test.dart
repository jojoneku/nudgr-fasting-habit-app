import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/extracted_food_item.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/models/photo_classify_result.dart';
import 'package:intermittent_fasting/services/image_compressor.dart';

void main() {
  group('PhotoClassifyResult.fromJson', () {
    test('parses transaction_history with multiple outflows and inflows', () {
      final res = PhotoClassifyResult.fromJson({
        'kind': 'transaction_history',
        'source_label': 'Shopee',
        'transactions': [
          {
            'description': 'USB-C Cable',
            'amount': 249.5,
            'type': 'outflow',
            'account': 'GCash',
            'category': 'Shopping',
            'category_hint': 'shopping',
            'date': '2026-12-29',
            'confidence': 0.94,
          },
          {
            'description': 'Order Refund',
            'amount': 150,
            'type': 'inflow',
            'account': 'ShopeePay',
            'category': null,
            'date': '2026-12-28',
            'confidence': 0.9,
          },
          // Invalid amount row should be skipped
          {'description': 'Cancelled', 'amount': 0, 'type': 'outflow'},
        ],
      });

      expect(res.status, PhotoClassifyStatus.transactionHistory);
      expect(res.isFinance, isTrue);
      expect(res.sourceLabel, 'Shopee');
      expect(res.transactions, hasLength(2));
      expect(res.transactions[0].amount, 249.5);
      expect(res.transactions[0].type, TransactionType.outflow);
      expect(res.transactions[0].date, DateTime(2026, 12, 29));
      expect(res.transactions[1].type, TransactionType.inflow);
    });

    test('parses meal kind into PhotoParseResult', () {
      final res = PhotoClassifyResult.fromJson({
        'kind': 'meal',
        'meal_intent': 'single_dish',
        'items': [
          {
            'name': 'Sinigang na Baboy',
            'grams': 350,
            'hyde': 'pork sinigang soup',
            'confidence': 0.88,
            'estimated_macros': {
              'calories': 410,
              'protein_g': 32,
              'carbs_g': 18,
              'fat_g': 22,
            },
          },
        ],
      });

      expect(res.status, PhotoClassifyStatus.meal);
      expect(res.isMeal, isTrue);
      expect(res.mealResult!.intent, ParseIntent.singleDish);
      expect(res.mealResult!.items.single.name, 'Sinigang na Baboy');
      expect(res.mealResult!.items.single.estimatedMacros!.calories, 410);
    });

    test('parses other kind as unrecognized', () {
      final res = PhotoClassifyResult.fromJson({
        'kind': 'other',
        'reason': 'blurry photo',
      });
      expect(res.status, PhotoClassifyStatus.unrecognized);
      expect(res.reason, 'blurry photo');
    });
  });

  group('ImageCompressor.detectMimeType', () {
    test('identifies PNG, JPEG, WebP, and GIF magic bytes', () {
      final png = Uint8List.fromList(
          [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00]);
      final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00]);
      final webp = Uint8List.fromList([
        0x52,
        0x49,
        0x46,
        0x46,
        0x00,
        0x00,
        0x00,
        0x00,
        0x57,
        0x45,
        0x42,
        0x50,
      ]);
      final gif = Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]);
      final unknown = Uint8List.fromList([0x01, 0x02, 0x03]);

      expect(ImageCompressor.detectMimeType(png), 'image/png');
      expect(ImageCompressor.detectMimeType(jpeg), 'image/jpeg');
      expect(ImageCompressor.detectMimeType(webp), 'image/webp');
      expect(ImageCompressor.detectMimeType(gif), 'image/gif');
      expect(ImageCompressor.detectMimeType(unknown), 'image/jpeg');
    });
  });
}
