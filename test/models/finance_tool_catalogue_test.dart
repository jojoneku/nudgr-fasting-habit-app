import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/ai_tool.dart';
import 'package:intermittent_fasting/presenters/finance_view_reader.dart';
import 'package:intermittent_fasting/utils/finance_tool_catalogue.dart';

/// Guards the two invariants the catalogue exists to hold, plus the MCP
/// mapping. These are cheap assertions over data, but they are the ones that
/// stop a later "just add one more field" from quietly handing the model a
/// destructive lever.
void main() {
  Iterable<Object?> schemaKeysDeep(Object? node) sync* {
    if (node is Map) {
      for (final entry in node.entries) {
        yield entry.key;
        yield* schemaKeysDeep(entry.value);
      }
    } else if (node is List) {
      for (final item in node) {
        yield* schemaKeysDeep(item);
      }
    }
  }

  group('catalogue invariants', () {
    test('no schema exposes applyToFuture', () {
      // Recurrence scope is the user's choice on the confirm card. On a delete
      // it is the difference between removing one row and erasing a series
      // across every future month, so the model must not be able to set it.
      for (final tool in kFinanceTools) {
        final keys = schemaKeysDeep(tool.inputSchema).map((k) => '$k');
        expect(keys, isNot(contains('applyToFuture')),
            reason: '${tool.name} exposes recurrence scope to the model');
      }
    });

    test('no create tool accepts an entity id', () {
      // The model cannot see ids, so an id on a create is necessarily invented.
      for (final tool
          in kFinanceTools.where((t) => t.kind == AiToolKind.create)) {
        final props = (tool.inputSchema['properties'] as Map?) ??
            const <String, Object?>{};
        expect(props.keys.map((k) => '$k'), isNot(contains('id')),
            reason: '${tool.name} takes an id but creates a new row');
      }
    });

    test('every tool has a unique name and a non-empty description', () {
      final names = kFinanceTools.map((t) => t.name).toList();
      expect(names.toSet().length, names.length, reason: 'duplicate tool name');
      for (final tool in kFinanceTools) {
        expect(tool.description.trim(), isNotEmpty);
      }
    });

    test('reads do not mutate, writes do', () {
      for (final tool in kFinanceTools) {
        expect(tool.mutates, tool.kind != AiToolKind.read,
            reason: '${tool.name} disagrees with its kind');
      }
      expect(kFinanceTools.map((t) => t.kind).toSet(), {
        AiToolKind.read,
        AiToolKind.create,
        AiToolKind.update,
        AiToolKind.destroy,
      });
    });

    test('every update and destroy tool requires an entity id', () {
      for (final tool in kFinanceTools.where(
          (t) => t.kind == AiToolKind.update || t.kind == AiToolKind.destroy)) {
        final schema = tool.inputSchema;
        final requiredKeys =
            (schema['required'] as List?)?.map((k) => '$k') ?? [];
        // A bulk tool takes its ids as a required list whose every item
        // requires one (markBillsPaid's `bills`).
        final bulkIds = requiredKeys.any((k) {
          final prop = (schema['properties'] as Map?)?[k];
          if (prop is! Map || prop['type'] != 'array') return false;
          final items = prop['items'];
          return items is Map &&
              ((items['required'] as List?)?.contains('id') ?? false);
        });
        expect(requiredKeys.contains('id') || bulkIds, isTrue,
            reason:
                '${tool.name} is an update or destroy but does not require id');
      }
    });

    test('logging transactions is a create, and takes no id anywhere', () {
      // Nudgy proposes rows onto the ledger's review card; it never writes
      // one, and it has no existing row to name.
      final tool = financeToolNamed('logTransactions');
      expect(tool, isNotNull);
      expect(tool!.kind, AiToolKind.create);
      expect(schemaKeysDeep(tool.inputSchema).map((k) => '$k'),
          isNot(contains('id')));

      final entries = (tool.inputSchema['properties'] as Map)['entries'] as Map;
      final item = entries['items'] as Map;
      expect(item['required'], containsAll(['amount', 'description']));
      // An entry with no amount cannot be reviewed as money, and one with no
      // label cannot be recognised on the card.
      expect((item['properties'] as Map).keys,
          containsAll(['account', 'category', 'date']));
    });

    test('reviewing transactions is a read and takes no id', () {
      // On demand only: a read the model calls when asked, never a lever on
      // ledger rows, which Nudgy cannot edit or delete.
      final tool = financeToolNamed('findTransactions');
      expect(tool, isNotNull);
      expect(tool!.kind, AiToolKind.read);
      expect(schemaKeysDeep(tool.inputSchema).map((k) => '$k'),
          isNot(contains('id')));
    });

    test('getView is a read over every screen the reader knows', () {
      // A screen's figures, computed by the app: nothing to confirm, and
      // nothing that could reach a recurring series.
      final tool = financeToolNamed('getView');
      expect(tool, isNotNull);
      expect(tool!.kind, AiToolKind.read);
      final keys = schemaKeysDeep(tool.inputSchema).map((k) => '$k');
      expect(keys, isNot(contains('applyToFuture')));
      expect(keys, isNot(contains('id')));
      final view = (tool.inputSchema['properties'] as Map)['view'] as Map;
      expect(view['enum'], kFinanceViews,
          reason: 'the schema and the reader must offer the same screens');
    });

    test('queryFinance is a read that takes no id and no recurrence scope', () {
      final tool = financeToolNamed('queryFinance');
      expect(tool, isNotNull);
      expect(tool!.kind, AiToolKind.read);
      expect(tool.mutates, isFalse);
      final keys = schemaKeysDeep(tool.inputSchema).map((k) => '$k');
      expect(keys, isNot(contains('applyToFuture')));
      expect(keys, isNot(contains('id')));
      expect(tool.inputSchema['required'], ['metric']);
      // It says which tool answers which question, so the model does not
      // take two paths to two different numbers.
      expect(tool.description, contains('no screen shows'));
      expect(tool.description, contains('getView'));
      expect(tool.description, contains('find'));
    });

    test('lookup resolves a real name and rejects an invented one', () {
      expect(financeToolNamed('addSetAside')?.name, 'addSetAside');
      expect(financeToolNamed('deleteEverything'), isNull);
    });

    test('saveAdvisorMemory is a create with kind enum and value', () {
      final tool = financeToolNamed('saveAdvisorMemory');
      expect(tool, isNotNull);
      expect(tool!.kind, AiToolKind.create);
      expect(tool.inputSchema['required'], ['kind', 'value']);
      final props = tool.inputSchema['properties'] as Map;
      expect((props['kind'] as Map)['enum'],
          ['goal', 'fact', 'riskTolerance']);
      expect((props['value'] as Map)['type'], 'string');
    });

    test('health coaching tools satisfy read and create invariants', () {
      final queryHealth = financeToolNamed('queryHealthStatus');
      expect(queryHealth, isNotNull);
      expect(queryHealth!.kind, AiToolKind.read);
      expect(queryHealth.mutates, isFalse);

      final startFast = financeToolNamed('startFast');
      expect(startFast, isNotNull);
      expect(startFast!.kind, AiToolKind.create);
      final goalHours =
          (startFast.inputSchema['properties'] as Map)['goalHours'] as Map;
      expect(goalHours['type'], 'integer');
      expect(goalHours['minimum'], 12);
      expect(goalHours['maximum'], 72);

      final stopFast = financeToolNamed('stopFast');
      expect(stopFast, isNotNull);
      expect(stopFast!.kind, AiToolKind.create);

      final logWeight = financeToolNamed('logWeight');
      expect(logWeight, isNotNull);
      expect(logWeight!.kind, AiToolKind.create);
      expect(logWeight.inputSchema['required'], ['weightKg']);
      final weightKg =
          (logWeight.inputSchema['properties'] as Map)['weightKg'] as Map;
      expect(weightKg['type'], 'number');
      expect(weightKg['minimum'], 20);
      expect(weightKg['maximum'], 350);
    });
  });

  group('MCP mapping', () {
    test('both serialisations agree on name, description and schema', () {
      final bedrock = financeToolsRequestJson();
      final mcp = financeToolsMcpJson();
      expect(bedrock.length, kFinanceTools.length);
      expect(mcp.length, kFinanceTools.length);

      for (var i = 0; i < kFinanceTools.length; i++) {
        expect(mcp[i]['name'], bedrock[i]['name']);
        expect(mcp[i]['description'], bedrock[i]['description']);
        // The key differs by casing between the two protocols; the schema
        // behind it must not.
        expect(mcp[i]['inputSchema'], bedrock[i]['input_schema']);
      }
    });

    test('annotations follow the tool kind', () {
      const read = AiToolKind.read;
      const create = AiToolKind.create;
      const update = AiToolKind.update;
      const destroy = AiToolKind.destroy;

      expect(read.readOnlyHint, isTrue);
      expect(read.destructiveHint, isFalse);
      expect(read.idempotentHint, isTrue);

      // A create run twice leaves two rows, so it is not idempotent.
      expect(create.idempotentHint, isFalse);
      expect(create.destructiveHint, isFalse);

      expect(update.idempotentHint, isTrue);
      expect(update.destructiveHint, isFalse);

      expect(destroy.destructiveHint, isTrue);
      expect(destroy.readOnlyHint, isFalse);
    });

    test('a declined result is an error to the model, not a success', () {
      final declined = AiToolResult.declined('tu_1');
      expect(declined.ok, isFalse);
      expect(declined.toContentBlock()['is_error'], isTrue);
      expect(declined.toMcpJson()['isError'], isTrue);
      // The model must be told not to simply try again.
      expect(declined.summary, contains('declined'));
      expect(declined.summary.toLowerCase(), contains('do not'));
    });

    test('a tool result echoes the call id it answers', () {
      const result =
          AiToolResult(toolUseId: 'tu_42', ok: true, summary: 'Saved.');
      expect(result.toContentBlock()['tool_use_id'], 'tu_42');
      // A successful result carries no error flag at all.
      expect(result.toContentBlock().containsKey('is_error'), isFalse);
      expect(result.toMcpJson()['isError'], isFalse);
    });

    test('a tool call round-trips through json', () {
      const call = AiToolCall(
          id: 'tu_1', name: 'addSetAside', input: {'name': 'Braces'});
      final back = AiToolCall.fromJson(call.toJson());
      expect(back.id, call.id);
      expect(back.name, call.name);
      expect(back.input, call.input);
    });
  });
}
