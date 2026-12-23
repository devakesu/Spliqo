import 'dart:async';
import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:spliqo/core/errors/failures.dart';

/// Maximum bytes allowed per receipt image or PDF (`shared/limits.json`).
const int maxReceiptFileBytes = 8 * 1024 * 1024;

/// Maximum pages allowed in a single multi-page scan (`shared/limits.json`).
const int maxReceiptPages = 5;

/// Representation of a validated receipt image (legacy helper kept compatible).
@immutable
class ReceiptImageFile {
  const new({
    required this.bytes,
    required this.filename,
    required this.mimeType,
    required this.sizeInBytes,
  });

  final Uint8List bytes;
  final String filename;
  final String mimeType;
  final int sizeInBytes;

  double get sizeInMb => sizeInBytes / (1024 * 1024);
}

/// Representation of a validated receipt image or PDF document ready for upload.
@immutable
class ReceiptDocumentFile {
  const new({
    required this.bytes,
    required this.filename,
    required this.mimeType,
    required this.sizeInBytes,
  });

  final Uint8List bytes;
  final String filename;
  final String mimeType;
  final int sizeInBytes;

  bool get isPdf => mimeType == 'application/pdf';
}

/// One or more validated receipt files returned by scanner, gallery, or PDF picker.
@immutable
class ReceiptUploadBundle {
  const new({required this.documents});

  final List<ReceiptDocumentFile> documents;

  bool get isPdf => documents.isNotEmpty && documents.first.isPdf;

  List<Uint8List> get previewImagePages =>
      documents.where((d) => !d.isPdf).map((d) => d.bytes).toList();
}

/// Service enforcing magic-byte validation for receipt uploads.
/// JPEG: [0xFF, 0xD8, 0xFF]
/// PNG:  [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
/// WEBP: `RIFF....WEBP`
/// PDF:  `%PDF-`
class ReceiptImageService {
  const new({this.picker});

  final ImagePicker? picker;

  ImagePicker get _effectivePicker => picker ?? ImagePicker();

  /// Validates magic bytes of raw image bytes (JPEG/PNG) and returns a [ReceiptImageFile].
  ReceiptImageFile validateBytes(List<int> rawBytes, {String? filename}) {
    if (rawBytes.length < 4) {
      throw const Failure(
        code: 'invalid_image_file',
        message: 'The selected file is too small or empty.',
      );
    }

    final bytes = rawBytes is Uint8List
        ? rawBytes
        : Uint8List.fromList(rawBytes);

    final isJpeg = bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    final isPng = _isPngBytes(bytes);

    if (!isJpeg && !isPng) {
      throw const Failure(
        code: 'invalid_magic_bytes',
        message: 'Unsupported image format. Please capture a real JPEG or PNG receipt photo.',
      );
    }

    final mimeType = isJpeg ? 'image/jpeg' : 'image/png';
    final resolvedFilename =
        filename ?? (isJpeg ? 'receipt.jpg' : 'receipt.png');

    return ReceiptImageFile(
      bytes: bytes,
      filename: resolvedFilename,
      mimeType: mimeType,
      sizeInBytes: bytes.length,
    );
  }

  /// Validates raw receipt image (JPEG/PNG/WEBP) or PDF bytes and size cap.
  ReceiptDocumentFile validateDocumentBytes(
    List<int> rawBytes, {
    String? filename,
  }) {
    if (rawBytes.length < 5) {
      throw const Failure(
        code: 'invalid_receipt_file',
        message: 'The selected file is too small or empty.',
      );
    }

    if (rawBytes.length > maxReceiptFileBytes) {
      throw const Failure(
        code: 'file_too_large',
        message: 'Receipt file exceeds the 8 MB limit.',
      );
    }

    final bytes = rawBytes is Uint8List
        ? rawBytes
        : Uint8List.fromList(rawBytes);
    final mimeType = _detectSupportedMime(bytes);
    if (mimeType == null) {
      throw const Failure(
        code: 'invalid_magic_bytes',
        message: 'Unsupported format. Please select a JPEG, PNG, WEBP image or PDF bill.',
      );
    }

    final fallbackName = switch (mimeType) {
      'image/jpeg' => 'receipt.jpg',
      'image/png' => 'receipt.png',
      'image/webp' => 'receipt.webp',
      'application/pdf' => 'receipt.pdf',
      _ => 'receipt.bin',
    };

    return ReceiptDocumentFile(
      bytes: bytes,
      filename: (filename != null && filename.trim().isNotEmpty)
          ? filename.trim()
          : fallbackName,
      mimeType: mimeType,
      sizeInBytes: bytes.length,
    );
  }

  /// Captures or picks a receipt image from [source] and validates its magic bytes.
  Future<ReceiptImageFile?> pickAndValidateReceipt({
    required ImageSource source,
  }) async {
    final pickedFile = await _effectivePicker.pickImage(
      source: source,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 85,
    );

    if (pickedFile == null) {
      return null;
    }

    final bytes = await pickedFile.readAsBytes();
    return validateBytes(bytes, filename: pickedFile.name);
  }

  static bool _isPngBytes(Uint8List bytes) =>
      bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A;

  static bool _isWebpBytes(Uint8List bytes) =>
      bytes.length >= 12 &&
      bytes[0] == 0x52 && // R
      bytes[1] == 0x49 && // I
      bytes[2] == 0x46 && // F
      bytes[3] == 0x46 && // F
      bytes[8] == 0x57 && // W
      bytes[9] == 0x45 && // E
      bytes[10] == 0x42 && // B
      bytes[11] == 0x50; // P

  static bool _isPdfBytes(Uint8List bytes) =>
      bytes.length >= 5 &&
      bytes[0] == 0x25 && // %
      bytes[1] == 0x50 && // P
      bytes[2] == 0x44 && // D
      bytes[3] == 0x46 && // F
      bytes[4] == 0x2D; // -

  static String? _detectSupportedMime(Uint8List bytes) {
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (_isPngBytes(bytes)) {
      return 'image/png';
    }
    if (_isWebpBytes(bytes)) {
      return 'image/webp';
    }
    if (_isPdfBytes(bytes)) {
      return 'application/pdf';
    }
    return null;
  }
}

/// Platform-aware capture service for native document scanning (ML Kit on Android,
/// VisionKit on iOS), single gallery image picking, and PDF bill import.
class ReceiptCaptureService {
  const new({
    this.imageService = const ReceiptImageService(),
    this.scanPagesDelegate,
    this.pickGalleryDelegate,
    this.pickPdfDelegate,
    this.compressImageDelegate,
    this.cleanCacheDelegate,
  });

  final ReceiptImageService imageService;

  /// Optional test delegate returning raw scanned file paths (null on cancel).
  final Future<List<String>?> Function(int maxPages)? scanPagesDelegate;

  /// Optional test delegate returning a picked gallery file (null on cancel).
  final Future<ReceiptDocumentFile?> Function()? pickGalleryDelegate;

  /// Optional test delegate returning a picked PDF file (null on cancel).
  final Future<ReceiptDocumentFile?> Function()? pickPdfDelegate;

  /// Optional test delegate compressing an image file at the given path into JPEG bytes.
  final Future<Uint8List> Function(String path)? compressImageDelegate;

  /// Optional test delegate clearing scanner cache files.
  final Future<void> Function()? cleanCacheDelegate;

  /// Opens the native multi-page document scanner, compresses pages to ~1280px wide,
  /// strips EXIF metadata, validates magic bytes, and cleans temporary cache files.
  Future<ReceiptUploadBundle?> scanReceiptPages({
    int maxPages = maxReceiptPages,
  }) async {
    try {
      final paths = scanPagesDelegate != null
          ? await scanPagesDelegate!(maxPages)
          : await _invokeNativeScanner(maxPages);

      if (paths == null || paths.isEmpty) {
        return null;
      }

      final limitedPaths = paths.length > maxPages
          ? paths.sublist(0, maxPages)
          : paths;
      final documents = <ReceiptDocumentFile>[];

      for (var i = 0; i < limitedPaths.length; i++) {
        final path = limitedPaths[i];
        final compressedBytes = compressImageDelegate != null
            ? await compressImageDelegate!(path)
            : await _compressScannedFile(path);
        documents.add(
          imageService.validateDocumentBytes(
            compressedBytes,
            filename: 'scan_page_${i + 1}.jpg',
          ),
        );
      }

      return ReceiptUploadBundle(documents: documents);
    } on Failure {
      rethrow;
    } on CunningDocumentScannerException catch (e) {
      if (e.code == 'permission_denied') {
        throw const Failure(
          code: 'camera_permission_denied',
          message: 'Camera access is needed to scan receipts. Enable it in Settings or import from Gallery.',
        );
      }
      throw Failure(
        code: 'scanner_error',
        message: 'Could not open document scanner: ${e.message}',
      );
    } on Object catch (e) {
      throw Failure(code: 'scanner_error', message: 'Document scan failed: $e');
    } finally {
      // SECURITY: Remove temporary scanned files after reading into memory (§15.2.7).
      if (cleanCacheDelegate != null) {
        unawaited(cleanCacheDelegate!());
      } else if (scanPagesDelegate == null) {
        try {
          unawaited(CunningDocumentScanner.cleanCache());
        } on Object catch (_) {
          // Best-effort cleanup; ignore on unsupported test platforms.
        }
      }
    }
  }

  /// Picks a single receipt image from the photo gallery and validates it.
  Future<ReceiptUploadBundle?> pickGalleryImage() async {
    try {
      if (pickGalleryDelegate != null) {
        final doc = await pickGalleryDelegate!();
        return doc == null ? null : ReceiptUploadBundle(documents: [doc]);
      }

      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1280,
        maxHeight: 2560,
        imageQuality: 85,
      );
      if (picked == null) {
        return null;
      }

      final bytes = await picked.readAsBytes();
      final doc = imageService.validateDocumentBytes(
        bytes,
        filename: picked.name,
      );
      return ReceiptUploadBundle(documents: [doc]);
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure(
        code: 'gallery_pick_failed',
        message: 'Could not load image from gallery: $e',
      );
    }
  }

  /// Picks up to [maxImages] ticket/receipt photos from the photo gallery.
  Future<ReceiptUploadBundle?> pickMultipleGalleryImages({
    int maxImages = maxReceiptPages,
  }) async {
    try {
      final picker = ImagePicker();
      final pickedList = await picker.pickMultiImage(
        maxWidth: 1280,
        maxHeight: 2560,
        imageQuality: 85,
        limit: maxImages,
      );
      if (pickedList.isEmpty) {
        return null;
      }
      final capped = pickedList.length > maxImages
          ? pickedList.sublist(0, maxImages)
          : pickedList;
      final documents = <ReceiptDocumentFile>[];
      for (final picked in capped) {
        final bytes = await picked.readAsBytes();
        documents.add(
          imageService.validateDocumentBytes(bytes, filename: picked.name),
        );
      }
      return ReceiptUploadBundle(documents: documents);
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure(
        code: 'gallery_pick_failed',
        message: 'Could not load images from gallery: $e',
      );
    }
  }

  /// Picks a single PDF bill from device storage and validates `%PDF-` magic bytes.
  Future<ReceiptUploadBundle?> pickPdfReceipt() async {
    try {
      if (pickPdfDelegate != null) {
        final doc = await pickPdfDelegate!();
        return doc == null ? null : ReceiptUploadBundle(documents: [doc]);
      }

      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      if (picked == null) {
        return null;
      }

      final size = picked.lengthSync() ?? await picked.length();
      if (size != null && size > maxReceiptFileBytes) {
        throw const Failure(
          code: 'file_too_large',
          message: 'PDF file exceeds the 8 MB limit.',
        );
      }

      final bytes = await picked.readAsBytes();
      final doc = imageService.validateDocumentBytes(
        bytes,
        filename: picked.name,
      );
      if (!doc.isPdf) {
        throw const Failure(
          code: 'invalid_magic_bytes',
          message: 'The selected file is not a valid PDF document.',
        );
      }
      return ReceiptUploadBundle(documents: [doc]);
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure(
        code: 'pdf_pick_failed',
        message: 'Could not load PDF file: $e',
      );
    }
  }

  Future<List<String>?> _invokeNativeScanner(int maxPages) async {
    final result = await CunningDocumentScanner.scanDocuments(
      noOfPages: maxPages,
      iosScannerOptions: IosScannerOptions(
        imageFormat: IosImageFormat.jpg,
        jpgCompressionQuality: 0.9,
      ),
    );
    return result?.images;
  }

  Future<Uint8List> _compressScannedFile(String path) async {
    try {
      final compressed = await FlutterImageCompress.compressWithFile(
        path,
        minWidth: 1280,
        minHeight: 1280,
        quality: 85,
      );
      if (compressed != null && compressed.isNotEmpty) {
        return compressed;
      }
    } on Object catch (_) {
      // Fallback to raw bytes if platform compressor fails; server re-encodes anyway.
    }
    return await File(path).readAsBytes();
  }
}
