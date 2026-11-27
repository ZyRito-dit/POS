import 'dart:ui';
import 'package:equatable/equatable.dart';
import 'package:pos_apps_umkm/domain/entities/pos_entities.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/dish_recognition_screen.dart';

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

  const DishOrderLine({
    required this.product,
    required this.qty,
    required this.fallbackAsset,
  });

  int get subtotal => product.basePrice * qty;

  DishOrderLine copyWith({
    PosProduct? product,
    int? qty,
    String? fallbackAsset,
  }) {
    return DishOrderLine(
      product: product ?? this.product,
      qty: qty ?? this.qty,
      fallbackAsset: fallbackAsset ?? this.fallbackAsset,
    );
  }

  @override
  List<Object?> get props => [product, qty, fallbackAsset];
}

/// Hasil pemrosesan satu tangkapan gambar hidangan.
class DishRecognitionResult extends Equatable {
  final bool isRecognized;
  final List<DishDetectedBox> boxes;

  const DishRecognitionResult({
    required this.isRecognized,
    this.boxes = const [],
  });

  const DishRecognitionResult.unrecognized()
      : isRecognized = false,
        boxes = const [];

  @override
  List<Object?> get props => [isRecognized, boxes];
}

/// Pemeta hasil deteksi hidangan berdasarkan mode kategori (Paket vs Satuan)
/// dengan sinkronisasi otomatis ke produk katalog aktif jika tersedia.
class DishRecognitionMatcher {
  DishRecognitionMatcher._();

  static DishRecognitionResult buildResult({
    required DishRecognitionCategory category,
    required List<PosProduct> catalogProducts,
    int captureSequence = 0,
  }) {
    if (category == DishRecognitionCategory.paket) {
      final matched = _findOrFallback(
        catalogProducts: catalogProducts,
        keywords: const ['paket', 'semur', 'nasi'],
        fallbackId: 9101,
        fallbackSku: 'DR-PKT-001',
        fallbackName: 'Nasi Semur Daging Sapi',
        fallbackPrice: 48000,
        fallbackCategory: 'Menu Paket',
      );

      return DishRecognitionResult(
        isRecognized: true,
        boxes: [
          DishDetectedBox(
            label: matched.name,
            price: matched.basePrice,
            normalizedRect: const Rect.fromLTRB(0.14, 0.12, 0.86, 0.88),
            product: matched,
            fallbackAsset: 'assets/images/dish_menu_paket.png',
          ),
        ],
      );
    }

    // Mode Satuan memisahkan setiap komponen hidangan ke bounding box terpisah.
    final isSecondTray = captureSequence % 2 == 1;
    if (isSecondTray) {
      final riceAlt = _findOrFallback(
        catalogProducts: catalogProducts,
        keywords: const ['pilau', 'goreng', 'nasi'],
        fallbackId: 9203,
        fallbackSku: 'DR-STN-003',
        fallbackName: 'Nasi Pilau',
        fallbackPrice: 13000,
        fallbackCategory: 'Makanan',
        excludeId: 9201,
      );
      final sideAlt = _findOrFallback(
        catalogProducts: catalogProducts,
        keywords: const ['kari', 'ayam'],
        fallbackId: 9204,
        fallbackSku: 'DR-STN-004',
        fallbackName: 'Kari Ayam Manis',
        fallbackPrice: 38000,
        fallbackCategory: 'Makanan',
        excludeId: riceAlt.id,
      );

      return DishRecognitionResult(
        isRecognized: true,
        boxes: [
          DishDetectedBox(
            label: riceAlt.name,
            price: riceAlt.basePrice,
            normalizedRect: const Rect.fromLTRB(0.10, 0.16, 0.56, 0.62),
            product: riceAlt,
            fallbackAsset: 'assets/images/dish_satuan_nasi.png',
          ),
          DishDetectedBox(
            label: sideAlt.name,
            price: sideAlt.basePrice,
            normalizedRect: const Rect.fromLTRB(0.46, 0.38, 0.90, 0.88),
            product: sideAlt,
            fallbackAsset: 'assets/images/dish_satuan_ayam.png',
          ),
        ],
      );
    }

    final rice = _findOrFallback(
      catalogProducts: catalogProducts,
      keywords: const ['nasi putih', 'nasi'],
      fallbackId: 9201,
      fallbackSku: 'DR-STN-001',
      fallbackName: 'Nasi Putih',
      fallbackPrice: 10000,
      fallbackCategory: 'Makanan',
    );
    final sideDish = _findOrFallback(
      catalogProducts: catalogProducts,
      keywords: const ['semur', 'daging', 'ayam', 'lauk'],
      fallbackId: 9202,
      fallbackSku: 'DR-STN-002',
      fallbackName: 'Semur Daging Sapi',
      fallbackPrice: 48000,
      fallbackCategory: 'Makanan',
      excludeId: rice.id,
    );

    return DishRecognitionResult(
      isRecognized: true,
      boxes: [
        DishDetectedBox(
          label: rice.name,
          price: rice.basePrice,
          normalizedRect: const Rect.fromLTRB(0.16, 0.16, 0.56, 0.58),
          product: rice,
          fallbackAsset: 'assets/images/dish_satuan_nasi.png',
        ),
        DishDetectedBox(
          label: sideDish.name,
          price: sideDish.basePrice,
          normalizedRect: const Rect.fromLTRB(0.28, 0.38, 0.86, 0.86),
          product: sideDish,
          fallbackAsset: 'assets/images/dish_satuan_ayam.png',
        ),
      ],
    );
  }

  static PosProduct _findOrFallback({
    required List<PosProduct> catalogProducts,
    required List<String> keywords,
    required int fallbackId,
    required String fallbackSku,
    required String fallbackName,
    required int fallbackPrice,
    required String fallbackCategory,
    int? excludeId,
  }) {
    final available = catalogProducts
        .where((p) => !p.isOutOfStock && p.id != excludeId)
        .toList();

    for (final keyword in keywords) {
      for (final product in available) {
        if (product.name.toLowerCase().contains(keyword)) {
          return product;
        }
      }
    }

    return PosProduct(
      id: fallbackId,
      sku: fallbackSku,
      name: fallbackName,
      basePrice: fallbackPrice,
      categoryId: 0,
      categoryName: fallbackCategory,
      stock: 99,
      description: 'Menu terdeteksi melalui AI Dish Recognition',
      packagingInfo: fallbackCategory,
      imageUrl: '',
    );
  }
}
