/// Pure Dart lightweight fuzzy name matcher for named transit tickets.
///
/// Handles Indian ticket casing & initials (e.g. "KARTHIK R" <-> "Karthik Rao")
/// using normalized token overlap, initial matching, and Levenshtein similarity.
/// Zero Flutter UI imports.
library;

import 'dart:math' as math;

/// Result of matching one extracted passenger name to a session participant.
class FuzzyMatchResult {
  const new({
    required this.participantId,
    required this.score,
    required this.isHighConfidence,
  });

  final String participantId;
  final int score;
  final bool isHighConfidence;
}

/// Pure fuzzy name matching engine.
abstract final class FuzzyNameMatcher {
  static const int highConfidenceThreshold = 80;
  static const int minAmbiguityMargin = 10;

  static final RegExp _titlePrefixRe = RegExp(
    r'^(?:mr|mrs|ms|miss|dr|shri|smt|prof|master)\.?\s+',
    caseSensitive: false,
  );
  static final RegExp _nonAlphaSpaceRe = RegExp(r'[^a-z0-9\s]+');
  static final RegExp _whitespaceRe = RegExp(r'\s+');

  /// Normalizes a display name into lowercase ASCII alphanumeric words.
  static String normalize(String raw) {
    var s = raw.trim().toLowerCase();
    s = s.replaceFirst(_titlePrefixRe, '');
    s = s.replaceAll(_nonAlphaSpaceRe, ' ');
    return s.replaceAll(_whitespaceRe, ' ').trim();
  }

  /// Computes a similarity score in `0..100` between two names.
  static int scoreNames(String a, String b) {
    final na = normalize(a);
    final nb = normalize(b);
    if (na.isEmpty || nb.isEmpty) {
      return 0;
    }
    if (na == nb) {
      return 100;
    }
    final tokensA = na.split(' ');
    final tokensB = nb.split(' ');
    final tokenScore = _tokenMatchScore(tokensA, tokensB);
    final editScore = _levenshteinScore(na, nb);
    return math.max(tokenScore, editScore);
  }

  /// Greedily matches passenger names to unique candidates when high-confidence.
  ///
  /// Returns a map from passenger index -> [FuzzyMatchResult] for confident matches only.
  static Map<int, FuzzyMatchResult> matchPassengers({
    required List<String> passengerNames,
    required List<({String id, String displayName})> candidates,
  }) {
    if (passengerNames.isEmpty || candidates.isEmpty) {
      return const <int, FuzzyMatchResult>{};
    }

    final scored = <({int paxIndex, String candidateId, int score})>[];
    final unambiguous = <int, int>{};

    for (var i = 0; i < passengerNames.length; i++) {
      final name = passengerNames[i];
      if (normalize(name).isEmpty) {
        continue;
      }
      final rowScores = <({String id, int score})>[
        for (final c in candidates)
          (id: c.id, score: scoreNames(name, c.displayName)),
      ]..sort((x, y) => y.score.compareTo(x.score));

      final best = rowScores.first;
      final secondScore = rowScores.length > 1 ? rowScores[1].score : 0;
      if (best.score >= highConfidenceThreshold &&
          (best.score - secondScore) >= minAmbiguityMargin) {
        unambiguous[i] = best.score;
        for (final r in rowScores) {
          if (r.score >= highConfidenceThreshold) {
            scored.add((paxIndex: i, candidateId: r.id, score: r.score));
          }
        }
      }
    }

    scored.sort((x, y) => y.score.compareTo(x.score));
    final usedPax = <int>{};
    final usedCandidates = <String>{};
    final matches = <int, FuzzyMatchResult>{};

    for (final s in scored) {
      if (usedPax.contains(s.paxIndex) ||
          usedCandidates.contains(s.candidateId)) {
        continue;
      }
      usedPax.add(s.paxIndex);
      usedCandidates.add(s.candidateId);
      matches[s.paxIndex] = FuzzyMatchResult(
        participantId: s.candidateId,
        score: s.score,
        isHighConfidence: true,
      );
    }
    return matches;
  }

  static int _tokenMatchScore(List<String> a, List<String> b) {
    final shorter = a.length <= b.length ? a : b;
    final longer = a.length <= b.length ? b : a;
    if (shorter.isEmpty || longer.isEmpty) {
      return 0;
    }

    var matchedPoints = 0;
    final usedLonger = <int>{};
    for (final st in shorter) {
      var bestToken = 0;
      var bestIdx = -1;
      for (var j = 0; j < longer.length; j++) {
        if (usedLonger.contains(j)) {
          continue;
        }
        final lt = longer[j];
        final pts = _singleTokenScore(st, lt);
        if (pts > bestToken) {
          bestToken = pts;
          bestIdx = j;
        }
      }
      if (bestIdx >= 0 && bestToken > 0) {
        usedLonger.add(bestIdx);
        matchedPoints += bestToken;
      }
    }

    final avg = matchedPoints ~/ shorter.length;
    // Slight penalty if candidate has extra unmatched tokens beyond one initial/middle name.
    final extraTokens = longer.length - shorter.length;
    if (extraTokens >= 2) {
      return math.max(0, avg - (extraTokens * 8));
    }
    return avg;
  }

  static int _singleTokenScore(String a, String b) {
    if (a == b) {
      return 100;
    }
    if (a.length == 1 && b.startsWith(a)) {
      return 85;
    }
    if (b.length == 1 && a.startsWith(b)) {
      return 85;
    }
    final lev = _levenshteinScore(a, b);
    return lev >= 75 ? lev : 0;
  }

  static int _levenshteinScore(String a, String b) {
    final maxLen = math.max(a.length, b.length);
    if (maxLen == 0) {
      return 100;
    }
    final dist = _levenshteinDistance(a, b);
    return ((maxLen - dist) * 100) ~/ maxLen;
  }

  static int _levenshteinDistance(String a, String b) {
    final m = a.length;
    final n = b.length;
    var prev = List<int>.generate(n + 1, (i) => i);
    var curr = List<int>.filled(n + 1, 0);

    for (var i = 1; i <= m; i++) {
      curr[0] = i;
      final ca = a.codeUnitAt(i - 1);
      for (var j = 1; j <= n; j++) {
        final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        curr[j] = math.min(del, math.min(ins, sub));
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }
}
