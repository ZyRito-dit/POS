import 'dart:typed_data';

import 'package:pos_apps_umkm/core/errors/app_failure.dart';
import 'package:pos_apps_umkm/domain/entities/dish_recognition_models.dart';
import 'package:pos_apps_umkm/domain/entities/pos_entities.dart';

/// Kontrak repositori untuk fitur AI Dish Recognition (`/api/v1/pos/recognize`).
/// Berdiri murni pada lapisan domain tanpa ketergantungan HTTP client atau framework UI.
abstract interface class DishRecognitionRepository {
  /// Memindai foto nampan/hidangan dan mengembalikan hasil item keranjang terhitung.
  Future<(DishRecognitionResult?, AppFailure?)> recognize({
    String? imagePath,
    Uint8List? imageBytes,
    String fileName = 'dish_capture.jpg',
    required DishRecognitionCategory category,
    double? threshold,
    List<PosProduct> catalogProducts = const [],
  });
}
