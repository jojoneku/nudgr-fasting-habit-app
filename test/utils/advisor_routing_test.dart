import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/advisor_conversation.dart';
import 'package:intermittent_fasting/models/advisor_route.dart';
import 'package:intermittent_fasting/utils/advisor_routing.dart';
import 'package:intermittent_fasting/utils/finance_tool_catalogue.dart';

/// The route rule and the schema check behind Haiku routing (Plan 065,
/// phase 5). Only a lookup goes to Haiku; anything unclear goes to Sonnet.
void main() {
  group('routeForFirstMessage', () {
    for (final text in [
      'How much budget do I have left?',
      'What was my GCash balance at the end of June?',
      "What's on my BPI statement from last month?",
      'Which receivables are still open?',
      'How many bills are unpaid?',
      'When does my iPhone installment end?',
    ]) {
      test('a lookup goes to Haiku: "$text"', () {
        expect(
            routeForFirstMessage(text, hasImages: false), AdvisorRoute.haiku);
      });
    }

    for (final text in [
      // Planning words, the quick-log veto list.
      'I want to pay 5000 for the BPI card next month',
      'How should I split my bonus?',
      'What if I skip the gym this month?',
      'How do I get out of debt?',
      // Write intent.
      'Add an internet bill for 1299 due on the 20th',
      'Delete my gym bill',
      'Mark the Meralco bill as paid',
      // Advice rather than a figure.
      'Can I afford a 20k phone?',
      'Why is my Landers expense not counted?',
      'Can you review my August transactions?',
      // Nothing to read.
      '   ',
    ]) {
      test('anything else goes to Sonnet: "$text"', () {
        expect(
            routeForFirstMessage(text, hasImages: false), AdvisorRoute.sonnet);
      });
    }

    test('an image goes to Sonnet, even with a lookup caption', () {
      expect(
        routeForFirstMessage('How much is this bill?', hasImages: true),
        AdvisorRoute.sonnet,
      );
    });
  });

  group('toolInputProblem', () {
    final query = financeToolNamed('queryFinance')!;

    test('a valid input has no problem', () {
      expect(
        toolInputProblem(query, {'metric': 'spend', 'top': 5}),
        isNull,
      );
    });

    test('a missing required key is a problem', () {
      expect(toolInputProblem(query, {'groupBy': 'category'}), isNotNull);
    });

    test('a value outside the enum is a problem', () {
      expect(toolInputProblem(query, {'metric': 'banana'}), isNotNull);
    });

    test('a value of the wrong JSON type is a problem', () {
      expect(toolInputProblem(query, {'metric': 'spend', 'top': 'five'}),
          isNotNull);
    });

    test('an integer may arrive as a whole double', () {
      expect(toolInputProblem(query, {'metric': 'spend', 'top': 5.0}), isNull);
    });
  });

  group('AdvisorConversation.route', () {
    AdvisorConversation convo(AdvisorRoute? route) => AdvisorConversation(
          id: 'c1',
          title: 'Chat',
          createdAt: DateTime(2026, 10, 30),
          updatedAt: DateTime(2026, 10, 30),
          messages: const [],
          route: route,
        );

    test('survives a JSON round trip', () {
      final back =
          AdvisorConversation.fromJson(convo(AdvisorRoute.haiku).toJson());
      expect(back.route, AdvisorRoute.haiku);
    });

    test('a conversation saved before routing has no route', () {
      final json = convo(null).toJson();
      expect(json.containsKey('route'), isFalse);
      expect(AdvisorConversation.fromJson(json).route, isNull);
    });

    test('an unknown stored value reads as no route', () {
      final json = convo(AdvisorRoute.haiku).toJson()..['route'] = 'opus';
      expect(AdvisorConversation.fromJson(json).route, isNull);
    });
  });

  group('shouldRouteToAdvisorTools', () {
    test('routes mutations, corrections, and undos to Nudgy', () {
      for (final text in [
        'edit that 500 lunch expense',
        'delete the 150 coffee log',
        'remove 200 grab from today',
        'undo my last 500 expense',
        'cancel my 999 gym bill',
        'change 175 to 200',
        'update the 350 food entry',
        'rename my BPI account',
        'fix the 400 dinner log',
        'correct 250 to 280',
        'mark Meralco 2500 unpaid',
        'unfund braces 3000',
        'archive my old BDO account',
      ]) {
        expect(shouldRouteToAdvisorTools(text), isTrue, reason: text);
      }
    });

    test('routes explicit bill and receivable settlement cues to Nudgy', () {
      for (final text in [
        'Jana paid me back 800',
        'Ana pays me back 500 today',
        'Marco will pay me back 1200',
        'paid back 600 from lunch',
        'Jana sent me 800 on GCash',
        'received from Marco 1500',
        'mark Meralco 2500 as paid',
        'mark internet unpaid',
        'mark Jana 800 received',
        'I already paid the 1699 internet bill',
        'already logged 300 coffee',
        'settle my 1200 bill',
        'settled 800 with Ana',
      ]) {
        expect(shouldRouteToAdvisorTools(text), isTrue, reason: text);
      }
    });

    test('routes active unpaid bill or pending receivable name matches', () {
      const bills = ['Meralco', 'PLDT Home', 'Jo'];
      const receivables = ['Jana', 'Marco Cruz'];

      expect(
        shouldRouteToAdvisorTools(
          'I paid Meralco 2500',
          upcomingBillNames: bills,
        ),
        isTrue,
      );
      expect(
        shouldRouteToAdvisorTools(
          'paying PLDT Home 1699',
          upcomingBillNames: bills,
        ),
        isTrue,
      );
      expect(
        shouldRouteToAdvisorTools(
          'Jana paid 800',
          outstandingReceivableNames: receivables,
        ),
        isTrue,
      );
      expect(
        shouldRouteToAdvisorTools(
          'got paid 1200 by Marco Cruz',
          outstandingReceivableNames: receivables,
        ),
        isTrue,
      );

      // Names shorter than 3 chars must not trigger false matches.
      expect(
        shouldRouteToAdvisorTools('Jo paid 500', upcomingBillNames: bills),
        isFalse,
      );
      // Substrings inside longer words ("May" inside "Maya") must not match.
      expect(
        shouldRouteToAdvisorTools(
          'paid 207 lunch maya',
          upcomingBillNames: const ['May'],
        ),
        isFalse,
      );
    });

    test('routes credit card payments without a funding leg, keeps fast-path',
        () {
      const cards = ['BPI Credit Card', 'Atome'];
      const liquid = ['GCash', 'MariBank', 'BPI Savings'];
      const bills = ['BPI Credit Card statement', 'Meralco'];

      for (final text in [
        'paid my BPI credit card 5000',
        'pay BPI CC 5000',
        'paid BPI statement 5000',
        'paid Atome 1500',
        'paid BPI statement from last month 5000',
      ]) {
        expect(
          shouldRouteToAdvisorTools(
            text,
            upcomingBillNames: bills,
            creditAccountNames: cards,
            liquidAccountNames: liquid,
          ),
          isTrue,
          reason: text,
        );
      }

      // Explicit `from <account>` liquid funding leg stays on the ledger
      // fast-path.
      for (final text in [
        'paid my BPI credit card 5000 from GCash',
        'pay BPI CC 5000 from MariBank',
        'paid BPI credit card statement 5000 from BPI Savings',
      ]) {
        expect(
          shouldRouteToAdvisorTools(
            text,
            upcomingBillNames: bills,
            creditAccountNames: cards,
            liquidAccountNames: liquid,
          ),
          isFalse,
          reason: text,
        );
      }
    });

    test('routes budget, category, memory, and health coaching commands', () {
      for (final text in [
        'set food budget to 8000',
        'adjust my budgets for this month',
        'add a category for pets',
        'show my categories',
        'allocate 3000 to groceries',
        'remember I get paid every 15th',
        'save 50000 emergency goal in memory',
        'start a 16 hour fast',
        'how is my fasting going',
        'set timer 18 hours',
        'log weight 72.4',
        'weigh 72 kg',
        'weighed 71.8 today',
        'complete my daily quest',
        'check my quests',
      ]) {
        expect(shouldRouteToAdvisorTools(text), isTrue, reason: text);
      }

      // "fast food" is an expense description, not a fasting command.
      expect(shouldRouteToAdvisorTools('150 fast food gcash'), isFalse);
    });

    test('plain expense logs still stay false so LedgerPresenter handles them',
        () {
      const bills = ['Meralco', 'Maya Credit Card statement'];
      const receivables = ['Jana'];
      const cards = ['Maya Credit Card', 'BPI Credit Card'];
      const liquid = ['GCash', 'MariBank'];

      for (final text in [
        '207 lunch at alturas maya credit card',
        '-500 food gcash',
        'spent 150 on coffee gcash',
        'can you add 175 maribank food?',
        'coffee 120',
        'grab 245',
        'paid 200 birthday card gcash',
        'paid 500 gift card',
        'paid 300 sim card',
        'paid 250 debit card',
      ]) {
        expect(
          shouldRouteToAdvisorTools(
            text,
            upcomingBillNames: bills,
            outstandingReceivableNames: receivables,
            creditAccountNames: cards,
            liquidAccountNames: liquid,
          ),
          isFalse,
          reason: text,
        );
      }

      // When a user has zero credit accounts (`hasCreditAccounts: false`),
      // generic `<bank> card` phrasing stays on the ledger quick-log path.
      expect(
        shouldRouteToAdvisorTools(
          'paid 5000 bpi card',
          liquidAccountNames: const ['BPI'],
          hasCreditAccounts: false,
        ),
        isFalse,
      );
    });
  });
}
