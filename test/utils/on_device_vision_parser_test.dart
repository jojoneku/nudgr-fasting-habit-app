import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/extracted_food_item.dart';
import 'package:intermittent_fasting/models/finance/receipt_parse_result.dart';
import 'package:intermittent_fasting/utils/on_device_vision_parser.dart';

void main() {
  group('OnDeviceVisionParser.parseFoodPhotoResponse', () {
    test('parses valid food JSON with fenced markdown and thinking block', () {
      const raw = '''
<think>Looking at the plate: white rice and grilled chicken.</think>
```json
{
  "intent": "log_food",
  "items": [
    {
      "name": "Grilled Chicken Breast",
      "grams": 180,
      "hyde": "grilled skinless chicken breast",
      "confidence": 0.9,
      "estimated_macros": {
        "calories": 297,
        "protein_g": 55.8,
        "carbs_g": 0,
        "fat_g": 6.5
      }
    },
    {
      "name": "Steamed White Rice",
      "grams": 200,
      "hyde": "cooked white rice",
      "confidence": 0.85,
      "estimated_macros": {
        "calories": 260,
        "protein_g": 5.4,
        "carbs_g": 56,
        "fat_g": 0.6
      }
    }
  ]
}
```
''';
      final result = OnDeviceVisionParser.parseFoodPhotoResponse(raw);
      expect(result.status, PhotoParseStatus.ok);
      expect(result.items, hasLength(2));
      expect(result.items.first.name, 'Grilled Chicken Breast');
      expect(result.items.first.grams, 180);
      expect(result.items.first.estimatedMacros?.calories, 297);
      expect(result.items.first.estimatedMacros?.proteinG, 55.8);
    });

    test('returns noFood when intent is no_food or items empty', () {
      expect(
        OnDeviceVisionParser.parseFoodPhotoResponse(
          '{"intent":"no_food","items":[]}',
        ).status,
        PhotoParseStatus.noFood,
      );
      expect(
        OnDeviceVisionParser.parseFoodPhotoResponse(
          '{"intent":"log_food","items":[]}',
        ).status,
        PhotoParseStatus.noFood,
      );
    });

    test('returns failed on non-JSON output', () {
      expect(
        OnDeviceVisionParser.parseFoodPhotoResponse('Sorry, I cannot help.'),
        isA<PhotoParseResult>().having(
          (r) => r.status,
          'status',
          PhotoParseStatus.failed,
        ),
      );
    });

    test('clamps absurd negative macros and defaults invalid grams', () {
      const raw = '''
{
  "intent": "log_food",
  "items": [
    {
      "name": "Banana",
      "grams": -50,
      "estimated_macros": {
        "calories": -10,
        "protein_g": 1.3,
        "carbs_g": 27,
        "fat_g": 0.3
      }
    }
  ]
}
''';
      final result = OnDeviceVisionParser.parseFoodPhotoResponse(raw);
      expect(result.status, PhotoParseStatus.ok);
      expect(result.items.single.grams, 100.0);
      expect(result.items.single.estimatedMacros?.calories, 0);
    });
  });

  group('OnDeviceVisionParser.parseReceiptPhotoResponse', () {
    test('parses valid receipt JSON', () {
      const raw = '''
```json
{
  "intent": "receipt",
  "total": 450.50,
  "merchant": "Mercury Drug",
  "currency": "PHP",
  "date": "2026-12-26",
  "category_hint": "pharmacy",
  "confidence": 0.92
}
```
''';
      final result = OnDeviceVisionParser.parseReceiptPhotoResponse(raw);
      expect(result.status, ReceiptParseStatus.ok);
      expect(result.total, 450.50);
      expect(result.merchant, 'Mercury Drug');
      expect(result.currency, 'PHP');
      expect(result.date, DateTime(2026, 12, 26));
      expect(result.categoryHint, 'pharmacy');
      expect(result.confidence, 0.92);
    });

    test('returns notReceipt when intent is not_receipt or total <= 0', () {
      expect(
        OnDeviceVisionParser.parseReceiptPhotoResponse(
          '{"intent":"not_receipt"}',
        ).status,
        ReceiptParseStatus.notReceipt,
      );
      expect(
        OnDeviceVisionParser.parseReceiptPhotoResponse(
          '{"intent":"receipt","total":0}',
        ).status,
        ReceiptParseStatus.notReceipt,
      );
    });

    test('returns failed on malformed output', () {
      expect(
        OnDeviceVisionParser.parseReceiptPhotoResponse('not json at all')
            .status,
        ReceiptParseStatus.failed,
      );
    });
  });
}
