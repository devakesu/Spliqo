import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/domain/others/debt_simplifier.dart';

void main() {
  group('Shared debt simplification vectors', () {
    final file = File('../shared/debt_simplification_vectors.json');
    final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final vectors = (decoded['vectors'] as List<dynamic>)
        .cast<Map<String, dynamic>>();

    for (final v in vectors) {
      test('vector: ${v['name']}', () {
        final rawNet = v['net_balances_paise'] as Map<String, dynamic>;
        final net = {for (final e in rawNet.entries) e.key: e.value as int};
        final expected = (v['expected_transfers'] as List<dynamic>)
            .cast<Map<String, dynamic>>()
            .map(
              (t) => DebtTransfer(
                fromId: t['from_id'] as String,
                toId: t['to_id'] as String,
                amountPaise: t['amount_paise'] as int,
              ),
            )
            .toList();

        expect(simplifyDebts(net), expected);
      });
    }
  });

  group('Debt simplifier invariants', () {
    test('rejects unbalanced ledger', () {
      expect(() => simplifyDebts({'a': 100, 'b': -99}), throwsArgumentError);
    });

    test(
      'randomised property checks preserve net balances and <= N-1 bound',
      () {
        final rng = Random(42);
        for (var trial = 0; trial < 80; trial++) {
          final n = 2 + rng.nextInt(28);
          final ids = [
            for (var i = 0; i < n; i++)
              '00000000-0000-0000-0000-${i.toRadixString(16).padLeft(12, '0')}',
          ];
          final paid = [for (var i = 0; i < n; i++) rng.nextInt(500000)];
          final total = paid.fold<int>(0, (acc, v) => acc + v);
          final base = total ~/ n;
          final rem = total % n;
          final net = <String, int>{
            for (var i = 0; i < n; i++)
              ids[i]: paid[i] - (base + (i < rem ? 1 : 0)),
          };
          final transfers = simplifyDebts(net);
          final nonZero = net.values.where((v) => v != 0).length;
          expect(transfers.length, lessThanOrEqualTo(max(0, nonZero - 1)));

          final delta = <String, int>{for (final id in ids) id: 0};
          for (final t in transfers) {
            expect(t.amountPaise, greaterThan(0));
            expect(t.fromId, isNot(equals(t.toId)));
            delta[t.fromId] = delta[t.fromId]! - t.amountPaise;
            delta[t.toId] = delta[t.toId]! + t.amountPaise;
          }
          expect(delta, net);
        }
      },
    );

    test('pairwise nets opposite flows', () {
      final transfers = computePairwiseTransfers([
        {'a': 1000, 'b': -1000},
        {'a': -400, 'b': 400},
      ]);
      expect(transfers, [
        const DebtTransfer(fromId: 'b', toId: 'a', amountPaise: 600),
      ]);
    });

    test('computeCasualShares handles all 4 modes', () {
      expect(
        computeCasualShares(
          totalPaise: 1000,
          mode: CasualSplitMode.equal,
          values: {'a': 0, 'b': 0, 'c': 0},
        ),
        {'a': 334, 'b': 333, 'c': 333},
      );
      expect(
        computeCasualShares(
          totalPaise: 1000,
          mode: CasualSplitMode.ratio,
          values: {'a': 2, 'b': 1, 'c': 1},
        ),
        {'a': 500, 'b': 250, 'c': 250},
      );
      expect(
        computeCasualShares(
          totalPaise: 10000,
          mode: CasualSplitMode.percentage,
          values: {'a': 5000, 'b': 3000, 'c': 2000},
        ),
        {'a': 5000, 'b': 3000, 'c': 2000},
      );
      expect(
        computeCasualShares(
          totalPaise: 1500,
          mode: CasualSplitMode.exactPaise,
          values: {'a': 1000, 'b': 500, 'c': 0},
        ),
        {'a': 1000, 'b': 500, 'c': 0},
      );
      expect(
        () => computeCasualShares(
          totalPaise: 1000,
          mode: CasualSplitMode.percentage,
          values: {'a': 9999, 'b': 0},
        ),
        throwsArgumentError,
      );
    });
  });
}
