import 'package:equatable/equatable.dart';
import 'package:pos_apps_umkm/data/models/pos_catalog_dto.dart';
import 'package:pos_apps_umkm/domain/entities/dish_recognition_models.dart';
import 'package:pos_apps_umkm/domain/entities/pos_entities.dart';

/// DTO item hasil deteksi keranjang dari `POST /api/v1/pos/recognize`
/// (`#/definitions/service.RecognizeCartItem`).
class RecognizeCartItemDto extends Equatable {
  final int productId;
  final String sku;
  final String name;
  final int price;
  final int quantity;
  final int subtotal;
  final double confidence;
  final int currentStock;
  final bool trackStock;
  final String? imageUrl;

  const RecognizeCartItemDto({
    required this.productId,
    required this.sku,
    required this.name,
    required this.price,
    required this.quantity,
    required this.subtotal,
    required this.confidence,
    required this.currentStock,
    required this.trackStock,
    this.imageUrl,
  });

  factory RecognizeCartItemDto.fromJson(Map<String, dynamic> json) {
    final parsedQty = (json['quantity'] as num?)?.toInt() ?? 1;
    return RecognizeCartItemDto(
      productId: (json['product_id'] as num?)?.toInt() ?? 0,
      sku: (json['sku'] as String?)?.trim() ?? '',
      name: (json['name'] as String?)?.trim() ?? '',
      price: (json['price'] as num?)?.round() ?? 0,
      quantity: parsedQty > 0 ? parsedQty : 1,
      subtotal: (json['subtotal'] as num?)?.round() ?? 0,
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
      currentStock: (json['current_stock'] as num?)?.toInt() ?? 0,
      trackStock: json['track_stock'] as bool? ?? true,
      imageUrl: PosCatalogItemDto.normalizeImageUrl(
        json['image_url'] as String?,
      ),
    );
  }

  DishOrderLine toOrderLine({
    required Map<int, PosProduct> catalogById,
    required DishRecognitionCategory category,
  }) {
    final fallbackAsset = category == DishRecognitionCategory.paket
        ? 'assets/images/dish_menu_paket.png'
        : 'assets/images/dish_satuan_nasi.png';

    final unitPrice = price > 0
        ? price
        : (quantity > 0 && subtotal > 0 ? (subtotal ~/ quantity) : 0);
    final normalizedStock = trackStock ? currentStock : 99;
    final existing = catalogById[productId];

    final PosProduct resolvedProduct;
    if (existing != null) {
      resolvedProduct = existing.copyWith(
        name: name.isNotEmpty ? name : existing.name,
        sku: sku.isNotEmpty ? sku : existing.sku,
        basePrice: unitPrice > 0 ? unitPrice : existing.basePrice,
        stock: trackStock ? currentStock : existing.stock,
        imageUrl: (imageUrl != null && imageUrl!.isNotEmpty)
            ? imageUrl
            : existing.imageUrl,
      );
    } else {
      resolvedProduct = PosProduct(
        id: productId,
        sku: sku,
        name: name.isNotEmpty ? name : 'Menu #$productId',
        basePrice: unitPrice,
        categoryId: 0,
        categoryName: category == DishRecognitionCategory.paket
            ? 'Menu Paket'
            : 'Menu Satuan',
        stock: normalizedStock,
        description: 'Terdeteksi oleh AI Dish Recognition',
        packagingInfo: category == DishRecognitionCategory.paket
            ? 'Menu Paket'
            : 'Menu Satuan',
        imageUrl: imageUrl ?? '',
      );
    }

    return DishOrderLine(
      product: resolvedProduct,
      qty: quantity,
      fallbackAsset: fallbackAsset,
      confidence: confidence > 0 ? confidence : null,
    );
  }

  @override
  List<Object?> get props => [
        productId,
        sku,
        name,
        price,
        quantity,
        subtotal,
        confidence,
        currentStock,
        trackStock,
        imageUrl,
      ];
}

/// DTO respons hasil pengenalan hidangan (`#/definitions/service.RecognizeCartResult`).
class RecognizeCartResultDto extends Equatable {
  final String? annotatedImageUrl;
  final int grandTotal;
  final int totalItems;
  final int unrecognizedCount;
  final List<RecognizeCartItemDto> items;

  const RecognizeCartResultDto({
    this.annotatedImageUrl,
    required this.grandTotal,
    required this.totalItems,
    required this.unrecognizedCount,
    required this.items,
  });

  factory RecognizeCartResultDto.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'] as List? ?? const [];
    return RecognizeCartResultDto(
      annotatedImageUrl: PosCatalogItemDto.normalizeImageUrl(
        json['annotated_image_url'] as String?,
      ),
      grandTotal: (json['grand_total'] as num?)?.round() ?? 0,
      totalItems: (json['total_items'] as num?)?.toInt() ?? 0,
      unrecognizedCount: (json['unrecognized_count'] as num?)?.toInt() ?? 0,
      items: rawItems
          .whereType<Map<String, dynamic>>()
          .map(RecognizeCartItemDto.fromJson)
          .toList(),
    );
  }

  DishRecognitionResult toEntity({
    required List<PosProduct> catalogProducts,
    required DishRecognitionCategory category,
  }) {
    final catalogById = <int, PosProduct>{
      for (final product in catalogProducts) product.id: product,
    };

    final orderLines = items
        .where((item) => item.productId > 0 || item.name.isNotEmpty)
        .map(
          (item) => item.toOrderLine(
            catalogById: catalogById,
            category: category,
          ),
        )
        .toList();

    if (orderLines.isEmpty) {
      return DishRecognitionResult.unrecognized(
        annotatedImageUrl: annotatedImageUrl,
        unrecognizedCount: unrecognizedCount,
      );
    }

    final computedTotalItems = totalItems > 0
        ? totalItems
        : orderLines.fold<int>(0, (sum, line) => sum + line.qty);
    final computedGrandTotal = grandTotal > 0
        ? grandTotal
        : orderLines.fold<int>(0, (sum, line) => sum + line.subtotal);

    return DishRecognitionResult(
      isRecognized: true,
      items: orderLines,
      annotatedImageUrl: annotatedImageUrl,
      unrecognizedCount: unrecognizedCount,
      totalItems: computedTotalItems,
      grandTotal: computedGrandTotal,
    );
  }

  @override
  List<Object?> get props => [
        annotatedImageUrl,
        grandTotal,
        totalItems,
        unrecognizedCount,
        items,
      ];
}
