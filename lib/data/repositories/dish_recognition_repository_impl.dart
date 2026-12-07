import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pos_apps_umkm/core/constants/app_constants.dart';
import 'package:pos_apps_umkm/core/errors/app_failure.dart';
import 'package:pos_apps_umkm/core/errors/error_mapper.dart';
import 'package:pos_apps_umkm/core/network/dio_provider.dart';
import 'package:pos_apps_umkm/data/models/recognize_dto.dart';
import 'package:pos_apps_umkm/domain/entities/dish_recognition_models.dart';
import 'package:pos_apps_umkm/domain/entities/pos_entities.dart';
import 'package:pos_apps_umkm/domain/repositories/dish_recognition_repository.dart';
import 'package:pos_apps_umkm/presentation/providers/kiosk_provider.dart';

/// Implementasi HTTP multipart untuk endpoint AI Recognize Products
/// (`POST /api/v1/pos/recognize` atau `POST /api/v1/kiosk/recognize`).
class DishRecognitionRepositoryImpl implements DishRecognitionRepository {
  final Dio _dio;
  final bool Function() _isKioskMode;

  const DishRecognitionRepositoryImpl(
    this._dio, {
    bool Function()? isKioskMode,
  }) : _isKioskMode = isKioskMode ?? _defaultNonKiosk;

  static bool _defaultNonKiosk() => false;

  @override
  Future<(DishRecognitionResult?, AppFailure?)> recognize({
    String? imagePath,
    Uint8List? imageBytes,
    String fileName = 'dish_capture.jpg',
    required DishRecognitionCategory category,
    double? threshold,
    List<PosProduct> catalogProducts = const [],
  }) async {
    if (threshold != null && (threshold < 0.0 || threshold > 1.0)) {
      return (
        null,
        const ValidationFailure(
          'Nilai threshold harus berada di rentang 0.0 sampai 1.0.',
        ),
      );
    }

    try {
      final preparedUpload = await _buildMultipartFile(
        imagePath: imagePath,
        imageBytes: imageBytes,
        fallbackFileName: fileName,
      );
      if (preparedUpload == null) {
        return (
          null,
          const ValidationFailure(
            'Foto hidangan tidak ditemukan. Silakan ambil gambar terlebih dahulu.',
          ),
        );
      }

      final fields = <String, dynamic>{
        'file': preparedUpload.file,
        'type': category.apiType,
      };
      if (threshold != null) {
        fields['threshold'] = threshold.toString();
      }

      final endpoint = _isKioskMode()
          ? AppConstants.kioskRecognizeEndpoint
          : AppConstants.posRecognizeEndpoint;

      final response = await _dio.post(
        endpoint,
        data: FormData.fromMap(fields),
        options: Options(
          contentType: Headers.multipartFormDataContentType,
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 45),
        ),
      );

      final raw = response.data;
      if (raw is! Map<String, dynamic>) {
        return (
          null,
          const ServerFailure(
            'Format respons layanan AI Dish Recognition tidak valid.',
          ),
        );
      }

      if (raw['success'] == false) {
        final msg = raw['message'] as String?;
        return (
          null,
          ValidationFailure(
            msg != null && msg.isNotEmpty
                ? msg
                : 'Pemindaian hidangan gagal diproses oleh server.',
          ),
        );
      }

      final payload = raw['data'] is Map<String, dynamic>
          ? raw['data'] as Map<String, dynamic>
          : raw;
      final dto = RecognizeCartResultDto.fromJson(
        payload,
        fallbackImageWidth: preparedUpload.imageWidth,
        fallbackImageHeight: preparedUpload.imageHeight,
      );
      final entity = dto.toEntity(
        catalogProducts: catalogProducts,
        category: category,
      );
      return (entity, null);
    } on DioException catch (e) {
      return (null, mapDioExceptionToFailure(e));
    } on FileSystemException {
      return (
        null,
        const ValidationFailure(
          'Berkas foto kamera tidak dapat dibaca dari penyimpanan perangkat.',
        ),
      );
    } catch (e) {
      return (null, UnknownFailure(e.toString()));
    }
  }

  Future<({MultipartFile file, double? imageWidth, double? imageHeight})?>
      _buildMultipartFile({
    String? imagePath,
    Uint8List? imageBytes,
    required String fallbackFileName,
  }) async {
    if (imageBytes != null && imageBytes.isNotEmpty) {
      final safeName = _sanitizeFileName(fallbackFileName);
      final dims = _extractImageDimensions(imageBytes);
      return (
        file: MultipartFile.fromBytes(
          imageBytes,
          filename: safeName,
          contentType: _resolveImageMediaType(safeName),
        ),
        imageWidth: dims?.$1,
        imageHeight: dims?.$2,
      );
    }

    final trimmedPath = imagePath?.trim() ?? '';
    if (trimmedPath.isEmpty) {
      return null;
    }

    final file = File(trimmedPath);
    if (!await file.exists()) {
      return null;
    }

    final resolvedName = _sanitizeFileName(
      file.uri.pathSegments.isNotEmpty
          ? file.uri.pathSegments.last
          : fallbackFileName,
    );
    final headerDims = await _readFileImageDimensions(file);
    return (
      file: await MultipartFile.fromFile(
        file.path,
        filename: resolvedName,
        contentType: _resolveImageMediaType(resolvedName),
      ),
      imageWidth: headerDims?.$1,
      imageHeight: headerDims?.$2,
    );
  }

  Future<(double, double)?> _readFileImageDimensions(File file) async {
    try {
      final raf = await file.open();
      try {
        final header = await raf.read(65536);
        return _extractImageDimensions(header);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return null;
    }
  }

  /// Membaca dimensi piksel (width, height) dari header PNG IHDR atau JPEG SOF
  /// untuk menormalisasi koordinat `detections[].bbox` bila server mengirim piksel.
  (double, double)? _extractImageDimensions(Uint8List bytes) {
    // PNG signature (8 bytes) + IHDR chunk (width @ 16..19, height @ 20..23)
    if (bytes.length >= 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      final w = (bytes[16] << 24) |
          (bytes[17] << 16) |
          (bytes[18] << 8) |
          bytes[19];
      final h = (bytes[20] << 24) |
          (bytes[21] << 16) |
          (bytes[22] << 8) |
          bytes[23];
      if (w > 0 && h > 0) return (w.toDouble(), h.toDouble());
    }

    // JPEG SOI (FF D8) -> scan marker segments until SOF0..SOF3/SOF5..SOF15
    if (bytes.length >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
      var offset = 2;
      while (offset + 3 < bytes.length) {
        if (bytes[offset] != 0xFF) break;
        final marker = bytes[offset + 1];
        if (marker == 0xD9 || marker == 0xDA) break; // EOI / SOS
        if (marker == 0x00 || (marker >= 0xD0 && marker <= 0xD7)) {
          offset += 2;
          continue;
        }
        final segLen = (bytes[offset + 2] << 8) | bytes[offset + 3];
        if (segLen < 2 || offset + 2 + segLen > bytes.length) break;
        final isSof = (marker >= 0xC0 && marker <= 0xCF) &&
            marker != 0xC4 &&
            marker != 0xC8 &&
            marker != 0xCC;
        if (isSof && segLen >= 7 && offset + 8 < bytes.length) {
          final h = (bytes[offset + 5] << 8) | bytes[offset + 6];
          final w = (bytes[offset + 7] << 8) | bytes[offset + 8];
          if (w > 0 && h > 0) return (w.toDouble(), h.toDouble());
        }
        offset += 2 + segLen;
      }
    }
    return null;
  }

  String _sanitizeFileName(String rawName) {
    final cleaned = rawName.trim().replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    if (cleaned.isEmpty) return 'dish_capture.jpg';
    final lower = cleaned.toLowerCase();
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp')) {
      return cleaned;
    }
    return '$cleaned.jpg';
  }

  DioMediaType _resolveImageMediaType(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) {
      return DioMediaType('image', 'png');
    }
    if (lower.endsWith('.webp')) {
      return DioMediaType('image', 'webp');
    }
    return DioMediaType('image', 'jpeg');
  }
}

/// Provider lazy singleton untuk [DishRecognitionRepository].
final dishRecognitionRepositoryProvider =
    Provider<DishRecognitionRepository>((ref) {
  final dio = ref.watch(dioProvider);
  return DishRecognitionRepositoryImpl(
    dio,
    isKioskMode: () => ref.read(isKioskModeProvider),
  );
});
