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

/// Implementasi HTTP multipart untuk endpoint AI Recognize Products
/// (`POST /api/v1/pos/recognize`).
class DishRecognitionRepositoryImpl implements DishRecognitionRepository {
  final Dio _dio;

  const DishRecognitionRepositoryImpl(this._dio);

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
      final multipartFile = await _buildMultipartFile(
        imagePath: imagePath,
        imageBytes: imageBytes,
        fallbackFileName: fileName,
      );
      if (multipartFile == null) {
        return (
          null,
          const ValidationFailure(
            'Foto hidangan tidak ditemukan. Silakan ambil gambar terlebih dahulu.',
          ),
        );
      }

      final fields = <String, dynamic>{
        'file': multipartFile,
        'type': category.apiType,
      };
      if (threshold != null) {
        fields['threshold'] = threshold.toString();
      }

      final response = await _dio.post(
        AppConstants.posRecognizeEndpoint,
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
      final dto = RecognizeCartResultDto.fromJson(payload);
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

  Future<MultipartFile?> _buildMultipartFile({
    String? imagePath,
    Uint8List? imageBytes,
    required String fallbackFileName,
  }) async {
    if (imageBytes != null && imageBytes.isNotEmpty) {
      final safeName = _sanitizeFileName(fallbackFileName);
      return MultipartFile.fromBytes(
        imageBytes,
        filename: safeName,
        contentType: _resolveImageMediaType(safeName),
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
    return MultipartFile.fromFile(
      file.path,
      filename: resolvedName,
      contentType: _resolveImageMediaType(resolvedName),
    );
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
  return DishRecognitionRepositoryImpl(dio);
});
