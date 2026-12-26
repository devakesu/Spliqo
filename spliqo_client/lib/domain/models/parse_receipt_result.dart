import 'package:flutter/foundation.dart';
import 'package:spliqo/domain/models/session.dart';

/// How the host entered the Food Bill form.
enum FoodBillEntryMode { manual, cameraScan, galleryImage, pdfImport }

/// Pre-expansion grouped line item returned by AI parsing so the form
/// can display and edit a single row with a quantity stepper.
@immutable
class ParsedGroupItemModel {
  const new({
    required this.name,
    required this.quantity,
    required this.unitPricePaise,
    required this.lineTotalPaise,
  });

  factory fromJson(Map<String, dynamic> json) {
    return ParsedGroupItemModel(
      name: json['name'] as String,
      quantity: json['quantity'] as int? ?? 1,
      unitPricePaise: json['unit_price_paise'] as int,
      lineTotalPaise: json['line_total_paise'] as int,
    );
  }

  final String name;
  final int quantity;
  final int unitPricePaise;
  final int lineTotalPaise;
}

/// Typed response from `POST /v1/sessions/parse`.
@immutable
class ParseReceiptResult {
  const new({
    required this.session,
    this.needsReview = true,
    this.flags = const [],
    this.parsedItems = const [],
    this.detectedGstBps,
    this.modelId,
  });

  factory fromJson(Map<String, dynamic> json) {
    final sessionMap = json['session'] as Map<String, dynamic>;
    final flagsList = (json['flags'] as List<dynamic>? ?? const <dynamic>[])
        .map((f) => f as String)
        .toList();
    final groupedList =
        (json['parsed_items'] as List<dynamic>? ?? const <dynamic>[])
            .map(
              (item) =>
                  ParsedGroupItemModel.fromJson(item as Map<String, dynamic>),
            )
            .toList();

    return ParseReceiptResult(
      session: SessionModel.fromJson(sessionMap),
      needsReview: json['needs_review'] as bool? ?? true,
      flags: flagsList,
      parsedItems: groupedList,
      detectedGstBps: json['detected_gst_bps'] as int?,
      modelId: json['model_id'] as String?,
    );
  }

  final SessionModel session;
  final bool needsReview;
  final List<String> flags;
  final List<ParsedGroupItemModel> parsedItems;
  final int? detectedGstBps;
  final String? modelId;
}

/// Editable line item used inside the Food Bill form.
///
/// MONEY: All amounts are exact integer paise.
@immutable
class FoodDraftLineItem {
  const new({
    required this.localId,
    required this.name,
    required this.quantity,
    required this.unitPricePaise,
    this.overrideLineTotalPaise,
  });

  final String localId;
  final String name;
  final int quantity;
  final int unitPricePaise;

  /// Optional printed line total (e.g. from AI when `lineTotal != unit * qty`).
  /// Cleared as soon as the user edits unit price or quantity.
  final int? overrideLineTotalPaise;

  int get lineTotalPaise =>
      overrideLineTotalPaise ?? (unitPricePaise * quantity);

  FoodDraftLineItem copyWith({
    String? name,
    int? quantity,
    int? unitPricePaise,
    int? overrideLineTotalPaise,
    bool clearOverride = false,
  }) {
    return FoodDraftLineItem(
      localId: localId,
      name: name ?? this.name,
      quantity: quantity ?? this.quantity,
      unitPricePaise: unitPricePaise ?? this.unitPricePaise,
      overrideLineTotalPaise: clearOverride
          ? null
          : (overrideLineTotalPaise ?? this.overrideLineTotalPaise),
    );
  }
}

/// Route arguments passed when opening the Food Bill form screen.
@immutable
class FoodBillRouteArgs {
  const new({
    required this.mode,
    this.initialSession,
    this.initialParsedResult,
    this.category = 'food',
    this.eventId,
    this.eventTitle,
  });

  final FoodBillEntryMode mode;
  final SessionModel? initialSession;
  final ParseReceiptResult? initialParsedResult;
  final String category;
  final String? eventId;
  final String? eventTitle;
}
