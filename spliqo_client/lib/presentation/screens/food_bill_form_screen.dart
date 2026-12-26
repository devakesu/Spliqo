import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/app_logger.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/data/repositories/others_repository.dart';
import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_field.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/food_bill_item_card.dart';
import 'package:spliqo/presentation/widgets/receipt_preview_dialog.dart';
import 'package:spliqo/presentation/widgets/receipt_scanning_view.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:uuid/uuid.dart';

enum _GstInputMode { slab, customPercent, exactAmount }

enum _StatusState { saving, error, saved, unsaved }

const int _maxBillMetadataEntries = 30;
const int _maxBillMetadataKeyLen = 60;
const int _maxBillMetadataValueLen = 200;
const Duration _autosaveDebounceDuration = Duration(milliseconds: 320);

bool _mapsEqual(Map<String, String> a, Map<String, String> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

bool _expandedItemsEqual(
  List<Map<String, Object>> a,
  List<Map<String, Object>> b,
) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    final rowA = a[i];
    final rowB = b[i];
    if (rowA['name'] != rowB['name'] ||
        rowA['price_paise'] != rowB['price_paise'] ||
        rowA['position'] != rowB['position']) {
      return false;
    }
  }
  return true;
}

class _DraftSyncedSnapshot {
  const new({
    required this.title,
    required this.subtotalPaise,
    required this.taxPaise,
    required this.serviceChargePaise,
    required this.discountPaise,
    required this.roundOffPaise,
    required this.totalPaise,
    required this.billMetadata,
    required this.expandedItems,
  });

  final String title;
  final int subtotalPaise;
  final int taxPaise;
  final int serviceChargePaise;
  final int discountPaise;
  final int roundOffPaise;
  final int totalPaise;
  final Map<String, String> billMetadata;
  final List<Map<String, Object>> expandedItems;

  _DraftSyncedSnapshot copyWith({
    String? title,
    int? subtotalPaise,
    int? taxPaise,
    int? serviceChargePaise,
    int? discountPaise,
    int? roundOffPaise,
    int? totalPaise,
    Map<String, String>? billMetadata,
    List<Map<String, Object>>? expandedItems,
  }) {
    return _DraftSyncedSnapshot(
      title: title ?? this.title,
      subtotalPaise: subtotalPaise ?? this.subtotalPaise,
      taxPaise: taxPaise ?? this.taxPaise,
      serviceChargePaise: serviceChargePaise ?? this.serviceChargePaise,
      discountPaise: discountPaise ?? this.discountPaise,
      roundOffPaise: roundOffPaise ?? this.roundOffPaise,
      totalPaise: totalPaise ?? this.totalPaise,
      billMetadata: billMetadata ?? this.billMetadata,
      expandedItems: expandedItems ?? this.expandedItems,
    );
  }
}

class _MetadataFieldEntry {
  new({
    required this.localId,
    required String keyText,
    required String valueText,
    required this.isCustomKey,
    required this._onBlur,
  }) : keyController = TextEditingController(text: keyText),
       valueController = TextEditingController(text: valueText),
       keyFocusNode = FocusNode(),
       valueFocusNode = FocusNode() {
    keyFocusNode.addListener(_handleKeyFocusChange);
    valueFocusNode.addListener(_handleValueFocusChange);
  }

  final String localId;
  final TextEditingController keyController;
  final TextEditingController valueController;
  final FocusNode keyFocusNode;
  final FocusNode valueFocusNode;
  final bool isCustomKey;
  final VoidCallback _onBlur;

  void _handleKeyFocusChange() {
    if (!keyFocusNode.hasFocus) {
      _onBlur();
    }
  }

  void _handleValueFocusChange() {
    if (!valueFocusNode.hasFocus) {
      _onBlur();
    }
  }

  void dispose() {
    keyFocusNode.removeListener(_handleKeyFocusChange);
    valueFocusNode.removeListener(_handleValueFocusChange);
    keyFocusNode.dispose();
    valueFocusNode.dispose();
    keyController.dispose();
    valueController.dispose();
  }
}

/// Core Food Bill form supporting:
/// - Manual itemized entry with animated quantity steppers, GST %, and adjustments
/// - Native multi-page document scanner -> Gemini Vision -> auto-filled saved draft
/// - Single gallery image / PDF bill import -> Gemini Vision -> auto-filled saved draft
///
/// MONEY: All arithmetic uses exact integer paise and integer basis points (bps).
class FoodBillFormScreen extends ConsumerStatefulWidget {
  const new({
    required this.args,
    this.captureService = const ReceiptCaptureService(),
    super.key,
  });

  final FoodBillRouteArgs args;
  final ReceiptCaptureService captureService;

  @override
  ConsumerState<FoodBillFormScreen> createState() => _FoodBillFormScreenState();
}

class _FoodBillFormScreenState extends ConsumerState<FoodBillFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _uuid = const Uuid();

  late final TextEditingController _titleController;
  late final TextEditingController _customCgstPercentController;
  late final TextEditingController _customSgstPercentController;
  late final TextEditingController _exactGstAmountController;
  late final TextEditingController _serviceChargeController;
  late final TextEditingController _discountController;
  late final TextEditingController _roundOffController;

  late final FocusNode _titleFocusNode;
  late final FocusNode _customCgstFocusNode;
  late final FocusNode _customSgstFocusNode;
  late final FocusNode _exactGstFocusNode;
  late final FocusNode _serviceChargeFocusNode;
  late final FocusNode _discountFocusNode;
  late final FocusNode _roundOffFocusNode;

  final List<FoodDraftLineItem> _items = [];
  final Map<String, TextEditingController> _nameControllers = {};
  final Map<String, TextEditingController> _priceControllers = {};
  final Map<String, FocusNode> _nameFocusNodes = {};
  final Map<String, FocusNode> _priceFocusNodes = {};
  final List<_MetadataFieldEntry> _metadataEntries = [];

  int _localSeq = 0;
  int _metaSeq = 0;

  // Saved draft state & single-flight auto-sync coordinator
  String? _savedSessionId;
  int? _savedRevision;
  _DraftSyncedSnapshot? _lastSyncedSnapshot;
  bool _hasUnsavedChanges = false;
  bool _isSyncInFlight = false;
  bool _syncQueuedAfterInFlight = false;
  bool _isContinuing = false;
  bool _isDeleting = false;
  bool _wasDeleted = false;
  bool _isDisposing = false;
  bool _isConfirmingPop = false;
  String? _syncError;
  bool _isRevisionConflict = false;
  Timer? _autosaveDebounceTimer;
  Completer<void>? _activeSyncCompleter;
  bool _aiAutoFilled = false;
  bool _hasAttemptedValidation = false;
  List<String> _parseFlags = const [];
  String? _formError;

  // Scanning / AI state
  bool _isScanning = false;
  int _scanStage = 0;
  String? _scanError;
  ReceiptUploadBundle? _capturedBundle;

  // GST state (pure integer bps or exact paise)
  _GstInputMode _gstMode = _GstInputMode.slab;
  int _selectedGstBps = 500; // Default 5% restaurant GST
  int _exactGstPaise = 0;

  // Optional adjustments
  bool _showServiceCharge = false;
  bool _showDiscount = false;
  bool _showRoundOff = false;
  int _serviceChargePaise = 0;
  int _discountPaise = 0;
  int _roundOffMagnitudePaise = 0;
  bool _roundOffNegative = false;

  // Derived pure-integer totals
  int get _totalUnitCount => _items.fold<int>(0, (sum, i) => sum + i.quantity);

  int get _subtotalPaise =>
      _items.fold<int>(0, (sum, i) => sum + i.lineTotalPaise);

  int get _customCgstBps =>
      PaiseParser.parsePercentToBps(_customCgstPercentController.text) ?? 0;

  int get _customSgstBps =>
      PaiseParser.parsePercentToBps(_customSgstPercentController.text) ?? 0;

  int get _effectiveGstBps {
    switch (_gstMode) {
      case _GstInputMode.slab:
        return _selectedGstBps;
      case _GstInputMode.customPercent:
        return (_customCgstBps + _customSgstBps).clamp(0, maxGstBps);
      case _GstInputMode.exactAmount:
        return 0;
    }
  }

  int get _taxPaise {
    if (_gstMode == _GstInputMode.exactAmount) {
      return _exactGstPaise;
    }
    if (_gstMode == _GstInputMode.customPercent) {
      final cgst = PaiseParser.calculatePercentagePaise(
        basePaise: _subtotalPaise,
        bps: _customCgstBps,
      );
      final sgst = PaiseParser.calculatePercentagePaise(
        basePaise: _subtotalPaise,
        bps: _customSgstBps,
      );
      return cgst + sgst;
    }
    return PaiseParser.calculatePercentagePaise(
      basePaise: _subtotalPaise,
      bps: _effectiveGstBps,
    );
  }

  int get _signedRoundOffPaise =>
      _roundOffNegative ? -_roundOffMagnitudePaise : _roundOffMagnitudePaise;

  int get _totalPaise =>
      _subtotalPaise +
      _taxPaise +
      _serviceChargePaise -
      _discountPaise +
      _signedRoundOffPaise;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
    _customCgstPercentController = TextEditingController();
    _customSgstPercentController = TextEditingController();
    _exactGstAmountController = TextEditingController();
    _serviceChargeController = TextEditingController();
    _discountController = TextEditingController();
    _roundOffController = TextEditingController();

    _titleFocusNode = _createBlurFocusNode();
    _customCgstFocusNode = _createBlurFocusNode();
    _customSgstFocusNode = _createBlurFocusNode();
    _exactGstFocusNode = _createBlurFocusNode();
    _serviceChargeFocusNode = _createBlurFocusNode();
    _discountFocusNode = _createBlurFocusNode();
    _roundOffFocusNode = _createBlurFocusNode();

    final initialParsed = widget.args.initialParsedResult;
    final initialSession = widget.args.initialSession;
    if (initialParsed != null) {
      final grouped = initialParsed.parsedItems.isNotEmpty
          ? initialParsed.parsedItems.map((g) {
              final expected = g.unitPricePaise * g.quantity;
              return FoodDraftLineItem(
                localId: _nextLocalId(),
                name: g.name,
                quantity: g.quantity,
                unitPricePaise: g.unitPricePaise,
                overrideLineTotalPaise: expected == g.lineTotalPaise
                    ? null
                    : g.lineTotalPaise,
              );
            }).toList()
          : PaiseParser.groupExpandedBillItems(initialParsed.session.items);
      _applySession(
        session: initialParsed.session,
        groupedItems: grouped,
        detectedGstBps: initialParsed.detectedGstBps,
        flags: initialParsed.flags,
        fromAi: true,
      );
    } else if (initialSession != null) {
      _applySession(
        session: initialSession,
        groupedItems: PaiseParser.groupExpandedBillItems(initialSession.items),
        detectedGstBps: _inferStandardGstBps(initialSession),
        flags: const [],
        fromAi: false,
      );
    } else if (widget.args.mode == FoodBillEntryMode.manual) {
      _addEmptyItem(markDirty: false);
    } else {
      _isScanning = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_startCaptureAndParseFlow());
      });
    }
  }

  @override
  void dispose() {
    _isDisposing = true;
    _autosaveDebounceTimer?.cancel();
    _titleFocusNode.dispose();
    _customCgstFocusNode.dispose();
    _customSgstFocusNode.dispose();
    _exactGstFocusNode.dispose();
    _serviceChargeFocusNode.dispose();
    _discountFocusNode.dispose();
    _roundOffFocusNode.dispose();
    _titleController.dispose();
    _customCgstPercentController.dispose();
    _customSgstPercentController.dispose();
    _exactGstAmountController.dispose();
    _serviceChargeController.dispose();
    _discountController.dispose();
    _roundOffController.dispose();
    for (final c in _nameControllers.values) {
      c.dispose();
    }
    for (final c in _priceControllers.values) {
      c.dispose();
    }
    for (final n in _nameFocusNodes.values) {
      n.dispose();
    }
    for (final n in _priceFocusNodes.values) {
      n.dispose();
    }
    _clearMetadataControllers();
    super.dispose();
  }

  FocusNode _createBlurFocusNode() {
    final node = FocusNode();
    node.addListener(() {
      if (!node.hasFocus) {
        _onTextFieldBlur();
      }
    });
    return node;
  }

  void _onTextFieldBlur() {
    if (_isDisposing || !mounted || _isScanning) {
      return;
    }
    _scheduleAutoSave(immediate: true);
  }

  void _clearMetadataControllers() {
    for (final entry in _metadataEntries) {
      entry.dispose();
    }
    _metadataEntries.clear();
  }

  void _applyBillMetadata(Map<String, String> metadata) {
    _clearMetadataControllers();
    for (final pair in metadata.entries) {
      if (_metadataEntries.length >= _maxBillMetadataEntries) {
        break;
      }
      _metadataEntries.add(
        _MetadataFieldEntry(
          localId: 'meta_${_metaSeq++}',
          keyText: pair.key,
          valueText: pair.value,
          isCustomKey: false,
          onBlur: _onTextFieldBlur,
        ),
      );
    }
  }

  void _addCustomMetadataEntry() {
    if (_metadataEntries.length >= _maxBillMetadataEntries) {
      return;
    }
    setState(() {
      _metadataEntries.add(
        _MetadataFieldEntry(
          localId: 'meta_${_metaSeq++}',
          keyText: '',
          valueText: '',
          isCustomKey: true,
          onBlur: _onTextFieldBlur,
        ),
      );
      _hasUnsavedChanges = true;
    });
    unawaited(HapticFeedbackService.lightImpact());
  }

  void _removeMetadataEntry(int index) {
    setState(() {
      _metadataEntries.removeAt(index).dispose();
      _hasUnsavedChanges = true;
    });
    unawaited(HapticFeedbackService.lightImpact());
    _scheduleAutoSave(immediate: false);
  }

  Map<String, String> _collectBillMetadata() {
    final result = <String, String>{};
    for (final entry in _metadataEntries) {
      if (result.length >= _maxBillMetadataEntries) {
        break;
      }
      final key = entry.keyController.text.trim();
      final value = entry.valueController.text.trim();
      if (key.isEmpty) {
        continue;
      }
      result[key.length > _maxBillMetadataKeyLen
          ? key.substring(0, _maxBillMetadataKeyLen)
          : key] = value.length > _maxBillMetadataValueLen
          ? value.substring(0, _maxBillMetadataValueLen)
          : value;
    }
    return result;
  }

  void _clearItemControllers() {
    for (final c in _nameControllers.values) {
      c.dispose();
    }
    for (final c in _priceControllers.values) {
      c.dispose();
    }
    for (final n in _nameFocusNodes.values) {
      n.dispose();
    }
    for (final n in _priceFocusNodes.values) {
      n.dispose();
    }
    _nameControllers.clear();
    _priceControllers.clear();
    _nameFocusNodes.clear();
    _priceFocusNodes.clear();
    _items.clear();
  }

  String _nextLocalId() => 'item_${_localSeq++}';

  void _registerItem(FoodDraftLineItem item) {
    _items.add(item);
    _nameControllers[item.localId] = TextEditingController(text: item.name);
    _priceControllers[item.localId] = TextEditingController(
      text: item.unitPricePaise > 0
          ? PaiseParser.formatEditablePaise(item.unitPricePaise)
          : '',
    );
    _nameFocusNodes[item.localId] = _createBlurFocusNode();
    _priceFocusNodes[item.localId] = _createBlurFocusNode();
  }

  void _addEmptyItem({bool markDirty = true}) {
    if (_totalUnitCount >= maxItemsPerSession) {
      setState(() => _formError = AppStrings.foodBillItemCapError);
      return;
    }
    final newItem = FoodDraftLineItem(
      localId: _nextLocalId(),
      name: '',
      quantity: 1,
      unitPricePaise: 0,
    );
    setState(() {
      _registerItem(newItem);
      if (markDirty) {
        _hasUnsavedChanges = true;
      }
      _formError = null;
    });
    unawaited(HapticFeedbackService.lightImpact());
  }

  void _removeItem(int index) {
    if (_items.length <= 1) {
      return;
    }
    final removed = _items[index];
    final removedName = _nameControllers[removed.localId]?.text ?? removed.name;
    final removedPrice = _priceControllers[removed.localId]?.text ?? '';

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _items.removeAt(index);
      _nameControllers.remove(removed.localId)?.dispose();
      _priceControllers.remove(removed.localId)?.dispose();
      _nameFocusNodes.remove(removed.localId)?.dispose();
      _priceFocusNodes.remove(removed.localId)?.dispose();
      _hasUnsavedChanges = true;
      _formError = null;
    });

    unawaited(HapticFeedbackService.lightImpact());
    _scheduleAutoSave(immediate: false);
    SpliqoToast.info(
      context,
      AppStrings.foodBillDishRemoved,
      actionLabel: AppStrings.foodBillUndo,
      onAction: () {
        if (!mounted) {
          return;
        }
        setState(() {
          final restoreAt = index.clamp(0, _items.length);
          _items.insert(restoreAt, removed);
          _nameControllers[removed.localId] = TextEditingController(
            text: removedName,
          );
          _priceControllers[removed.localId] = TextEditingController(
            text: removedPrice,
          );
          _nameFocusNodes[removed.localId] = _createBlurFocusNode();
          _priceFocusNodes[removed.localId] = _createBlurFocusNode();
          _hasUnsavedChanges = true;
        });
        _scheduleAutoSave(immediate: false);
      },
    );
  }

  void _applySession({
    required SessionModel session,
    required List<FoodDraftLineItem> groupedItems,
    required int? detectedGstBps,
    required List<String> flags,
    required bool fromAi,
  }) {
    _clearItemControllers();
    _savedSessionId = session.id;
    _titleController.text = session.title;
    _aiAutoFilled = fromAi;
    _hasAttemptedValidation = false;
    _parseFlags = flags;
    _hasUnsavedChanges = false;
    _formError = null;

    if (groupedItems.isEmpty) {
      _registerItem(
        FoodDraftLineItem(
          localId: _nextLocalId(),
          name: '',
          quantity: 1,
          unitPricePaise: 0,
        ),
      );
    } else {
      // Clear existing items before applying session items.
      groupedItems.forEach(_registerItem);
    }

    // Configure GST mode cleanly in integer bps or exact paise
    if (detectedGstBps != null &&
        standardGstSlabsBps.contains(detectedGstBps)) {
      _gstMode = _GstInputMode.slab;
      _selectedGstBps = detectedGstBps;
    } else if (detectedGstBps != null) {
      _gstMode = _GstInputMode.customPercent;
      final halfBps = detectedGstBps ~/ 2;
      _customCgstPercentController.text = PaiseParser.formatBpsLabel(halfBps)
          .replaceAll('%', '');
      _customSgstPercentController.text = PaiseParser.formatBpsLabel(
        detectedGstBps - halfBps,
      ).replaceAll('%', '');
    } else {
      _gstMode = _GstInputMode.exactAmount;
      _exactGstPaise = session.taxPaise;
      _exactGstAmountController.text = PaiseParser.formatEditablePaise(
        session.taxPaise,
      );
    }

    // Configure optional adjustments
    _serviceChargePaise = session.serviceChargePaise;
    _showServiceCharge = session.serviceChargePaise > 0;
    _serviceChargeController.text = session.serviceChargePaise > 0
        ? PaiseParser.formatEditablePaise(session.serviceChargePaise)
        : '';

    _discountPaise = session.discountPaise;
    _showDiscount = session.discountPaise > 0;
    _discountController.text = session.discountPaise > 0
        ? PaiseParser.formatEditablePaise(session.discountPaise)
        : '';

    _roundOffNegative = session.roundOffPaise < 0;
    _roundOffMagnitudePaise = session.roundOffPaise.abs();
    _showRoundOff = session.roundOffPaise != 0;
    _roundOffController.text = session.roundOffPaise != 0
        ? PaiseParser.formatEditablePaise(_roundOffMagnitudePaise)
        : '';

    _applyBillMetadata(session.billMetadata);
    _savedRevision = session.revision;
    _syncError = null;
    _isRevisionConflict = false;
    _lastSyncedSnapshot = _captureCurrentSnapshot();
  }

  Future<void> _startCaptureAndParseFlow() async {
    setState(() {
      _isScanning = true;
      _scanStage = 0;
      _scanError = null;
    });

    try {
      final bundle = switch (widget.args.mode) {
        FoodBillEntryMode.cameraScan =>
          await widget.captureService.scanReceiptPages(),
        FoodBillEntryMode.galleryImage =>
          await widget.captureService.pickGalleryImage(),
        FoodBillEntryMode.pdfImport =>
          await widget.captureService.pickPdfReceipt(),
        FoodBillEntryMode.manual => null,
      };

      if (!mounted) {
        return;
      }

      if (bundle == null || bundle.documents.isEmpty) {
        Navigator.of(context).pop();
        return;
      }

      setState(() {
        _capturedBundle = bundle;
        _scanStage = 1;
      });

      final hostDisplayName = ref
          .read(authNotifierProvider)
          .user
          ?.displayName
          .trim();
      final effectiveHostName =
          (hostDisplayName != null && hostDisplayName.isNotEmpty)
          ? hostDisplayName
          : 'Host';

      final parseResult =
          (widget.args.category != 'food' ||
              (widget.args.eventId != null && widget.args.eventId!.isNotEmpty))
          ? await ref
                .read(othersRepositoryProvider)
                .parsePurchaseReceipt(
                  documents: bundle.documents,
                  hostDisplayName: effectiveHostName,
                  category: widget.args.category,
                  eventId: widget.args.eventId,
                  idempotencyKey: _uuid.v4(),
                )
          : await ref
                .read(sessionRepositoryProvider)
                .parseReceiptDocuments(
                  documents: bundle.documents,
                  hostDisplayName: effectiveHostName,
                  idempotencyKey: _uuid.v4(),
                );

      if (!mounted) {
        return;
      }

      setState(() => _scanStage = 2);

      final grouped = parseResult.parsedItems.isNotEmpty
          ? parseResult.parsedItems.map((g) {
              final expected = g.unitPricePaise * g.quantity;
              return FoodDraftLineItem(
                localId: _nextLocalId(),
                name: g.name,
                quantity: g.quantity,
                unitPricePaise: g.unitPricePaise,
                overrideLineTotalPaise: expected == g.lineTotalPaise
                    ? null
                    : g.lineTotalPaise,
              );
            }).toList()
          : PaiseParser.groupExpandedBillItems(parseResult.session.items);

      setState(() {
        _applySession(
          session: parseResult.session,
          groupedItems: grouped,
          detectedGstBps: parseResult.detectedGstBps,
          flags: parseResult.flags,
          fromAi: true,
        );
        _isScanning = false;
      });

      unawaited(HapticFeedbackService.impact());
      SpliqoToast.success(context, AppStrings.foodBillSavedSnackbar);
    } on Failure catch (f) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isScanning = false;
        _scanError = f.message;
      });
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'food_bill_process_receipt');
      if (!mounted) {
        return;
      }
      setState(() {
        _isScanning = false;
        _scanError = 'Could not process receipt. Please try again.';
      });
    }
  }

  void _switchToManualFallback() {
    _autosaveDebounceTimer?.cancel();
    setState(() {
      _scanError = null;
      _isScanning = false;
      _capturedBundle = null;
      _aiAutoFilled = false;
      _parseFlags = const [];
      _savedSessionId = null;
      _savedRevision = null;
      _lastSyncedSnapshot = null;
      _syncError = null;
      _isRevisionConflict = false;
      _clearItemControllers();
      _clearMetadataControllers();
      _registerItem(
        FoodDraftLineItem(
          localId: _nextLocalId(),
          name: '',
          quantity: 1,
          unitPricePaise: 0,
        ),
      );
      _gstMode = _GstInputMode.slab;
      _selectedGstBps = 500;
      _hasUnsavedChanges = false;
    });
  }

  _DraftSyncedSnapshot _captureCurrentSnapshot() {
    return _DraftSyncedSnapshot(
      title: _titleController.text.trim(),
      subtotalPaise: _subtotalPaise,
      taxPaise: _taxPaise,
      serviceChargePaise: _serviceChargePaise,
      discountPaise: _discountPaise,
      roundOffPaise: _signedRoundOffPaise,
      totalPaise: _totalPaise,
      billMetadata: _collectBillMetadata(),
      expandedItems: PaiseParser.expandDraftItemsForApi(_items),
    );
  }

  bool _areItemsValid() {
    return _items.isNotEmpty &&
        _totalUnitCount <= maxItemsPerSession &&
        _items.every(
          (item) => item.name.trim().isNotEmpty && item.unitPricePaise >= 1,
        );
  }

  bool _isCustomGstValid() {
    return !(_gstMode == _GstInputMode.customPercent &&
        (_customCgstBps + _customSgstBps) > maxGstBps);
  }

  bool _areExtrasValid() {
    if (_showServiceCharge &&
        (_serviceChargePaise <= 0 ||
            _serviceChargePaise > maxReceiptTotalPaise)) {
      return false;
    }
    if (_showDiscount) {
      if (_discountPaise <= 0 || _discountPaise > maxReceiptTotalPaise) {
        return false;
      }
      if (_subtotalPaise > 0 &&
          _discountPaise >= _subtotalPaise + _taxPaise + _serviceChargePaise) {
        return false;
      }
    }
    if (_showRoundOff &&
        (_roundOffMagnitudePaise <= 0 ||
            _roundOffMagnitudePaise > maxReceiptTotalPaise)) {
      return false;
    }
    return true;
  }

  bool _computeHasPendingDiff() {
    final synced = _lastSyncedSnapshot;
    if (_savedSessionId == null || synced == null) {
      return _hasUnsavedChanges;
    }
    final current = _captureCurrentSnapshot();
    return current.title != synced.title ||
        current.taxPaise != synced.taxPaise ||
        current.serviceChargePaise != synced.serviceChargePaise ||
        current.discountPaise != synced.discountPaise ||
        current.roundOffPaise != synced.roundOffPaise ||
        !_mapsEqual(current.billMetadata, synced.billMetadata) ||
        !_expandedItemsEqual(current.expandedItems, synced.expandedItems);
  }

  Map<String, dynamic> _buildPatchPayload(
    _DraftSyncedSnapshot current,
    _DraftSyncedSnapshot synced,
  ) {
    final patch = <String, dynamic>{};
    if (current.title != synced.title && current.title.isNotEmpty) {
      patch['title'] = current.title;
    }
    if (!_mapsEqual(current.billMetadata, synced.billMetadata)) {
      patch['bill_metadata'] = current.billMetadata;
    }
    if (!_expandedItemsEqual(current.expandedItems, synced.expandedItems) &&
        _areItemsValid()) {
      patch['items'] = current.expandedItems;
      patch['subtotal_paise'] = current.subtotalPaise;
    }
    if (current.taxPaise != synced.taxPaise && _isCustomGstValid()) {
      patch['tax_paise'] = current.taxPaise;
    }
    if (current.serviceChargePaise != synced.serviceChargePaise) {
      patch['service_charge_paise'] = current.serviceChargePaise;
    }
    if (current.discountPaise != synced.discountPaise) {
      patch['discount_paise'] = current.discountPaise;
    }
    if (current.roundOffPaise != synced.roundOffPaise) {
      patch['round_off_paise'] = current.roundOffPaise;
    }

    const monetaryKeys = <String>[
      'items',
      'subtotal_paise',
      'tax_paise',
      'service_charge_paise',
      'discount_paise',
      'round_off_paise',
    ];
    final hasMonetaryChange = monetaryKeys.any(patch.containsKey);
    if (hasMonetaryChange) {
      final projectedSubtotal = patch.containsKey('items')
          ? current.subtotalPaise
          : synced.subtotalPaise;
      final projectedTax = patch.containsKey('tax_paise')
          ? current.taxPaise
          : synced.taxPaise;
      final projectedService = patch.containsKey('service_charge_paise')
          ? current.serviceChargePaise
          : synced.serviceChargePaise;
      final projectedDiscount = patch.containsKey('discount_paise')
          ? current.discountPaise
          : synced.discountPaise;
      final projectedRoundOff = patch.containsKey('round_off_paise')
          ? current.roundOffPaise
          : synced.roundOffPaise;
      final projectedTotal =
          projectedSubtotal +
          projectedTax +
          projectedService -
          projectedDiscount +
          projectedRoundOff;
      if (projectedTotal >= 1 && projectedTotal <= maxReceiptTotalPaise) {
        patch['total_paise'] = projectedTotal;
      } else {
        monetaryKeys.forEach(patch.remove);
      }
    }

    return patch;
  }

  _DraftSyncedSnapshot _mergePatchIntoSnapshot(
    _DraftSyncedSnapshot synced,
    Map<String, dynamic> patch,
  ) {
    return synced.copyWith(
      title: patch.containsKey('title') ? patch['title'] as String : null,
      billMetadata: patch.containsKey('bill_metadata')
          ? Map<String, String>.from(
              patch['bill_metadata'] as Map<String, String>,
            )
          : null,
      expandedItems: patch.containsKey('items')
          ? List<Map<String, Object>>.from(
              patch['items'] as List<Map<String, Object>>,
            )
          : null,
      subtotalPaise: patch.containsKey('subtotal_paise')
          ? patch['subtotal_paise'] as int
          : null,
      taxPaise: patch.containsKey('tax_paise')
          ? patch['tax_paise'] as int
          : null,
      serviceChargePaise: patch.containsKey('service_charge_paise')
          ? patch['service_charge_paise'] as int
          : null,
      discountPaise: patch.containsKey('discount_paise')
          ? patch['discount_paise'] as int
          : null,
      roundOffPaise: patch.containsKey('round_off_paise')
          ? patch['round_off_paise'] as int
          : null,
      totalPaise: patch.containsKey('total_paise')
          ? patch['total_paise'] as int
          : null,
    );
  }

  void _scheduleAutoSave({required bool immediate}) {
    if (_isDisposing || !mounted || _isScanning || _isRevisionConflict) {
      return;
    }
    _autosaveDebounceTimer?.cancel();
    if (immediate) {
      unawaited(_flushPendingSave());
      return;
    }
    _autosaveDebounceTimer = Timer(_autosaveDebounceDuration, () {
      if (_isDisposing || !mounted) {
        return;
      }
      unawaited(_flushPendingSave());
    });
  }

  Future<void> _flushAndDrain({bool validateAndShowErrors = false}) async {
    _autosaveDebounceTimer?.cancel();
    var guard = 0;
    while (mounted && !_isDisposing && guard < 10) {
      guard++;
      if (_isSyncInFlight) {
        await _activeSyncCompleter?.future;
        continue;
      }
      final didStart = await _flushPendingSave(
        validateAndShowErrors: validateAndShowErrors,
      );
      if (!didStart || _syncError != null) {
        break;
      }
    }
  }

  Future<bool> _flushPendingSave({bool validateAndShowErrors = false}) async {
    if (_isDisposing || !mounted || _isScanning) {
      return false;
    }
    if (_isSyncInFlight) {
      _syncQueuedAfterInFlight = true;
      return true;
    }
    if (_isRevisionConflict && !validateAndShowErrors) {
      return false;
    }

    final current = _captureCurrentSnapshot();
    final repo = ref.read(sessionRepositoryProvider);

    if (_savedSessionId == null || _lastSyncedSnapshot == null) {
      final ready =
          current.title.isNotEmpty &&
          _areItemsValid() &&
          _isCustomGstValid() &&
          _areExtrasValid() &&
          current.subtotalPaise >= 1 &&
          current.totalPaise >= 1 &&
          current.totalPaise <= maxReceiptTotalPaise;
      if (!ready) {
        if (validateAndShowErrors) {
          _validateAndSurfaceFormError();
        }
        return false;
      }

      final completer = Completer<void>();
      setState(() {
        _isSyncInFlight = true;
        _syncError = null;
        _isRevisionConflict = false;
        _activeSyncCompleter = completer;
      });

      var succeeded = false;
      try {
        final hostDisplayName = ref
            .read(authNotifierProvider)
            .user
            ?.displayName
            .trim();
        final payload = <String, dynamic>{
          'title': current.title,
          'subtotal_paise': current.subtotalPaise,
          'tax_paise': current.taxPaise,
          'service_charge_paise': current.serviceChargePaise,
          'discount_paise': current.discountPaise,
          'round_off_paise': current.roundOffPaise,
          'total_paise': current.totalPaise,
          'host_display_name':
              (hostDisplayName != null && hostDisplayName.isNotEmpty)
              ? hostDisplayName
              : 'Host',
          'bill_metadata': current.billMetadata,
          'category': widget.args.category,
          if (widget.args.eventId != null && widget.args.eventId!.isNotEmpty)
            'event_id': widget.args.eventId,
          'items': current.expandedItems,
        };
        final created = await repo.createDraftSession(
          payload,
          idempotencyKey: _uuid.v4(),
        );
        if (!mounted || _isDisposing) {
          return false;
        }
        _savedSessionId = created.id;
        _savedRevision = created.revision;
        _lastSyncedSnapshot = current;
        _syncError = null;
        _isRevisionConflict = false;
        succeeded = true;
      } on Failure catch (f) {
        if (!mounted || _isDisposing) {
          return false;
        }
        _syncError = f.message;
      } on Object catch (e, st) {
        AppLogger.recordError(e, st, context: 'food_bill_save_draft');
        if (!mounted || _isDisposing) {
          return false;
        }
        _syncError = 'Failed to save draft. Please try again.';
      } finally {
        _finalizeSyncCycle(completer);
      }
      return succeeded;
    }

    final patch = _buildPatchPayload(current, _lastSyncedSnapshot!);
    if (patch.isEmpty) {
      if (mounted && !_isDisposing) {
        setState(() {
          _hasUnsavedChanges = _computeHasPendingDiff();
        });
      }
      if (validateAndShowErrors && _hasUnsavedChanges) {
        _validateAndSurfaceFormError();
      }
      return false;
    }

    final requestBody = <String, dynamic>{
      ...patch,
      if (_savedRevision != null) 'expected_revision': _savedRevision,
    };

    final completer = Completer<void>();
    setState(() {
      _isSyncInFlight = true;
      _syncError = null;
      _isRevisionConflict = false;
      _activeSyncCompleter = completer;
    });

    var succeeded = false;
    try {
      final updated = await repo.patchDraftSession(
        _savedSessionId!,
        requestBody,
        idempotencyKey: _uuid.v4(),
      );
      if (!mounted || _isDisposing) {
        return false;
      }
      _savedRevision = updated.revision;
      _lastSyncedSnapshot = _mergePatchIntoSnapshot(
        _lastSyncedSnapshot!,
        patch,
      );
      _syncError = null;
      _isRevisionConflict = false;
      succeeded = true;
    } on Failure catch (f) {
      if (!mounted || _isDisposing) {
        return false;
      }
      if (f.code == 'revision_conflict') {
        _isRevisionConflict = true;
        _syncError = AppStrings.foodBillConflictError;
      } else {
        _syncError = f.message;
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'food_bill_save_changes');
      if (!mounted || _isDisposing) {
        return false;
      }
      _syncError = 'Failed to save changes. Please try again.';
    } finally {
      _finalizeSyncCycle(completer);
    }
    return succeeded;
  }

  void _finalizeSyncCycle(Completer<void> completer) {
    if (!completer.isCompleted) {
      completer.complete();
    }
    final shouldDrain = _syncQueuedAfterInFlight;
    _syncQueuedAfterInFlight = false;
    if (mounted && !_isDisposing) {
      setState(() {
        _isSyncInFlight = false;
        _activeSyncCompleter = null;
        _hasUnsavedChanges = _computeHasPendingDiff();
      });
      if (shouldDrain && _syncError == null && !_isRevisionConflict) {
        unawaited(_flushPendingSave());
      }
    } else {
      _isSyncInFlight = false;
      _activeSyncCompleter = null;
    }
  }

  bool _validateAndSurfaceFormError() {
    if (!_hasAttemptedValidation) {
      setState(() => _hasAttemptedValidation = true);
    }
    final formValid = _formKey.currentState?.validate() ?? false;
    if (!formValid) {
      return false;
    }
    if (_items.isEmpty) {
      setState(
        () => _formError = _isOtherPurchase
            ? 'Add at least one item to save the bill.'
            : AppStrings.foodBillAddOneItemError,
      );
      return false;
    }
    if (_totalUnitCount > maxItemsPerSession) {
      setState(() => _formError = AppStrings.foodBillItemCapError);
      return false;
    }
    if (!_isCustomGstValid()) {
      setState(() => _formError = 'Total GST cannot exceed 100%.');
      return false;
    }
    final subtotal = _subtotalPaise;
    final total = _totalPaise;
    if (subtotal < 1 || total < 1 || total > maxReceiptTotalPaise) {
      setState(() => _formError = AppStrings.foodBillTotalCapError);
      return false;
    }
    setState(() => _formError = null);
    return true;
  }

  Future<void> _reloadLatestDraft() async {
    final sessionId = _savedSessionId;
    if (sessionId == null || _isSyncInFlight) {
      return;
    }
    final completer = Completer<void>();
    setState(() {
      _isSyncInFlight = true;
      _syncError = null;
      _activeSyncCompleter = completer;
    });
    try {
      final latest = await ref
          .read(sessionRepositoryProvider)
          .fetchSession(sessionId);
      if (!mounted || _isDisposing) {
        return;
      }
      setState(() {
        _applySession(
          session: latest,
          groupedItems: PaiseParser.groupExpandedBillItems(latest.items),
          detectedGstBps: null,
          flags: _parseFlags,
          fromAi: _aiAutoFilled,
        );
      });
    } on Failure catch (f) {
      if (!mounted || _isDisposing) {
        return;
      }
      _syncError = f.message;
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'food_bill_reload_draft');
      if (!mounted || _isDisposing) {
        return;
      }
      _syncError = 'Could not reload draft. Please try again.';
    } finally {
      _finalizeSyncCycle(completer);
    }
  }

  Future<void> _onContinueToSplit() async {
    if (_isContinuing || _isDeleting) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _autosaveDebounceTimer?.cancel();

    if (!_validateAndSurfaceFormError()) {
      return;
    }

    setState(() {
      _isContinuing = true;
      _formError = null;
    });

    await _flushAndDrain(validateAndShowErrors: true);
    if (!mounted || _isDisposing) {
      return;
    }

    final sessionId = _savedSessionId;
    final hasPending = _computeHasPendingDiff();
    if (_syncError != null || sessionId == null || hasPending) {
      setState(() => _isContinuing = false);
      return;
    }

    try {
      final repo = ref.read(sessionRepositoryProvider);
      final activeSession = await repo.activateSession(sessionId);
      SessionInviteModel? invite;
      try {
        invite = await repo.createInvite(
          activeSession.id,
          idempotencyKey: _uuid.v4(),
        );
      } on Object {
        // Active room can retry minting the invite inline if this transient call fails.
        invite = null;
      }

      if (!mounted || _isDisposing) {
        return;
      }

      ref
        ..invalidate(hostDraftSessionsProvider)
        ..invalidate(activeSessionsProvider);
      setState(() {
        _wasDeleted =
            true; // Skip dirty-discard guard when leaving into active room.
        _isContinuing = false;
      });
      unawaited(HapticFeedbackService.impact());

      final routeArgs = ActiveRoomRouteArgs(
        initialInvite: invite,
        showInviteOnStart: true,
      );
      if (GoRouter.maybeOf(context) != null) {
        context.pushReplacement(
          AppRoutes.room(activeSession.id),
          extra: routeArgs,
        );
      } else {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => ActiveRoomScreen(
              sessionId: activeSession.id,
              initialInvite: routeArgs.initialInvite,
              showInviteOnStart: routeArgs.showInviteOnStart,
            ),
          ),
        );
      }
    } on Failure catch (f) {
      if (!mounted || _isDisposing) {
        return;
      }
      setState(() {
        _isContinuing = false;
        _formError = f.message;
      });
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'food_bill_start_split');
      if (!mounted || _isDisposing) {
        return;
      }
      setState(() {
        _isContinuing = false;
        _formError = 'Could not start split. Please try again.';
      });
    }
  }

  Future<void> _confirmAndDeleteDraft() async {
    if (_isDeleting || _isContinuing) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();

    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogContext) => SpliqoDialog(
        title: AppStrings.foodBillDeleteTitle,
        icon: Icons.delete_outline_rounded,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: Text(
          AppStrings.foodBillDeleteMessage,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
          OutlinedButton(
            key: const ValueKey('food_bill_cancel_delete_btn'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.textPrimary,
              side: BorderSide(color: colors.borderStrong),
            ),
            child: const Text(
              AppStrings.foodBillCancelCTA,
              textAlign: TextAlign.center,
            ),
          ),
          ElevatedButton(
            key: const ValueKey('food_bill_confirm_delete_btn'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.actionErrorBg,
              foregroundColor: AppColors.white,
            ),
            child: const Text(
              AppStrings.foodBillDeleteConfirmCTA,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _isDisposing) {
      return;
    }

    _autosaveDebounceTimer?.cancel();
    final sessionId = _savedSessionId;
    if (sessionId == null) {
      setState(() => _wasDeleted = true);
      Navigator.of(context).pop();
      return;
    }

    setState(() {
      _isDeleting = true;
      _formError = null;
    });

    if (_isSyncInFlight) {
      await _activeSyncCompleter?.future;
      if (!mounted || _isDisposing) {
        return;
      }
    }

    try {
      await ref.read(sessionRepositoryProvider).deleteSession(sessionId);
      if (!mounted || _isDisposing) {
        return;
      }
      ref.invalidate(hostDraftSessionsProvider);
      setState(() {
        _wasDeleted = true;
        _isDeleting = false;
      });
      unawaited(HapticFeedbackService.impact());
      SpliqoToast.info(context, AppStrings.foodBillDeletedSnackbar);
      Navigator.of(context).pop();
    } on Failure catch (f) {
      if (!mounted || _isDisposing) {
        return;
      }
      setState(() {
        _isDeleting = false;
        _formError = f.message;
      });
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'food_bill_delete_draft');
      if (!mounted || _isDisposing) {
        return;
      }
      setState(() {
        _isDeleting = false;
        _formError = 'Could not delete draft. Please try again.';
      });
    }
  }

  bool get _hasAnyUserInput {
    if (_titleController.text.trim().isNotEmpty) {
      return true;
    }
    if (_items.length > 1) {
      return true;
    }
    if (_items.any(
      (i) => i.name.trim().isNotEmpty || i.unitPricePaise > 0 || i.quantity > 1,
    )) {
      return true;
    }
    if (_gstMode != _GstInputMode.slab || _selectedGstBps != 500) {
      return true;
    }
    if (_showServiceCharge || _serviceChargePaise > 0) {
      return true;
    }
    if (_showDiscount || _discountPaise > 0) {
      return true;
    }
    if (_showRoundOff || _roundOffMagnitudePaise > 0) {
      return true;
    }
    if (_metadataEntries.any(
      (e) =>
          e.keyController.text.trim().isNotEmpty ||
          e.valueController.text.trim().isNotEmpty,
    )) {
      return true;
    }
    if (_capturedBundle != null || _aiAutoFilled) {
      return true;
    }
    return false;
  }

  bool get _isEmptyUnsavedForm => _savedSessionId == null && !_hasAnyUserInput;

  bool get _isCleanlySaved =>
      _savedSessionId != null &&
      !_computeHasPendingDiff() &&
      !_isSyncInFlight &&
      !(_autosaveDebounceTimer?.isActive ?? false);

  _StatusState get _statusState {
    if (_isSyncInFlight) {
      return _StatusState.saving;
    }
    if (_syncError != null) {
      return _StatusState.error;
    }
    if (_isCleanlySaved) {
      return _StatusState.saved;
    }
    return _StatusState.unsaved;
  }

  Future<bool> _confirmDiscardIfDirty() async {
    if (_isScanning || _isCleanlySaved || _isEmptyUnsavedForm || _wasDeleted) {
      return true;
    }
    if (_isConfirmingPop) {
      return false;
    }
    _isConfirmingPop = true;
    try {
      if (_savedSessionId != null && _syncError == null) {
        await _flushAndDrain();
        if (_isCleanlySaved) {
          return true;
        }
      }
      if (!mounted) {
        return true;
      }
      final colors = AppSemanticColors.of(context);
      final discard = await showSpliqoDialog<bool>(
        context: context,
        builder: (dialogContext) => SpliqoDialog(
          title: AppStrings.foodBillDiscardTitle,
          icon: Icons.warning_amber_rounded,
          iconColor: colors.warningFg,
          iconBgColor: colors.warningSoftBg,
          iconBorderColor: colors.warningBorder,
          content: const Text(AppStrings.foodBillDiscardMessage),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.textPrimary,
                side: BorderSide(color: colors.borderStrong),
              ),
              child: const Text(
                AppStrings.foodBillKeepEditingCTA,
                textAlign: TextAlign.center,
              ),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: colors.actionErrorBg,
                foregroundColor: AppColors.white,
              ),
              child: const Text(
                AppStrings.foodBillDiscardCTA,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      );
      return discard ?? false;
    } finally {
      _isConfirmingPop = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final previewPages = _capturedBundle?.previewImagePages ?? const [];

    return PopScope(
      canPop:
          _isScanning || _isCleanlySaved || _isEmptyUnsavedForm || _wasDeleted,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) {
          return;
        }
        final shouldPop = await _confirmDiscardIfDirty();
        if (shouldPop && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: Scaffold(
          appBar: SpliqoTabHeader(
            title: _isOtherPurchase
                ? 'Purchase Bill Details'
                : AppStrings.foodBillFormTitle,
            subtitle: _headerSubtitle,
          ),
          body: _isScanning
              ? ReceiptScanningView(
                  stageIndex: _scanStage,
                  previewImageBytes: previewPages.isNotEmpty
                      ? previewPages.first
                      : null,
                  pageCount: _capturedBundle?.documents.length ?? 1,
                  isPdf: _capturedBundle?.isPdf ?? false,
                  fileName: _capturedBundle?.documents.firstOrNull?.filename,
                  onEnterManually: _switchToManualFallback,
                )
              : _scanError != null
              ? _buildScanErrorState(theme, colors)
              : _buildFormBody(theme, colors, previewPages),
          bottomNavigationBar: (!_isScanning && _scanError == null)
              ? _buildBottomBar(theme, colors)
              : null,
        ),
      ),
    );
  }

  Widget _buildScanErrorState(ThemeData theme, AppSemanticColors colors) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: colors.errorSoftBg,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.errorBorder),
                  ),
                  child: Icon(
                    Icons.error_outline_rounded,
                    size: 32,
                    color: colors.errorFg,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                AppStrings.scanningErrorTitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                _scanError!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              ElevatedButton.icon(
                onPressed: () => unawaited(_startCaptureAndParseFlow()),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text(AppStrings.scanningRetryCTA),
              ),
              const SizedBox(height: AppSpacing.sm),
              OutlinedButton.icon(
                onPressed: _switchToManualFallback,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                icon: const Icon(Icons.edit_note_rounded),
                label: const Text(AppStrings.scanningManualFallback),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFormBody(
    ThemeData theme,
    AppSemanticColors colors,
    List<Uint8List> previewPages,
  ) {
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return Column(
      children: [
        SizedBox(
          height: 3,
          width: double.infinity,
          child: _isSyncInFlight
              ? SpliqoLinearProgress(
                  key: const ValueKey('food_bill_saving_bar'),
                  height: 3,
                  color: colors.primaryFg,
                  trackColor: colors.primarySoftBg,
                )
              : const SizedBox.shrink(),
        ),
        Expanded(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppLayout.maxContentWidth,
                ),
                child: Form(
                  key: _formKey,
                  autovalidateMode: _hasAttemptedValidation
                      ? AutovalidateMode.onUserInteraction
                      : AutovalidateMode.disabled,
                  child: ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.sm,
                      AppSpacing.md,
                      AppSpacing.xl,
                    ),
                    children: [
                      // Status & AI review banner
                      if (_aiAutoFilled) ...[
                        _buildAiBanner(theme, colors, previewPages),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      if (_syncError != null) ...[
                        _buildSyncErrorBanner(theme, colors),
                        const SizedBox(height: AppSpacing.md),
                      ],

                      // Restaurant / Bill Name + Draft Status Pill
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: AppRadius.roundedLg,
                          border: Border.all(color: colors.border),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _isOtherPurchase
                                          ? 'Store or Bill Name'
                                          : AppStrings.foodBillNameLabel,
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: colors.textSecondary,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  _StatusPill(
                                    state: _statusState,
                                    colors: colors,
                                    onRetry: _syncError != null
                                        ? (_isRevisionConflict
                                              ? () => unawaited(
                                                  _reloadLatestDraft(),
                                                )
                                              : () => unawaited(
                                                  _flushPendingSave(
                                                    validateAndShowErrors: true,
                                                  ),
                                                ))
                                        : null,
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              TextFormField(
                                key: const ValueKey('food_bill_title_field'),
                                controller: _titleController,
                                focusNode: _titleFocusNode,
                                textCapitalization: TextCapitalization.words,
                                textInputAction: TextInputAction.next,
                                maxLength: 80,
                                onChanged: (_) => setState(() {
                                  _hasUnsavedChanges = true;
                                  _formError = null;
                                }),
                                onFieldSubmitted: (_) => _onTextFieldBlur(),
                                decoration: InputDecoration(
                                  hintText: _isOtherPurchase
                                      ? 'e.g. Blinkit Order, DMart'
                                      : AppStrings.foodBillNameHint,
                                  prefixIcon: const Icon(
                                    Icons.storefront_rounded,
                                  ),
                                  counterText: '',
                                ),
                                validator: (value) {
                                  if (value == null || value.trim().isEmpty) {
                                    return _isOtherPurchase
                                        ? 'Enter a store or bill name.'
                                        : AppStrings.foodBillNameRequired;
                                  }
                                  return null;
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),

                      // Dishes header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              '${_isOtherPurchase ? 'Items' : AppStrings.foodBillDishesHeader} ($_totalUnitCount)',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                          Text(
                            CurrencyFormatter.formatPaise(_subtotalPaise),
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: colors.textSecondary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),

                      // Animated item cards
                      for (var i = 0; i < _items.length; i++) ...[
                        _buildAnimatedItemSlot(
                          index: i,
                          disableAnimations: disableAnimations,
                        ),
                        const SizedBox(height: AppSpacing.sm + 2),
                      ],

                      // Add Dish button
                      OutlinedButton.icon(
                        key: const ValueKey('food_bill_add_dish_btn'),
                        onPressed: _totalUnitCount < maxItemsPerSession
                            ? _addEmptyItem
                            : null,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          side: BorderSide(
                            color: colors.primaryBorder,
                            width: 1.4,
                          ),
                        ),
                        icon: const Icon(Icons.add_rounded, size: 20),
                        label: Text(
                          _isOtherPurchase
                              ? 'Add Item'
                              : AppStrings.foodBillAddDishCTA,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),

                      // GST & Tax Card
                      _buildGstCard(theme, colors),
                      const SizedBox(height: AppSpacing.md),

                      // Optional Adjustments Card
                      _buildAdjustmentsCard(theme, colors, disableAnimations),
                      const SizedBox(height: AppSpacing.md),

                      // Live Summary Card
                      _buildSummaryCard(theme, colors),
                      const SizedBox(height: AppSpacing.md),

                      // Editable Bill Metadata Card (key-value JSONB)
                      _buildBillMetadataCard(theme, colors),

                      if (_formError != null) ...[
                        const SizedBox(height: AppSpacing.md),
                        Container(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: colors.errorSoftBg,
                            borderRadius: AppRadius.roundedMd,
                            border: Border.all(color: colors.errorBorder),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                color: colors.errorFg,
                                size: 20,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Text(
                                  _formError!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.errorFg,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSyncErrorBanner(ThemeData theme, AppSemanticColors colors) {
    return Container(
      key: const ValueKey('food_bill_sync_error_banner'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm + 4,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.errorSoftBg,
        borderRadius: AppRadius.roundedMd,
        border: Border.all(color: colors.errorBorder),
      ),
      child: Row(
        children: [
          Icon(
            _isRevisionConflict
                ? Icons.sync_problem_rounded
                : Icons.cloud_off_rounded,
            color: colors.errorFg,
            size: 18,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              _syncError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.errorFg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          TextButton(
            key: ValueKey(
              _isRevisionConflict
                  ? 'food_bill_sync_reload_btn'
                  : 'food_bill_sync_retry_btn',
            ),
            onPressed: _isSyncInFlight
                ? null
                : _isRevisionConflict
                ? () => unawaited(_reloadLatestDraft())
                : () => unawaited(_flushPendingSave()),
            style: TextButton.styleFrom(
              foregroundColor: colors.errorFg,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            ),
            child: Text(
              _isRevisionConflict
                  ? AppStrings.foodBillSyncReloadCTA
                  : AppStrings.foodBillSyncRetryCTA,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnimatedItemSlot({
    required int index,
    required bool disableAnimations,
  }) {
    final item = _items[index];
    final card = FoodBillItemCard(
      key: ValueKey('item_card_${item.localId}'),
      index: index,
      item: item,
      nameController: _nameControllers[item.localId]!,
      priceController: _priceControllers[item.localId]!,
      nameFocusNode: _nameFocusNodes[item.localId],
      priceFocusNode: _priceFocusNodes[item.localId],
      onNameSubmitted: _onTextFieldBlur,
      onPriceSubmitted: _onTextFieldBlur,
      canDelete: _items.length > 1,
      canIncrementQty: _totalUnitCount < maxItemsPerSession,
      onNameChanged: (val) => setState(() {
        _items[index] = _items[index].copyWith(name: val);
        _hasUnsavedChanges = true;
        _formError = null;
      }),
      onPriceChanged: (val) => setState(() {
        final parsed =
            PaiseParser.parseRupeesToPaise(val, allowZero: true) ?? 0;
        _items[index] = _items[index].copyWith(
          unitPricePaise: parsed,
          clearOverride: true,
        );
        _hasUnsavedChanges = true;
        _formError = null;
      }),
      onQuantityChanged: (newQty) {
        setState(() {
          _items[index] = _items[index].copyWith(
            quantity: newQty,
            clearOverride: true,
          );
          _hasUnsavedChanges = true;
          _formError = null;
        });
        _scheduleAutoSave(immediate: false);
      },
      onDelete: () => _removeItem(index),
    );

    if (disableAnimations) {
      return card;
    }

    return TweenAnimationBuilder<double>(
      key: ValueKey('item_anim_${item.localId}'),
      tween: Tween<double>(begin: 0, end: 1),
      duration: Duration(milliseconds: 180 + (index.clamp(0, 6) * 35)),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * 10),
          child: child,
        ),
      ),
      child: card,
    );
  }

  int? _inferStandardGstBps(SessionModel session) {
    if (session.subtotalPaise < 1) {
      return null;
    }
    for (final slab in standardGstSlabsBps) {
      if (PaiseParser.calculatePercentagePaise(
            basePaise: session.subtotalPaise,
            bps: slab,
          ) ==
          session.taxPaise) {
        return slab;
      }
    }
    return null;
  }

  bool get _isOtherPurchase => widget.args.category == 'other_purchase';

  String get _headerSubtitle {
    if (_isScanning) {
      return AppStrings.scanningTitle;
    }
    if (widget.args.initialSession != null) {
      return 'Resume editing your saved draft';
    }
    if (widget.args.initialParsedResult != null) {
      return 'Verify scanned bill & GST';
    }
    return switch (widget.args.mode) {
      FoodBillEntryMode.manual =>
        _isOtherPurchase
            ? 'Add items, quantities & GST'
            : 'Add dishes, quantities & GST',
      FoodBillEntryMode.cameraScan => 'Verify scanned bill & GST',
      FoodBillEntryMode.galleryImage => 'Verify imported bill & GST',
      FoodBillEntryMode.pdfImport => 'Verify imported PDF & GST',
    };
  }

  Widget _buildAiBanner(
    ThemeData theme,
    AppSemanticColors colors,
    List<Uint8List> previewPages,
  ) {
    final hasFlags = _parseFlags.isNotEmpty;
    final bg = hasFlags ? colors.warningSoftBg : colors.primarySoftBg;
    final border = hasFlags ? colors.warningBorder : colors.primaryBorder;
    final fg = hasFlags ? colors.warningFg : colors.primaryFg;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm + 4,
        vertical: AppSpacing.sm + 2,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: AppRadius.roundedMd,
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Icon(
            hasFlags ? Icons.warning_amber_rounded : Icons.auto_awesome_rounded,
            color: fg,
            size: 18,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  hasFlags
                      ? AppStrings.foodBillAiFlagNotice
                      : AppStrings.foodBillAiNotice,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                  ),
                ),
                if (previewPages.isEmpty &&
                    (_capturedBundle?.isPdf ?? false)) ...[
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Icon(Icons.picture_as_pdf_rounded, size: 13, color: fg),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          _capturedBundle?.documents.firstOrNull?.filename ??
                              AppStrings.foodBillPdfAttached,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: fg,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (previewPages.isNotEmpty) ...[
            const SizedBox(width: AppSpacing.sm),
            OutlinedButton.icon(
              onPressed: () => unawaited(
                ReceiptPreviewDialog.show(
                  context,
                  imageBytes: previewPages.first,
                  pages: previewPages,
                  title: _titleController.text.trim().isNotEmpty
                      ? _titleController.text.trim()
                      : AppStrings.foodBillFormTitle,
                ),
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 36),
                foregroundColor: fg,
                backgroundColor: colors.surface,
                side: BorderSide(color: border),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm + 2,
                  vertical: AppSpacing.xs,
                ),
                tapTargetSize: MaterialTapTargetSize.padded,
                textStyle: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              icon: const Icon(Icons.zoom_in_rounded, size: 16),
              label: Text(
                previewPages.length > 1
                    ? '${AppStrings.foodBillInspectReceipt} (${previewPages.length})'
                    : AppStrings.foodBillInspectReceipt,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGstCard(ThemeData theme, AppSemanticColors colors) {
    final activeBps = _effectiveGstBps;
    final cgstBps = _gstMode == _GstInputMode.customPercent
        ? _customCgstBps
        : activeBps ~/ 2;
    final sgstBps = _gstMode == _GstInputMode.customPercent
        ? _customSgstBps
        : activeBps - cgstBps;
    final taxAmount = _taxPaise;
    final cgstPaise = _gstMode == _GstInputMode.customPercent
        ? PaiseParser.calculatePercentagePaise(
            basePaise: _subtotalPaise,
            bps: cgstBps,
          )
        : taxAmount ~/ 2;
    final sgstPaise = _gstMode == _GstInputMode.customPercent
        ? PaiseParser.calculatePercentagePaise(
            basePaise: _subtotalPaise,
            bps: sgstBps,
          )
        : taxAmount - cgstPaise;
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header: icon badge + title + right-aligned tabular rupee pill
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: colors.primarySoftBg,
                    borderRadius: AppRadius.roundedSm,
                  ),
                  child: Icon(
                    Icons.percent_rounded,
                    size: 18,
                    color: colors.primaryFg,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 2),
                Expanded(
                  child: Text(
                    AppStrings.foodBillGstHeader,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm + 2,
                    vertical: AppSpacing.xs,
                  ),
                  decoration: BoxDecoration(
                    color: taxAmount > 0
                        ? colors.primarySoftBg
                        : colors.surfaceVariant,
                    borderRadius: AppRadius.roundedFull,
                  ),
                  child: Text(
                    CurrencyFormatter.formatPaise(taxAmount),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: taxAmount > 0
                          ? colors.primaryFg
                          : colors.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),

            // Equal-width segmented preset slab track (0% | 5% | 12% | 18%)
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceVariant,
                borderRadius: AppRadius.roundedMd,
                border: Border.all(color: colors.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xs),
                child: Row(
                  children: [
                    for (final bps in standardGstSlabsBps)
                      Expanded(
                        child: _GstSlabSegment(
                          segmentKey: ValueKey('gst_slab_$bps'),
                          label: PaiseParser.formatBpsLabel(bps),
                          selected:
                              _gstMode == _GstInputMode.slab &&
                              _selectedGstBps == bps,
                          colors: colors,
                          disableAnimations: disableAnimations,
                          onTap: () {
                            unawaited(HapticFeedbackService.selection());
                            setState(() {
                              _gstMode = _GstInputMode.slab;
                              _selectedGstBps = bps;
                              _hasUnsavedChanges = true;
                              _formError = null;
                            });
                            _scheduleAutoSave(immediate: false);
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm + 2),

            // Secondary input mode row: Custom % | Exact ₹
            Row(
              children: [
                Expanded(
                  child: _GstModeButton(
                    buttonKey: const ValueKey('gst_mode_custom'),
                    icon: Icons.tune_rounded,
                    label: AppStrings.foodBillGstCustomPercent,
                    selected: _gstMode == _GstInputMode.customPercent,
                    colors: colors,
                    onTap: () {
                      unawaited(HapticFeedbackService.selection());
                      setState(() {
                        if (_gstMode == _GstInputMode.slab &&
                            _customCgstPercentController.text.isEmpty &&
                            _customSgstPercentController.text.isEmpty &&
                            _selectedGstBps > 0) {
                          final half = _selectedGstBps ~/ 2;
                          _customCgstPercentController.text =
                              PaiseParser.formatBpsLabel(half)
                                  .replaceAll('%', '');
                          _customSgstPercentController.text =
                              PaiseParser.formatBpsLabel(_selectedGstBps - half)
                                  .replaceAll('%', '');
                        }
                        _gstMode = _GstInputMode.customPercent;
                        _hasUnsavedChanges = true;
                        _formError = null;
                      });
                      _scheduleAutoSave(immediate: false);
                    },
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _GstModeButton(
                    buttonKey: const ValueKey('gst_mode_exact'),
                    icon: Icons.currency_rupee_rounded,
                    label: AppStrings.foodBillGstExactAmount,
                    selected: _gstMode == _GstInputMode.exactAmount,
                    colors: colors,
                    onTap: () {
                      unawaited(HapticFeedbackService.selection());
                      setState(() {
                        _gstMode = _GstInputMode.exactAmount;
                        if (_exactGstAmountController.text.isEmpty &&
                            taxAmount > 0) {
                          _exactGstPaise = taxAmount;
                          _exactGstAmountController.text =
                              PaiseParser.formatEditablePaise(taxAmount);
                        }
                        _hasUnsavedChanges = true;
                        _formError = null;
                      });
                      _scheduleAutoSave(immediate: false);
                    },
                  ),
                ),
              ],
            ),

            // Inline custom CGST% + SGST% or exact ₹ input
            if (disableAnimations)
              _buildGstInlineInput(theme, colors, taxAmount)
            else
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: _buildGstInlineInput(theme, colors, taxAmount),
              ),

            // Refined CGST / SGST breakdown strip (pure integer paise split)
            if (_gstMode == _GstInputMode.slab && activeBps > 0) ...[
              const SizedBox(height: AppSpacing.sm + 4),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm + 4,
                  vertical: AppSpacing.sm,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant.withValues(alpha: 0.55),
                  borderRadius: AppRadius.roundedSm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _TaxSplitItem(
                        label: 'CGST ${PaiseParser.formatBpsLabel(cgstBps)}',
                        amountPaise: cgstPaise,
                        colors: colors,
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 22,
                      color: colors.borderStrong,
                      margin: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm + 2,
                      ),
                    ),
                    Expanded(
                      child: _TaxSplitItem(
                        label: 'SGST ${PaiseParser.formatBpsLabel(sgstBps)}',
                        amountPaise: sgstPaise,
                        colors: colors,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildGstInlineInput(
    ThemeData theme,
    AppSemanticColors colors,
    int taxAmount,
  ) {
    if (_gstMode == _GstInputMode.customPercent) {
      final cgstBps = _customCgstBps;
      final sgstBps = _customSgstBps;
      final rawSumBps = cgstBps + sgstBps;
      final exceedsCap = rawSumBps > maxGstBps;
      final cgstPaise = PaiseParser.calculatePercentagePaise(
        basePaise: _subtotalPaise,
        bps: cgstBps,
      );
      final sgstPaise = PaiseParser.calculatePercentagePaise(
        basePaise: _subtotalPaise,
        bps: sgstBps,
      );

      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm + 4),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceVariant.withValues(alpha: 0.45),
            borderRadius: AppRadius.roundedMd,
            border: Border.all(
              color: exceedsCap ? colors.errorBorder : colors.border,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.sm + 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: const ValueKey('gst_custom_cgst_field'),
                        controller: _customCgstPercentController,
                        focusNode: _customCgstFocusNode,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'^\d{0,2}\.?\d{0,2}$'),
                          ),
                        ],
                        onChanged: (_) => setState(() {
                          _hasUnsavedChanges = true;
                          _formError = null;
                        }),
                        onFieldSubmitted: (_) => _onTextFieldBlur(),
                        decoration: InputDecoration(
                          labelText: 'CGST',
                          hintText: '2.5',
                          suffixText: '%',
                          isDense: true,
                          helperText: CurrencyFormatter.formatPaise(cgstPaise),
                          helperStyle: theme.textTheme.labelSmall?.copyWith(
                            color: colors.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.sm,
                        AppSpacing.sm + 4,
                        AppSpacing.sm,
                        0,
                      ),
                      child: Container(
                        width: 24,
                        height: 24,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: colors.primarySoftBg,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.add_rounded,
                          size: 16,
                          color: colors.primaryFg,
                        ),
                      ),
                    ),
                    Expanded(
                      child: TextFormField(
                        key: const ValueKey('gst_custom_sgst_field'),
                        controller: _customSgstPercentController,
                        focusNode: _customSgstFocusNode,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'^\d{0,2}\.?\d{0,2}$'),
                          ),
                        ],
                        onChanged: (_) => setState(() {
                          _hasUnsavedChanges = true;
                          _formError = null;
                        }),
                        onFieldSubmitted: (_) => _onTextFieldBlur(),
                        decoration: InputDecoration(
                          labelText: 'SGST',
                          hintText: '2.5',
                          suffixText: '%',
                          isDense: true,
                          helperText: CurrencyFormatter.formatPaise(sgstPaise),
                          helperStyle: theme.textTheme.labelSmall?.copyWith(
                            color: colors.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm + 2),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm + 2,
                    vertical: AppSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: exceedsCap
                        ? colors.errorSoftBg
                        : colors.primarySoftBg,
                    borderRadius: AppRadius.roundedSm,
                    border: Border.all(
                      color: exceedsCap
                          ? colors.errorBorder
                          : colors.primaryBorder,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          exceedsCap
                              ? 'Total GST cannot exceed 100%'
                              : 'Total GST = ${PaiseParser.formatBpsLabel(rawSumBps)}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: exceedsCap
                                ? colors.errorFg
                                : colors.primaryFg,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      Text(
                        CurrencyFormatter.formatPaise(taxAmount),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: exceedsCap ? colors.errorFg : colors.primaryFg,
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (_gstMode == _GstInputMode.exactAmount) {
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm + 4),
        child: AmountCalculatorField(
          fieldKey: const ValueKey('gst_exact_amount_field'),
          controller: _exactGstAmountController,
          focusNode: _exactGstFocusNode,
          calculatorTitle: AppStrings.foodBillGstAmountLabel,
          calculatorIcon: Icons.percent_rounded,
          calculatorIconColor: colors.infoFg,
          onChanged: (val) => setState(() {
            _exactGstPaise =
                PaiseParser.parseRupeesToPaise(val, allowZero: true) ?? 0;
            _hasUnsavedChanges = true;
            _formError = null;
          }),
          onSubmitted: _onTextFieldBlur,
          decoration: InputDecoration(
            labelText: AppStrings.foodBillGstAmountLabel,
            hintText: AppStrings.foodBillGstAmountHint,
            prefixIcon: Icon(
              Icons.percent_rounded,
              size: 18,
              color: colors.infoFg,
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 38,
              minHeight: 38,
            ),
            prefixText: '₹ ',
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildAdjustmentsCard(
    ThemeData theme,
    AppSemanticColors colors,
    bool disableAnimations,
  ) {
    final activeCount =
        (_showServiceCharge ? 1 : 0) +
        (_showDiscount ? 1 : 0) +
        (_showRoundOff ? 1 : 0);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: colors.infoSoftBg,
                    borderRadius: AppRadius.roundedSm,
                  ),
                  child: Icon(
                    Icons.tune_rounded,
                    size: 18,
                    color: colors.infoFg,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 2),
                Expanded(
                  child: Text(
                    AppStrings.foodBillAdjustmentsHeader,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                if (activeCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xxs + 1,
                    ),
                    decoration: BoxDecoration(
                      color: colors.infoSoftBg,
                      borderRadius: AppRadius.roundedFull,
                    ),
                    child: Text(
                      '$activeCount active',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.infoFg,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),

            // Grouped ledger toggle rows with inline fields
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceVariant,
                borderRadius: AppRadius.roundedMd,
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: [
                  _AdjustmentToggleRow(
                    switchKey: const ValueKey('toggle_service_charge'),
                    icon: Icons.room_service_rounded,
                    iconBg: colors.secondarySoftBg,
                    iconFg: colors.secondaryFg,
                    title: AppStrings.foodBillServiceCharge,
                    subtitle: _showServiceCharge && _serviceChargePaise > 0
                        ? '+ ${CurrencyFormatter.formatPaise(_serviceChargePaise)}'
                        : 'Added to subtotal',
                    value: _showServiceCharge,
                    colors: colors,
                    disableAnimations: disableAnimations,
                    onChanged: (selected) {
                      unawaited(HapticFeedbackService.selection());
                      setState(() {
                        _showServiceCharge = selected;
                        if (!selected) {
                          _serviceChargePaise = 0;
                          _serviceChargeController.clear();
                        }
                        _hasUnsavedChanges = true;
                        _formError = null;
                      });
                      _scheduleAutoSave(immediate: false);
                    },
                    expandedChild: _showServiceCharge
                        ? AmountCalculatorField(
                            fieldKey: const ValueKey('service_charge_field'),
                            controller: _serviceChargeController,
                            focusNode: _serviceChargeFocusNode,
                            calculatorTitle: AppStrings.foodBillServiceCharge,
                            calculatorIcon: Icons.room_service_rounded,
                            calculatorIconColor: colors.secondaryFg,
                            allowZero: false,
                            allowEmpty: true,
                            validator: (val) {
                              if (val == null || val.trim().isEmpty) {
                                return 'Enter service charge amount';
                              }
                              final parsed = PaiseParser.parseRupeesToPaise(
                                val,
                                allowZero: false,
                              );
                              if (parsed == null) {
                                return 'Enter an amount greater than ₹0.00';
                              }
                              if (parsed > maxReceiptTotalPaise) {
                                return 'Amount exceeds ₹1,00,000.00 limit';
                              }
                              return null;
                            },
                            onChanged: (val) => setState(() {
                              _serviceChargePaise =
                                  PaiseParser.parseRupeesToPaise(
                                    val,
                                    allowZero: true,
                                  ) ??
                                  0;
                              _hasUnsavedChanges = true;
                              _formError = null;
                            }),
                            onSubmitted: _onTextFieldBlur,
                            decoration: InputDecoration(
                              labelText:
                                  '${AppStrings.foodBillServiceCharge} (₹)',
                              prefixIcon: Icon(
                                Icons.room_service_rounded,
                                size: 18,
                                color: colors.secondaryFg,
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 38,
                                minHeight: 38,
                              ),
                              prefixText: '₹ ',
                            ),
                          )
                        : null,
                  ),
                  Divider(height: 1, color: colors.border),
                  _AdjustmentToggleRow(
                    switchKey: const ValueKey('toggle_discount'),
                    icon: Icons.local_offer_rounded,
                    iconBg: colors.successSoftBg,
                    iconFg: colors.successFg,
                    title: AppStrings.foodBillDiscount,
                    subtitle: _showDiscount && _discountPaise > 0
                        ? '− ${CurrencyFormatter.formatPaise(_discountPaise)}'
                        : 'Subtracted from bill',
                    value: _showDiscount,
                    colors: colors,
                    disableAnimations: disableAnimations,
                    onChanged: (selected) {
                      unawaited(HapticFeedbackService.selection());
                      setState(() {
                        _showDiscount = selected;
                        if (!selected) {
                          _discountPaise = 0;
                          _discountController.clear();
                        }
                        _hasUnsavedChanges = true;
                        _formError = null;
                      });
                      _scheduleAutoSave(immediate: false);
                    },
                    expandedChild: _showDiscount
                        ? AmountCalculatorField(
                            fieldKey: const ValueKey('discount_field'),
                            controller: _discountController,
                            focusNode: _discountFocusNode,
                            calculatorTitle: AppStrings.foodBillDiscount,
                            calculatorIcon: Icons.local_offer_rounded,
                            calculatorIconColor: colors.successFg,
                            allowZero: false,
                            allowEmpty: true,
                            validator: (val) {
                              if (val == null || val.trim().isEmpty) {
                                return 'Enter discount amount';
                              }
                              final parsed = PaiseParser.parseRupeesToPaise(
                                val,
                                allowZero: false,
                              );
                              if (parsed == null) {
                                return 'Enter an amount greater than ₹0.00';
                              }
                              if (parsed > maxReceiptTotalPaise) {
                                return 'Amount exceeds ₹1,00,000.00 limit';
                              }
                              if (_subtotalPaise > 0 &&
                                  parsed >=
                                      _subtotalPaise +
                                          _taxPaise +
                                          _serviceChargePaise) {
                                return 'Discount cannot equal or exceed the bill';
                              }
                              return null;
                            },
                            onChanged: (val) => setState(() {
                              _discountPaise =
                                  PaiseParser.parseRupeesToPaise(
                                    val,
                                    allowZero: true,
                                  ) ??
                                  0;
                              _hasUnsavedChanges = true;
                              _formError = null;
                            }),
                            onSubmitted: _onTextFieldBlur,
                            decoration: InputDecoration(
                              labelText: '${AppStrings.foodBillDiscount} (₹)',
                              prefixIcon: Icon(
                                Icons.local_offer_rounded,
                                size: 18,
                                color: colors.successFg,
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 38,
                                minHeight: 38,
                              ),
                              prefixText: '− ₹ ',
                            ),
                          )
                        : null,
                  ),
                  Divider(height: 1, color: colors.border),
                  _AdjustmentToggleRow(
                    switchKey: const ValueKey('toggle_round_off'),
                    icon: Icons.exposure_rounded,
                    iconBg: colors.infoSoftBg,
                    iconFg: colors.infoFg,
                    title: AppStrings.foodBillRoundOff,
                    subtitle: _showRoundOff && _roundOffMagnitudePaise > 0
                        ? '${_roundOffNegative ? '−' : '+'} ${CurrencyFormatter.formatPaise(_roundOffMagnitudePaise)}'
                        : 'Adjust final paise up or down',
                    value: _showRoundOff,
                    colors: colors,
                    disableAnimations: disableAnimations,
                    onChanged: (selected) {
                      unawaited(HapticFeedbackService.selection());
                      setState(() {
                        _showRoundOff = selected;
                        if (!selected) {
                          _roundOffMagnitudePaise = 0;
                          _roundOffNegative = false;
                          _roundOffController.clear();
                        }
                        _hasUnsavedChanges = true;
                        _formError = null;
                      });
                      _scheduleAutoSave(immediate: false);
                    },
                    expandedChild: _showRoundOff
                        ? Row(
                            children: [
                              OutlinedButton(
                                key: const ValueKey('round_off_sign_toggle'),
                                onPressed: () {
                                  unawaited(HapticFeedbackService.selection());
                                  setState(() {
                                    _roundOffNegative = !_roundOffNegative;
                                    _hasUnsavedChanges = true;
                                    _formError = null;
                                  });
                                  _scheduleAutoSave(immediate: false);
                                },
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(52, 52),
                                  padding: EdgeInsets.zero,
                                  backgroundColor: colors.surface,
                                  side: BorderSide(color: colors.borderStrong),
                                ),
                                child: Text(
                                  _roundOffNegative ? '−' : '+',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: colors.primaryFg,
                                  ),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm + 2),
                              Expanded(
                                child: AmountCalculatorField(
                                  fieldKey: const ValueKey('round_off_field'),
                                  controller: _roundOffController,
                                  focusNode: _roundOffFocusNode,
                                  calculatorTitle: AppStrings.foodBillRoundOff,
                                  calculatorIcon: Icons.exposure_rounded,
                                  calculatorIconColor: colors.infoFg,
                                  maxPaise: 999999,
                                  allowZero: false,
                                  allowEmpty: true,
                                  validator: (val) {
                                    if (val == null || val.trim().isEmpty) {
                                      return 'Enter round off amount';
                                    }
                                    final parsed =
                                        PaiseParser.parseRupeesToPaise(
                                          val,
                                          allowZero: false,
                                        );
                                    if (parsed == null) {
                                      return 'Enter an amount greater than ₹0.00';
                                    }
                                    if (parsed > maxReceiptTotalPaise) {
                                      return 'Amount exceeds ₹1,00,000.00 limit';
                                    }
                                    return null;
                                  },
                                  onChanged: (val) => setState(() {
                                    _roundOffMagnitudePaise =
                                        PaiseParser.parseRupeesToPaise(
                                          val,
                                          allowZero: true,
                                        ) ??
                                        0;
                                    _hasUnsavedChanges = true;
                                    _formError = null;
                                  }),
                                  onSubmitted: _onTextFieldBlur,
                                  decoration: InputDecoration(
                                    labelText:
                                        '${AppStrings.foodBillRoundOff} (₹)',
                                    prefixIcon: Icon(
                                      Icons.exposure_rounded,
                                      size: 18,
                                      color: colors.infoFg,
                                    ),
                                    prefixIconConstraints: const BoxConstraints(
                                      minWidth: 38,
                                      minHeight: 38,
                                    ),
                                    prefixText: '₹ ',
                                  ),
                                ),
                              ),
                            ],
                          )
                        : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryCard(ThemeData theme, AppSemanticColors colors) {
    final safeTotal = _totalPaise < 0 ? 0 : _totalPaise;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withValues(alpha: 0.45),
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.foodBillSummaryHeader,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xxs,
                  ),
                  decoration: BoxDecoration(
                    color: colors.warningBadgeBg,
                    borderRadius: AppRadius.roundedFull,
                  ),
                  child: Text(
                    AppStrings.foodBillDraftBadge,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.warningFg,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm + 2),
            _SummaryRow(
              label: '${AppStrings.foodBillSubtotalLabel} ($_totalUnitCount)',
              amountPaise: _subtotalPaise,
              colors: colors,
            ),
            _SummaryRow(
              label: _gstMode == _GstInputMode.exactAmount
                  ? AppStrings.foodBillGstHeader
                  : _gstMode == _GstInputMode.customPercent
                  ? 'GST (${PaiseParser.formatBpsLabel(_customCgstBps + _customSgstBps)})'
                  : 'GST (${PaiseParser.formatBpsLabel(_effectiveGstBps)})',
              amountPaise: _taxPaise,
              colors: colors,
            ),
            if (_serviceChargePaise > 0)
              _SummaryRow(
                label: AppStrings.foodBillServiceCharge,
                amountPaise: _serviceChargePaise,
                colors: colors,
              ),
            if (_discountPaise > 0)
              _SummaryRow(
                label: AppStrings.foodBillDiscount,
                amountPaise: -_discountPaise,
                colors: colors,
                highlightNegative: true,
              ),
            if (_signedRoundOffPaise != 0)
              _SummaryRow(
                label: AppStrings.foodBillRoundOff,
                amountPaise: _signedRoundOffPaise,
                colors: colors,
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Divider(color: colors.borderStrong, height: 1),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    AppStrings.foodBillTotalLabel,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                AnimatedPaiseCounter(
                  amountPaise: safeTotal,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.primaryFg,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBillMetadataCard(ThemeData theme, AppSemanticColors colors) {
    final canAddMore = _metadataEntries.length < _maxBillMetadataEntries;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: colors.neutralBadgeBg,
                    borderRadius: AppRadius.roundedSm,
                  ),
                  child: Icon(
                    Icons.description_outlined,
                    size: 18,
                    color: colors.textSecondary,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        AppStrings.foodBillMetadataHeader,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                      Text(
                        AppStrings.foodBillMetadataSubtitle,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                if (_metadataEntries.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xxs + 1,
                    ),
                    decoration: BoxDecoration(
                      color: colors.neutralBadgeBg,
                      borderRadius: AppRadius.roundedFull,
                    ),
                    child: Text(
                      '${_metadataEntries.length}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                ],
                TextButton.icon(
                  key: const ValueKey('metadata_add_btn'),
                  onPressed: canAddMore ? _addCustomMetadataEntry : null,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    foregroundColor: colors.primaryFg,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text(AppStrings.foodBillAddMetadataCTA),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            if (_metadataEntries.isEmpty)
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm + 4),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant.withValues(alpha: 0.45),
                  borderRadius: AppRadius.roundedMd,
                  border: Border.all(color: colors.border),
                ),
                child: Text(
                  AppStrings.foodBillMetadataEmpty,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textMuted,
                    height: 1.35,
                  ),
                ),
              )
            else
              for (var i = 0; i < _metadataEntries.length; i++) ...[
                if (i > 0) const SizedBox(height: AppSpacing.sm + 2),
                _buildMetadataRow(
                  index: i,
                  entry: _metadataEntries[i],
                  colors: colors,
                ),
              ],
          ],
        ),
      ),
    );
  }

  Widget _buildMetadataRow({
    required int index,
    required _MetadataFieldEntry entry,
    required AppSemanticColors colors,
  }) {
    final keyLabel = entry.keyController.text.trim();
    if (entry.isCustomKey) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceVariant.withValues(alpha: 0.42),
          borderRadius: AppRadius.roundedMd,
          border: Border.all(color: colors.border),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.sm + 4,
            AppSpacing.sm + 4,
            AppSpacing.xs + 2,
            AppSpacing.sm + 4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      key: ValueKey('meta_key_${entry.localId}'),
                      controller: entry.keyController,
                      focusNode: entry.keyFocusNode,
                      maxLength: _maxBillMetadataKeyLen,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) =>
                          setState(() => _hasUnsavedChanges = true),
                      onFieldSubmitted: (_) => _onTextFieldBlur(),
                      decoration: const InputDecoration(
                        labelText: AppStrings.foodBillMetadataKeyLabel,
                        hintText: AppStrings.foodBillMetadataKeyHint,
                        counterText: '',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xxs),
                  IconButton(
                    key: ValueKey('meta_delete_${entry.localId}'),
                    tooltip: AppStrings.foodBillRemoveMetadataTooltip,
                    onPressed: () => _removeMetadataEntry(index),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      foregroundColor: colors.textMuted,
                    ),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm + 2),
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.sm + 2),
                child: TextFormField(
                  key: ValueKey('meta_val_${entry.localId}'),
                  controller: entry.valueController,
                  focusNode: entry.valueFocusNode,
                  maxLength: _maxBillMetadataValueLen,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => setState(() => _hasUnsavedChanges = true),
                  onFieldSubmitted: (_) => _onTextFieldBlur(),
                  decoration: const InputDecoration(
                    labelText: AppStrings.foodBillMetadataValueLabel,
                    hintText: AppStrings.foodBillMetadataValueHint,
                    counterText: '',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: TextFormField(
            key: ValueKey('meta_val_${entry.localId}'),
            controller: entry.valueController,
            focusNode: entry.valueFocusNode,
            maxLength: _maxBillMetadataValueLen,
            onChanged: (_) => setState(() => _hasUnsavedChanges = true),
            onFieldSubmitted: (_) => _onTextFieldBlur(),
            decoration: InputDecoration(
              labelText: keyLabel.isNotEmpty
                  ? keyLabel
                  : AppStrings.foodBillMetadataValueLabel,
              hintText: AppStrings.foodBillMetadataValueHint,
              counterText: '',
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.xxs),
        IconButton(
          key: ValueKey('meta_delete_${entry.localId}'),
          tooltip: AppStrings.foodBillRemoveMetadataTooltip,
          onPressed: () => _removeMetadataEntry(index),
          style: IconButton.styleFrom(
            minimumSize: const Size(44, 44),
            foregroundColor: colors.textMuted,
          ),
          icon: const Icon(Icons.close_rounded, size: 18),
        ),
      ],
    );
  }

  Widget _buildBottomBar(ThemeData theme, AppSemanticColors colors) {
    final safeTotal = _totalPaise < 0 ? 0 : _totalPaise;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
        boxShadow: theme.brightness == Brightness.dark
            ? null
            : AppShadows.floatingSurface,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm + 4,
            AppSpacing.md,
            AppSpacing.sm + 4,
          ),
          child: Row(
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.foodBillTotalLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                  AnimatedPaiseCounter(
                    amountPaise: safeTotal,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: ElevatedButton(
                  key: const ValueKey('food_bill_primary_cta'),
                  onPressed: (_isContinuing || _isDeleting)
                      ? null
                      : () => unawaited(_onContinueToSplit()),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm + 4,
                    ),
                  ),
                  child: _isContinuing
                      ? const SpliqoProgressIndicator.compact(
                          size: 20,
                          color: AppColors.white,
                        )
                      : const Text(
                          AppStrings.foodBillContinueToSplitCTA,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              ),
              if (_savedSessionId != null) ...[
                const SizedBox(width: AppSpacing.sm + 2),
                Semantics(
                  button: true,
                  label: AppStrings.foodBillDeleteTooltip,
                  child: Tooltip(
                    message: AppStrings.foodBillDeleteTooltip,
                    child: Material(
                      color: colors.actionErrorBg,
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: const ValueKey('food_bill_delete_btn'),
                        onTap: (_isDeleting || _isContinuing)
                            ? null
                            : () => unawaited(_confirmAndDeleteDraft()),
                        child: SizedBox(
                          width: 50,
                          height: 50,
                          child: Center(
                            child: _isDeleting
                                ? const SpliqoProgressIndicator.compact(
                                    size: 18,
                                    color: AppColors.white,
                                  )
                                : const Icon(
                                    Icons.delete_outline_rounded,
                                    color: AppColors.white,
                                    size: 22,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const new({required this.state, required this.colors, this.onRetry});

  final _StatusState state;
  final AppSemanticColors colors;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (bg, fg, icon, label) = switch (state) {
      _StatusState.saving => (
        colors.primarySoftBg,
        colors.primaryFg,
        Icons.sync_rounded,
        AppStrings.foodBillSavingPill,
      ),
      _StatusState.error => (
        colors.errorSoftBg,
        colors.errorFg,
        Icons.error_outline_rounded,
        AppStrings.foodBillSaveFailedPill,
      ),
      _StatusState.saved => (
        colors.successBadgeBg,
        colors.successFg,
        Icons.cloud_done_rounded,
        AppStrings.foodBillDraftSavedPill,
      ),
      _StatusState.unsaved => (
        colors.neutralBadgeBg,
        colors.neutralBadgeFg,
        Icons.edit_rounded,
        AppStrings.foodBillUnsavedPill,
      ),
    };

    final pill = Container(
      key: ValueKey('food_bill_status_pill_${state.name}'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(color: bg, borderRadius: AppRadius.roundedFull),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: AppSpacing.xs),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );

    if (onRetry == null) {
      return pill;
    }
    return InkWell(
      onTap: onRetry,
      borderRadius: AppRadius.roundedFull,
      child: pill,
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const new({
    required this.label,
    required this.amountPaise,
    required this.colors,
    this.highlightNegative = false,
  });

  final String label;
  final int amountPaise;
  final AppSemanticColors colors;
  final bool highlightNegative;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isNeg = amountPaise < 0;
    final formatted = isNeg
        ? '− ${CurrencyFormatter.formatPaise(amountPaise.abs())}'
        : CurrencyFormatter.formatPaise(amountPaise);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ),
          Text(
            formatted,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: highlightNegative && isNeg
                  ? colors.successFg
                  : colors.textPrimary,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _GstSlabSegment extends StatelessWidget {
  const new({
    required this.segmentKey,
    required this.label,
    required this.selected,
    required this.colors,
    required this.disableAnimations,
    required this.onTap,
  });

  final Key segmentKey;
  final String label;
  final bool selected;
  final AppSemanticColors colors;
  final bool disableAnimations;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Semantics(
      button: true,
      selected: selected,
      label: 'GST $label',
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: AppRadius.roundedSm,
        child: InkWell(
          key: segmentKey,
          onTap: onTap,
          borderRadius: AppRadius.roundedSm,
          child: AnimatedContainer(
            duration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? (isDark ? colors.primarySoftBg : colors.surface)
                  : Colors.transparent,
              borderRadius: AppRadius.roundedSm,
              border: selected
                  ? Border.all(color: colors.primaryBorder)
                  : Border.all(color: Colors.transparent),
              boxShadow: selected && !isDark ? AppShadows.softCard : null,
            ),
            child: Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? colors.primaryFg : colors.textSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GstModeButton extends StatelessWidget {
  const new({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final bool selected;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? colors.primaryFg : colors.textSecondary;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.primarySoftBg : colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedMd,
          side: BorderSide(
            color: selected ? colors.primaryBorder : colors.border,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: InkWell(
          key: buttonKey,
          onTap: onTap,
          borderRadius: AppRadius.roundedMd,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 2,
                vertical: AppSpacing.xs + 2,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 16, color: fg),
                  const SizedBox(width: AppSpacing.xs + 2),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: fg,
                        fontWeight: selected
                            ? FontWeight.w800
                            : FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TaxSplitItem extends StatelessWidget {
  const new({
    required this.label,
    required this.amountPaise,
    required this.colors,
  });

  final String label;
  final int amountPaise;
  final AppSemanticColors colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(
          CurrencyFormatter.formatPaise(amountPaise),
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.textPrimary,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _AdjustmentToggleRow extends StatelessWidget {
  const new({
    required this.switchKey,
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.colors,
    required this.disableAnimations,
    required this.onChanged,
    this.expandedChild,
  });

  final Key switchKey;
  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final String title;
  final String subtitle;
  final bool value;
  final AppSemanticColors colors;
  final bool disableAnimations;
  final ValueChanged<bool> onChanged;
  final Widget? expandedChild;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final inputSection = expandedChild != null
        ? Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.sm + 4,
              0,
              AppSpacing.sm + 4,
              AppSpacing.sm + 4,
            ),
            child: expandedChild,
          )
        : const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () => onChanged(!value),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 58),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 4,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: iconBg,
                      borderRadius: AppRadius.roundedSm,
                    ),
                    child: Icon(icon, size: 18, color: iconFg),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        Text(
                          subtitle,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: value ? iconFg : colors.textMuted,
                            fontWeight: value
                                ? FontWeight.w700
                                : FontWeight.w500,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Switch(
                    key: switchKey,
                    value: value,
                    onChanged: onChanged,
                    activeThumbColor: colors.surface,
                    activeTrackColor: colors.primaryFg,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (disableAnimations)
          inputSection
        else
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: inputSection,
          ),
      ],
    );
  }
}
