import 'dart:math' as math;
import 'dart:ui';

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
  final int? currentStock;
  final bool trackStock;
  final String? imageUrl;
  final Rect? normalizedBbox;

  const RecognizeCartItemDto({
    required this.productId,
    required this.sku,
    required this.name,
    required this.price,
    required this.quantity,
    required this.subtotal,
    required this.confidence,
    this.currentStock,
    required this.trackStock,
    this.imageUrl,
    this.normalizedBbox,
  });

  factory RecognizeCartItemDto.fromJson(
    Map<String, dynamic> json, {
    double? imageWidth,
    double? imageHeight,
  }) {
    final parsedQty = (json['quantity'] as num?)?.toInt();
    final itemImgW = (json['image_width'] as num?)?.toDouble() ?? imageWidth;
    final itemImgH = (json['image_height'] as num?)?.toDouble() ?? imageHeight;
    return RecognizeCartItemDto(
      productId: (json['product_id'] as num?)?.toInt() ?? 0,
      sku: (json['sku'] as String?)?.trim() ?? '',
      name: (json['name'] as String?)?.trim() ?? '',
      price: (json['price'] as num?)?.round() ?? 0,
      quantity: parsedQty != null ? math.max(0, parsedQty) : 1,
      subtotal: (json['subtotal'] as num?)?.round() ?? 0,
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
      currentStock: (json['current_stock'] as num?)?.toInt(),
      trackStock: json['track_stock'] as bool? ?? true,
      imageUrl: PosCatalogItemDto.normalizeImageUrl(
        json['image_url'] as String?,
      ),
      normalizedBbox: _parseNormalizedBbox(
        json['bbox'] ?? json['bounding_box'] ?? json['box'] ?? json['rect'],
        imageWidth: itemImgW,
        imageHeight: itemImgH,
      ),
    );
  }

  static Rect? _parseNormalizedBbox(
    dynamic raw, {
    double? imageWidth,
    double? imageHeight,
  }) {
    double normalizeX(double v) {
      if (v > 1.5 && imageWidth != null && imageWidth > 0) {
        return (v / imageWidth).clamp(0.0, 1.0);
      }
      return v.clamp(0.0, 1.0);
    }

    double normalizeY(double v) {
      if (v > 1.5 && imageHeight != null && imageHeight > 0) {
        return (v / imageHeight).clamp(0.0, 1.0);
      }
      return v.clamp(0.0, 1.0);
    }

    if (raw is List && raw.length >= 4) {
      final nums = raw.map((e) => (e as num?)?.toDouble()).toList();
      if (nums.any((e) => e == null || !e.isFinite)) return null;
      final x1 = normalizeX(nums[0]!);
      final y1 = normalizeY(nums[1]!);
      final x2 = normalizeX(nums[2]!);
      final y2 = normalizeY(nums[3]!);
      if (x2 > x1 && y2 > y1) {
        return Rect.fromLTRB(x1, y1, x2, y2);
      }
    }

    if (raw is Map<String, dynamic>) {
      final l = (raw['left'] ?? raw['x1'] ?? raw['xmin']) as num?;
      final t = (raw['top'] ?? raw['y1'] ?? raw['ymin']) as num?;
      final r = (raw['right'] ?? raw['x2'] ?? raw['xmax']) as num?;
      final b = (raw['bottom'] ?? raw['y2'] ?? raw['ymax']) as num?;
      if (l != null &&
          t != null &&
          r != null &&
          b != null &&
          l.isFinite &&
          t.isFinite &&
          r.isFinite &&
          b.isFinite) {
        final nl = normalizeX(l.toDouble());
        final nt = normalizeY(t.toDouble());
        final nr = normalizeX(r.toDouble());
        final nb = normalizeY(b.toDouble());
        if (nr > nl && nb > nt) {
          return Rect.fromLTRB(nl, nt, nr, nb);
        }
      }

      final x = raw['x'] as num?;
      final y = raw['y'] as num?;
      final w = (raw['w'] ?? raw['width']) as num?;
      final h = (raw['h'] ?? raw['height']) as num?;
      if (x != null &&
          y != null &&
          w != null &&
          h != null &&
          x.isFinite &&
          y.isFinite &&
          w.isFinite &&
          h.isFinite) {
        final nx = normalizeX(x.toDouble());
        final ny = normalizeY(y.toDouble());
        final nr = normalizeX((x + w).toDouble());
        final nb = normalizeY((y + h).toDouble());
        if (nr > nx && nb > ny) {
          return Rect.fromLTRB(nx, ny, nr, nb);
        }
      }
    }
    return null;
  }

  DishOrderLine toOrderLine({
    required Map<int, PosProduct> catalogById,
    Map<String, PosProduct> catalogBySku = const {},
    required DishRecognitionCategory category,
  }) {
    final fallbackAsset = category == DishRecognitionCategory.paket
        ? 'assets/images/dish_menu_paket.png'
        : 'assets/images/dish_satuan_nasi.png';

    final unitPrice = price > 0
        ? price
        : (quantity > 0 && subtotal > 0 ? (subtotal ~/ quantity) : 0);
    final skuKey = sku.trim().toUpperCase();
    final existing = catalogById[productId] ??
        (skuKey.isNotEmpty ? catalogBySku[skuKey] : null);
    final effectiveStock = !trackStock
        ? math.max(99, existing?.stock ?? 99)
        : (currentStock != null
            ? math.max(0, currentStock!)
            : (existing?.stock ?? 99));

    final PosProduct resolvedProduct;
    if (existing != null) {
      resolvedProduct = existing.copyWith(
        name: name.isNotEmpty ? name : existing.name,
        sku: sku.isNotEmpty ? sku : existing.sku,
        basePrice: unitPrice > 0 ? unitPrice : existing.basePrice,
        stock: effectiveStock,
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
        stock: effectiveStock,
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
        normalizedBbox,
      ];
}

/// DTO satu objek deteksi spasial pada foto dari `POST /api/v1/pos/recognize`
/// (`#/definitions/service.RecognizeDetection`).
class RecognizeDetectionDto extends Equatable {
  final int productId;
  final String sku;
  final String name;
  final bool recognized;
  final double confidence;
  final double detectionScore;
  final Rect? normalizedBbox;

  const RecognizeDetectionDto({
    required this.productId,
    required this.sku,
    required this.name,
    required this.recognized,
    required this.confidence,
    required this.detectionScore,
    this.normalizedBbox,
  });

  factory RecognizeDetectionDto.fromJson(
    Map<String, dynamic> json, {
    double? imageWidth,
    double? imageHeight,
  }) {
    final detImgW = (json['image_width'] as num?)?.toDouble() ?? imageWidth;
    final detImgH = (json['image_height'] as num?)?.toDouble() ?? imageHeight;
    final rawBbox =
        json['bbox'] ?? json['bounding_box'] ?? json['box'] ?? json['rect'];
    final parsedBbox = RecognizeCartItemDto._parseNormalizedBbox(
          rawBbox,
          imageWidth: detImgW,
          imageHeight: detImgH,
        ) ??
        _parsePolygonBounds(
          json['polygon'],
          imageWidth: detImgW,
          imageHeight: detImgH,
        );

    return RecognizeDetectionDto(
      productId: (json['product_id'] as num?)?.toInt() ?? 0,
      sku: (json['sku'] as String?)?.trim() ?? '',
      name: (json['name'] as String?)?.trim() ?? '',
      recognized: json['recognized'] as bool? ?? false,
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
      detectionScore: (json['detection_score'] as num?)?.toDouble() ?? 0.0,
      normalizedBbox: parsedBbox,
    );
  }

  static Rect? _parsePolygonBounds(
    dynamic rawPolygon, {
    double? imageWidth,
    double? imageHeight,
  }) {
    if (rawPolygon is! List || rawPolygon.length < 2) return null;
    double? minX;
    double? minY;
    double? maxX;
    double? maxY;
    for (final pt in rawPolygon) {
      if (pt is! List || pt.length < 2) continue;
      final x = (pt[0] as num?)?.toDouble();
      final y = (pt[1] as num?)?.toDouble();
      if (x == null || y == null || !x.isFinite || !y.isFinite) continue;
      minX = minX == null ? x : math.min(minX, x);
      minY = minY == null ? y : math.min(minY, y);
      maxX = maxX == null ? x : math.max(maxX, x);
      maxY = maxY == null ? y : math.max(maxY, y);
    }
    if (minX == null || minY == null || maxX == null || maxY == null) {
      return null;
    }
    return RecognizeCartItemDto._parseNormalizedBbox(
      [minX, minY, maxX, maxY],
      imageWidth: imageWidth,
      imageHeight: imageHeight,
    );
  }

  @override
  List<Object?> get props => [
        productId,
        sku,
        name,
        recognized,
        confidence,
        detectionScore,
        normalizedBbox,
      ];
}

/// DTO respons hasil pengenalan hidangan (`#/definitions/service.RecognizeCartResult`).
class RecognizeCartResultDto extends Equatable {
  final String? annotatedImageUrl;
  final int grandTotal;
  final int totalItems;
  final int unrecognizedCount;
  final List<RecognizeCartItemDto> items;
  final List<RecognizeDetectionDto> detections;

  const RecognizeCartResultDto({
    this.annotatedImageUrl,
    required this.grandTotal,
    required this.totalItems,
    required this.unrecognizedCount,
    required this.items,
    this.detections = const [],
  });

  factory RecognizeCartResultDto.fromJson(
    Map<String, dynamic> json, {
    double? fallbackImageWidth,
    double? fallbackImageHeight,
  }) {
    final rawItems = json['items'] as List? ?? const [];
    final rawDetections = json['detections'] as List? ?? const [];
    final imageWidth =
        (json['image_width'] as num?)?.toDouble() ?? fallbackImageWidth;
    final imageHeight =
        (json['image_height'] as num?)?.toDouble() ?? fallbackImageHeight;
    return RecognizeCartResultDto(
      annotatedImageUrl: PosCatalogItemDto.normalizeImageUrl(
        json['annotated_image_url'] as String?,
      ),
      grandTotal: (json['grand_total'] as num?)?.round() ?? 0,
      totalItems: (json['total_items'] as num?)?.toInt() ?? 0,
      unrecognizedCount: (json['unrecognized_count'] as num?)?.toInt() ?? 0,
      items: rawItems
          .whereType<Map<String, dynamic>>()
          .map(
            (e) => RecognizeCartItemDto.fromJson(
              e,
              imageWidth: imageWidth,
              imageHeight: imageHeight,
            ),
          )
          .toList(),
      detections: rawDetections
          .whereType<Map<String, dynamic>>()
          .map(
            (e) => RecognizeDetectionDto.fromJson(
              e,
              imageWidth: imageWidth,
              imageHeight: imageHeight,
            ),
          )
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
    final catalogBySku = <String, PosProduct>{
      for (final product in catalogProducts)
        if (product.sku.trim().isNotEmpty)
          product.sku.trim().toUpperCase(): product,
    };

    final validItems = items
        .where(
          (item) =>
              item.quantity > 0 && (item.productId > 0 || item.name.isNotEmpty),
        )
        .toList();
    final rawLines = validItems
        .map(
          (item) => item.toOrderLine(
            catalogById: catalogById,
            catalogBySku: catalogBySku,
            category: category,
          ),
        )
        .toList();

    final unrecognizedDetections =
        detections.where((d) => !d.recognized).length;
    final effectiveUnrecognizedCount = unrecognizedCount > 0
        ? unrecognizedCount
        : unrecognizedDetections;

    if (rawLines.isEmpty) {
      return DishRecognitionResult.unrecognized(
        annotatedImageUrl: annotatedImageUrl,
        unrecognizedCount: effectiveUnrecognizedCount,
      );
    }

    final mergedMap = <String, DishOrderLine>{};
    for (final line in rawLines) {
      final key = line.product.id > 0
          ? 'id:${line.product.id}'
          : 'name:${line.product.sku.trim().toUpperCase()}:${line.product.name.trim().toLowerCase()}';
      final existing = mergedMap[key];
      if (existing == null) {
        mergedMap[key] = line;
      } else {
        final mergedConf = switch ((existing.confidence, line.confidence)) {
          (final a?, final b?) => math.max(a, b),
          (final a?, null) => a,
          (null, final b?) => b,
          (null, null) => null,
        };
        mergedMap[key] = existing.copyWith(
          qty: existing.qty + line.qty,
          confidence: mergedConf,
        );
      }
    }
    final orderLines = mergedMap.values.toList();

    // Gunakan koordinat spasial dari `detections` (API v1 terbaru) bila tersedia;
    // jika belum ada, fallback ke koordinat item atau slot visual standar.
    final boxes = _buildBoxesFromDetectionsOrItems(
      orderLines: orderLines,
      rawLines: rawLines,
      validItems: validItems,
      category: category,
    );

    final computedTotalItems = totalItems > 0
        ? totalItems
        : orderLines.fold<int>(0, (sum, line) => sum + line.qty);
    final computedGrandTotal = grandTotal > 0
        ? grandTotal
        : orderLines.fold<int>(0, (sum, line) => sum + line.subtotal);

    return DishRecognitionResult(
      isRecognized: true,
      items: orderLines,
      boxes: boxes,
      annotatedImageUrl: annotatedImageUrl,
      unrecognizedCount: effectiveUnrecognizedCount,
      totalItems: computedTotalItems,
      grandTotal: computedGrandTotal,
    );
  }

  List<DishDetectedBox> _buildBoxesFromDetectionsOrItems({
    required List<DishOrderLine> orderLines,
    required List<DishOrderLine> rawLines,
    required List<RecognizeCartItemDto> validItems,
    required DishRecognitionCategory category,
  }) {
    final recognizedDetections = detections
        .where(
          (d) =>
              d.recognized &&
              (d.productId > 0 || d.sku.isNotEmpty || d.name.isNotEmpty),
        )
        .toList();

    if (recognizedDetections.isNotEmpty) {
      final lineById = <int, DishOrderLine>{
        for (final line in orderLines)
          if (line.product.id > 0) line.product.id: line,
      };
      final lineBySku = <String, DishOrderLine>{
        for (final line in orderLines)
          if (line.product.sku.trim().isNotEmpty)
            line.product.sku.trim().toUpperCase(): line,
      };
      final lineByName = <String, DishOrderLine>{
        for (final line in orderLines)
          if (line.product.name.trim().isNotEmpty)
            line.product.name.trim().toLowerCase(): line,
      };

      final detectionCountsByProduct = <int, int>{};
      for (final d in recognizedDetections) {
        if (d.productId > 0) {
          detectionCountsByProduct[d.productId] =
              (detectionCountsByProduct[d.productId] ?? 0) + 1;
        }
      }

      final mappedLines = <DishOrderLine>[];
      final mappedRects = <Rect?>[];
      final mappedQtys = <int>[];
      final mappedConfs = <double?>[];

      for (final det in recognizedDetections) {
        final skuKey = det.sku.trim().toUpperCase();
        final nameKey = det.name.trim().toLowerCase();
        final matched = (det.productId > 0 ? lineById[det.productId] : null) ??
            (skuKey.isNotEmpty ? lineBySku[skuKey] : null) ??
            (nameKey.isNotEmpty ? lineByName[nameKey] : null);
        if (matched == null) continue;

        final detCountForItem = matched.product.id > 0
            ? (detectionCountsByProduct[matched.product.id] ?? 1)
            : 1;
        final boxQty = detCountForItem == 1 ? matched.qty : 1;
        final boxConf = det.confidence > 0
            ? det.confidence
            : (det.detectionScore > 0
                ? det.detectionScore
                : matched.confidence);

        mappedLines.add(matched);
        mappedRects.add(det.normalizedBbox);
        mappedQtys.add(boxQty);
        mappedConfs.add(boxConf);
      }

      if (mappedLines.isNotEmpty) {
        final fallbackBoxes = DishDetectedBox.buildDisplayBoxes(
          lines: mappedLines,
          category: category,
          serverBboxes: mappedRects,
        );
        return [
          for (var i = 0; i < fallbackBoxes.length; i++)
            DishDetectedBox(
              label: fallbackBoxes[i].label,
              price: fallbackBoxes[i].price,
              normalizedRect: fallbackBoxes[i].normalizedRect,
              product: fallbackBoxes[i].product,
              fallbackAsset: fallbackBoxes[i].fallbackAsset,
              qty: mappedQtys[i],
              confidence: mappedConfs[i],
              isFromServerCoordinates: fallbackBoxes[i].isFromServerCoordinates,
            ),
        ];
      }
    }

    return DishDetectedBox.buildDisplayBoxes(
      lines: rawLines,
      category: category,
      serverBboxes: validItems.map((i) => i.normalizedBbox).toList(),
    );
  }

  @override
  List<Object?> get props => [
        annotatedImageUrl,
        grandTotal,
        totalItems,
        unrecognizedCount,
        items,
        detections,
      ];
}
