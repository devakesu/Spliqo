/// Pure integer-paise debt simplification & casual split engine for Spliqo.
///
/// Zero Flutter UI imports, zero I/O, zero floats, zero randomness.
/// Validated against `shared/debt_simplification_vectors.json` alongside Python.
library;

import 'package:spliqo/domain/allocation/allocation.dart';

const int kMaxEventTotalPaise = 500000000;
const int kMaxCasualWeight = 100000;
const int kPercentageBasisPointsTotal = 10000;

enum CasualSplitMode {
  equal,
  ratio,
  percentage,
  exactPaise;

  String toApiString() {
    switch (this) {
      case CasualSplitMode.equal:
        return 'equal';
      case CasualSplitMode.ratio:
        return 'ratio';
      case CasualSplitMode.percentage:
        return 'percentage';
      case CasualSplitMode.exactPaise:
        return 'exact_paise';
    }
  }

  static CasualSplitMode fromString(String value) {
    switch (value.toLowerCase()) {
      case 'ratio':
        return CasualSplitMode.ratio;
      case 'percentage':
        return CasualSplitMode.percentage;
      case 'exact_paise':
        return CasualSplitMode.exactPaise;
      default:
        return CasualSplitMode.equal;
    }
  }
}

class DebtTransfer {
  const new({
    required this.fromId,
    required this.toId,
    required this.amountPaise,
  });

  final String fromId;
  final String toId;
  final int amountPaise;

  @override
  // Pure Dart value object: all fields are final; avoids importing Flutter/meta here.
  // ignore: avoid_equals_and_hash_code_on_mutable_classes
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DebtTransfer &&
          fromId == other.fromId &&
          toId == other.toId &&
          amountPaise == other.amountPaise;

  @override
  // Pure Dart value object: all fields are final; avoids importing Flutter/meta here.
  // ignore: avoid_equals_and_hash_code_on_mutable_classes
  int get hashCode => Object.hash(fromId, toId, amountPaise);
}

void _validateNetBalances(Map<String, int> netBalancesPaise) {
  var sum = 0;
  for (final amt in netBalancesPaise.values) {
    sum += amt;
  }
  if (sum != 0) {
    throw ArgumentError('unbalanced_ledger');
  }
}

List<DebtTransfer> _exactOneToOnePass(
  Map<String, int> debtors,
  Map<String, int> creditors,
) {
  final transfers = <DebtTransfer>[];
  final sortedDebtors = debtors.keys.toList()..sort();
  final sortedCreditors = creditors.keys.toList()..sort();

  for (final dId in sortedDebtors) {
    final dAmt = debtors[dId] ?? 0;
    if (dAmt == 0) {
      continue;
    }
    String? matchC;
    for (final cId in sortedCreditors) {
      if ((creditors[cId] ?? 0) == dAmt) {
        matchC = cId;
        break;
      }
    }
    if (matchC == null) {
      continue;
    }
    transfers.add(DebtTransfer(fromId: dId, toId: matchC, amountPaise: dAmt));
    debtors[dId] = 0;
    creditors[matchC] = 0;
  }
  return transfers;
}

class _BalanceEntry {
  new(this.id, this.amount);
  final String id;
  int amount;
}

List<DebtTransfer> _greedySettlePass(
  Map<String, int> debtors,
  Map<String, int> creditors,
) {
  final remDebtors = [
    for (final e in debtors.entries)
      if (e.value > 0) _BalanceEntry(e.key, e.value),
  ];
  final remCreditors = [
    for (final e in creditors.entries)
      if (e.value > 0) _BalanceEntry(e.key, e.value),
  ];
  final transfers = <DebtTransfer>[];

  int compareDescAmtAscId(_BalanceEntry a, _BalanceEntry b) {
    final byAmt = b.amount.compareTo(a.amount);
    return byAmt != 0 ? byAmt : a.id.compareTo(b.id);
  }

  while (remDebtors.isNotEmpty && remCreditors.isNotEmpty) {
    remDebtors.sort(compareDescAmtAscId);
    remCreditors.sort(compareDescAmtAscId);

    final d = remDebtors.first;
    final c = remCreditors.first;
    final settled = d.amount < c.amount ? d.amount : c.amount;

    transfers.add(DebtTransfer(fromId: d.id, toId: c.id, amountPaise: settled));

    if (d.amount == settled) {
      remDebtors.removeAt(0);
    } else {
      d.amount -= settled;
    }

    if (c.amount == settled) {
      remCreditors.removeAt(0);
    } else {
      c.amount -= settled;
    }
  }
  return transfers;
}

void _assertTransferInvariants(
  Map<String, int> netBalancesPaise,
  List<DebtTransfer> transfers, {
  required bool checkMinEdges,
}) {
  final delta = <String, int>{for (final k in netBalancesPaise.keys) k: 0};
  for (final t in transfers) {
    if (t.amountPaise <= 0) {
      throw StateError('non_positive_transfer');
    }
    if (t.fromId == t.toId) {
      throw StateError('self_transfer');
    }
    delta[t.fromId] = (delta[t.fromId] ?? 0) - t.amountPaise;
    delta[t.toId] = (delta[t.toId] ?? 0) + t.amountPaise;
  }
  for (final entry in netBalancesPaise.entries) {
    if (delta[entry.key] != entry.value) {
      throw StateError('net_conservation_failed');
    }
  }
  if (checkMinEdges) {
    final nonZero = netBalancesPaise.values.where((v) => v != 0).length;
    final maxAllowed = nonZero > 0 ? nonZero - 1 : 0;
    if (transfers.length > maxAllowed) {
      throw StateError('transfer_count_exceeds_bound');
    }
  }
}

/// MONEY: Collapses net integer-paise balances (`paid - consumed`) into at most N-1 transfers.
List<DebtTransfer> simplifyDebts(Map<String, int> netBalancesPaise) {
  _validateNetBalances(netBalancesPaise);
  final debtors = <String, int>{
    for (final e in netBalancesPaise.entries)
      if (e.value < 0) e.key: -e.value,
  };
  final creditors = <String, int>{
    for (final e in netBalancesPaise.entries)
      if (e.value > 0) e.key: e.value,
  };
  if (debtors.isEmpty && creditors.isEmpty) {
    return const <DebtTransfer>[];
  }
  final transfers = _exactOneToOnePass(debtors, creditors)
    ..addAll(_greedySettlePass(debtors, creditors));
  _assertTransferInvariants(netBalancesPaise, transfers, checkMinEdges: true);
  return transfers;
}

/// MONEY: Direct netted pairwise transfers across sessions without cross-person simplification.
List<DebtTransfer> computePairwiseTransfers(
  List<Map<String, int>> sessionNets,
) {
  final directed = <String, int>{};
  final combinedNet = <String, int>{};
  final edgeKeys = <String, (String, String)>{};

  for (final net in sessionNets) {
    _validateNetBalances(net);
    for (final e in net.entries) {
      combinedNet[e.key] = (combinedNet[e.key] ?? 0) + e.value;
    }
    for (final t in simplifyDebts(net)) {
      final k = '${t.fromId}\u0000${t.toId}';
      directed[k] = (directed[k] ?? 0) + t.amountPaise;
      edgeKeys[k] = (t.fromId, t.toId);
    }
  }

  final seen = <String>{};
  final transfers = <DebtTransfer>[];
  final sortedKeys = directed.keys.toList()..sort();
  for (final k in sortedKeys) {
    final pair = edgeKeys[k]!;
    final u = pair.$1;
    final v = pair.$2;
    final a = u.compareTo(v) < 0 ? u : v;
    final b = u.compareTo(v) < 0 ? v : u;
    final canon = '$a\u0000$b';
    if (!seen.add(canon)) {
      continue;
    }
    final fwd = directed['$a\u0000$b'] ?? 0;
    final bwd = directed['$b\u0000$a'] ?? 0;
    final netAmt = fwd - bwd;
    if (netAmt > 0) {
      transfers.add(DebtTransfer(fromId: a, toId: b, amountPaise: netAmt));
    } else if (netAmt < 0) {
      transfers.add(DebtTransfer(fromId: b, toId: a, amountPaise: -netAmt));
    }
  }

  transfers.sort((a, b) {
    final byAmt = b.amountPaise.compareTo(a.amountPaise);
    if (byAmt != 0) {
      return byAmt;
    }
    final byFrom = a.fromId.compareTo(b.fromId);
    return byFrom != 0 ? byFrom : a.toId.compareTo(b.toId);
  });
  _assertTransferInvariants(combinedNet, transfers, checkMinEdges: false);
  return transfers;
}

/// MONEY: Exact integer-paise shares for Equal, Ratio, Basis-Point %, and Exact ₹ modes.
Map<String, int> computeCasualShares({
  required int totalPaise,
  required CasualSplitMode mode,
  required Map<String, int> values,
}) {
  if (totalPaise < 1 || totalPaise > maxReceiptTotalPaise) {
    throw ArgumentError('invalid_total_paise');
  }
  if (values.isEmpty) {
    throw ArgumentError('no_split_members');
  }
  for (final v in values.values) {
    if (v < 0) {
      throw ArgumentError('invalid_share_value');
    }
  }

  Map<String, int> shares;
  switch (mode) {
    case CasualSplitMode.equal:
      shares = splitExact(totalPaise, {for (final k in values.keys) k: 1});
    case CasualSplitMode.ratio:
      var sum = 0;
      for (final v in values.values) {
        if (v > kMaxCasualWeight) {
          throw ArgumentError('weight_out_of_range');
        }
        sum += v;
      }
      if (sum <= 0) {
        throw ArgumentError('weights_sum_must_be_positive');
      }
      shares = splitExact(totalPaise, Map<String, int>.from(values));
    case CasualSplitMode.percentage:
      final sum = values.values.fold<int>(0, (acc, v) => acc + v);
      if (sum != kPercentageBasisPointsTotal) {
        throw ArgumentError('percentages_must_sum_to_10000_bps');
      }
      shares = splitExact(totalPaise, Map<String, int>.from(values));
    case CasualSplitMode.exactPaise:
      final sum = values.values.fold<int>(0, (acc, v) => acc + v);
      if (sum != totalPaise) {
        throw ArgumentError('exact_shares_do_not_match_total');
      }
      shares = Map<String, int>.from(values);
  }

  final checkSum = shares.values.fold<int>(0, (acc, v) => acc + v);
  if (checkSum != totalPaise) {
    throw StateError('casual_split_sum_invariant_failed');
  }
  return shares;
}
