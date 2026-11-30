import 'dart:ui';
import 'package:equatable/equatable.dart';
import 'package:pos_apps_umkm/domain/entities/pos_entities.dart';

/// Kategori mode pemindaian AI Dish Recognition yang dipetakan ke parameter API `type`.
enum DishRecognitionCategory {
  paket('packet'),
  satuan('nonpacket');

  final String apiType;
  const DishRecognitionCategory(this.apiType);
}

/// Representasi kotak deteksi AI di atas foto atau frame kamera.
/// Koordinat [normalizedRect] berada pada rentang `0.0..1.0` relatif terhadap
/// ukuran container foto sehingga posisinya presisi di Tablet maupun HP.
class DishDetectedBox extends Equatable {
  final String label;
  final int price;
  final Rect normalizedRect;
  final PosProduct product;
  final String fallbackAsset;
  final int qty;
  final double? confidence;
  final bool isFromServerCoordinates;

  const DishDetectedBox({
    required this.label,
    required this.price,
    required this.normalizedRect,
    required this.product,
    required this.fallbackAsset,
    this.qty = 1,
    this.confidence,
    this.isFromServerCoordinates = false,
  });

  /// Menghasilkan daftar bounding box visual untuk item terdeteksi ketika
  /// pratinjau berlangsung secara real-time atau ketika server belum menyertakan
  /// koordinat `bbox` numerik per item.
  static List<DishDetectedBox> buildDisplayBoxes({
    required List<DishOrderLine> lines,
    required DishRecognitionCategory category,
    List<Rect?> serverBboxes = const [],
  }) {
    if (lines.isEmpty) return const [];

    if (lines.length == 1) {
      final first = lines.first;
      final serverRect =
          serverBboxes.isNotEmpty ? serverBboxes.first : null;
      final defaultSingleRect = category == DishRecognitionCategory.paket
          ? const Rect.fromLTRB(0.12, 0.12, 0.88, 0.88)
          : const Rect.fromLTRB(0.14, 0.14, 0.86, 0.86);
      return [
        DishDetectedBox(
          label: first.product.name,
          price: first.product.basePrice,
          normalizedRect: serverRect ?? defaultSingleRect,
          product: first.product,
          fallbackAsset: first.fallbackAsset,
          qty: first.qty,
          confidence: first.confidence,
          isFromServerCoordinates: serverRect != null,
        ),
      ];
    }

    const presetSlots = <Rect>[
      Rect.fromLTRB(0.10, 0.14, 0.54, 0.58),
      Rect.fromLTRB(0.42, 0.38, 0.90, 0.86),
      Rect.fromLTRB(0.56, 0.12, 0.92, 0.46),
      Rect.fromLTRB(0.08, 0.54, 0.46, 0.88),
    ];

    final boxes = <DishDetectedBox>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final serverRect = i < serverBboxes.length ? serverBboxes[i] : null;
      final fallbackRect = i < presetSlots.length
          ? presetSlots[i]
          : Rect.fromLTRB(
              0.08 + ((i % 2) * 0.44),
              0.14 + (((i ~/ 2) % 2) * 0.38),
              0.48 + ((i % 2) * 0.44),
              0.50 + (((i ~/ 2) % 2) * 0.36),
            );
      boxes.add(
        DishDetectedBox(
          label: line.product.name,
          price: line.product.basePrice,
          normalizedRect: serverRect ?? fallbackRect,
          product: line.product,
          fallbackAsset: line.fallbackAsset,
          qty: line.qty,
          confidence: line.confidence,
          isFromServerCoordinates: serverRect != null,
        ),
      );
    }
    return boxes;
  }

  @override
  List<Object?> get props => [
        label,
        price,
        normalizedRect,
        product,
        fallbackAsset,
        qty,
        confidence,
        isFromServerCoordinates,
      ];
}

/// Baris item makanan terdeteksi pada panel Detail Pesanan.
class DishOrderLine extends Equatable {
  final PosProduct product;
  final int qty;
  final String fallbackAsset;
  final double? confidence;

  const DishOrderLine({
    required this.product,
    required this.qty,
    required this.fallbackAsset,
    this.confidence,
  });

  int get subtotal => product.basePrice * qty;

  DishOrderLine copyWith({
    PosProduct? product,
    int? qty,
    String? fallbackAsset,
    double? confidence,
  }) {
    return DishOrderLine(
      product: product ?? this.product,
      qty: qty ?? this.qty,
      fallbackAsset: fallbackAsset ?? this.fallbackAsset,
      confidence: confidence ?? this.confidence,
    );
  }

  @override
  List<Object?> get props => [product, qty, fallbackAsset, confidence];
}

/// Hasil pemrosesan satu tangkapan gambar hidangan dari kamera/AI backend.
class DishRecognitionResult extends Equatable {
  final bool isRecognized;
  final List<DishOrderLine> items;
  final List<DishDetectedBox> boxes;
  final String? annotatedImageUrl;
  final int unrecognizedCount;
  final int totalItems;
  final int grandTotal;

  const DishRecognitionResult({
    required this.isRecognized,
    this.items = const [],
    this.boxes = const [],
    this.annotatedImageUrl,
    this.unrecognizedCount = 0,
    this.totalItems = 0,
    this.grandTotal = 0,
  });

  const DishRecognitionResult.unrecognized({
    this.annotatedImageUrl,
    this.unrecognizedCount = 0,
  })  : isRecognized = false,
        items = const [],
        boxes = const [],
        totalItems = 0,
        grandTotal = 0;

  /// Mengembalikan daftar item pesanan terdeteksi, mendukung respons langsung
  /// dari endpoint AI backend (`items`) maupun simulasi overlay box lokal (`boxes`).
  List<DishOrderLine> get effectiveLines {
    if (items.isNotEmpty) return items;
    return [
      for (final box in boxes)
        DishOrderLine(
          product: box.product,
          qty: 1,
          fallbackAsset: box.fallbackAsset,
        ),
    ];
  }

  @override
  List<Object?> get props => [
        isRecognized,
        items,
        boxes,
        annotatedImageUrl,
        unrecognizedCount,
        totalItems,
        grandTotal,
      ];
}
