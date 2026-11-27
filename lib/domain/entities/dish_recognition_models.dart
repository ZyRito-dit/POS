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

  const DishDetectedBox({
    required this.label,
    required this.price,
    required this.normalizedRect,
    required this.product,
    required this.fallbackAsset,
  });

  @override
  List<Object?> get props => [
        label,
        price,
        normalizedRect,
        product,
        fallbackAsset,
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
