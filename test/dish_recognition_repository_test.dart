import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_apps_umkm/core/constants/app_constants.dart';
import 'package:pos_apps_umkm/core/errors/app_failure.dart';
import 'package:pos_apps_umkm/core/network/dio_provider.dart';
import 'package:pos_apps_umkm/data/repositories/dish_recognition_repository_impl.dart';
import 'package:pos_apps_umkm/domain/entities/dish_recognition_models.dart';
import 'package:pos_apps_umkm/domain/entities/pos_entities.dart';

class _RecordingMultipartAdapter implements HttpClientAdapter {
  RequestOptions? lastOptions;
  String? lastBodyText;
  final ResponseBody Function(RequestOptions options) responder;

  _RecordingMultipartAdapter(this.responder);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    if (requestStream != null) {
      final chunks = <int>[];
      await for (final chunk in requestStream) {
        chunks.addAll(chunk);
      }
      lastBodyText = utf8.decode(chunks, allowMalformed: true);
    }
    return responder(options);
  }

  @override
  void close({bool force = false}) {}
}

class _MemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> store;

  _MemorySecureStorage(this.store);

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      store[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }
}

void main() {
  group('DishRecognitionRepositoryImpl (/api/v1/pos/recognize)', () {
    test(
      'sends multipart/form-data with type=nonpacket/packet, optional threshold, and maps RecognizeCartResult',
      () async {
        final adapter = _RecordingMultipartAdapter((options) {
          return ResponseBody.fromString(
            jsonEncode({
              'success': true,
              'message': 'OK',
              'data': {
                'annotated_image_url':
                    'http://localhost:9000/katopos/annotated/scan_1.jpg',
                'grand_total': 68000,
                'total_items': 3,
                'unrecognized_count': 1,
                'items': [
                  {
                    'product_id': 10,
                    'sku': 'NS-01',
                    'name': 'Nasi Putih',
                    'price': 10000,
                    'quantity': 2,
                    'subtotal': 20000,
                    'confidence': 0.96,
                    'current_stock': 40,
                    'track_stock': true,
                    'image_url': '/uploads/nasi.jpg',
                  },
                  {
                    'product_id': 20,
                    'sku': 'SMR-01',
                    'name': 'Semur Daging Sapi',
                    'price': 48000,
                    'quantity': 1,
                    'subtotal': 48000,
                    'confidence': 0.91,
                    'current_stock': 12,
                    'track_stock': true,
                    'image_url': 'http://127.0.0.1:9000/katopos/semur.jpg',
                  },
                ],
              },
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

        final dio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
          ..httpClientAdapter = adapter;
        final repo = DishRecognitionRepositoryImpl(dio);

        const catalog = [
          PosProduct(
            id: 10,
            sku: 'NS-01',
            name: 'Nasi Putih',
            basePrice: 10000,
            categoryId: 2,
            categoryName: 'Makanan',
            stock: 40,
            description: 'Nasi pulen hangat',
            packagingInfo: 'Piring',
            imageUrl: '',
          ),
        ];

        final (result, failure) = await repo.recognize(
          imageBytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
          fileName: 'tray_photo.jpg',
          category: DishRecognitionCategory.satuan,
          threshold: 0.65,
          catalogProducts: catalog,
        );

        expect(failure, isNull);
        expect(result, isNotNull);
        expect(adapter.lastOptions?.path, AppConstants.posRecognizeEndpoint);
        expect(adapter.lastOptions?.method, 'POST');
        expect(
          adapter.lastOptions?.contentType,
          startsWith(Headers.multipartFormDataContentType),
        );
        expect(adapter.lastBodyText, contains('name="type"'));
        expect(adapter.lastBodyText, contains('nonpacket'));
        expect(adapter.lastBodyText, contains('name="threshold"'));
        expect(adapter.lastBodyText, contains('0.65'));
        expect(adapter.lastBodyText, contains('filename="tray_photo.jpg"'));

        expect(result!.isRecognized, isTrue);
        expect(
          result.annotatedImageUrl,
          'http://157.20.32.181:9000/katopos/annotated/scan_1.jpg',
        );
        expect(result.unrecognizedCount, 1);
        expect(result.totalItems, 3);
        expect(result.grandTotal, 68000);
        expect(result.effectiveLines.length, 2);

        final first = result.effectiveLines[0];
        expect(first.product.id, 10);
        expect(first.product.categoryName, 'Makanan');
        expect(first.product.imageUrl, 'http://157.20.32.181:8006/uploads/nasi.jpg');
        expect(first.qty, 2);
        expect(first.confidence, 0.96);

        final second = result.effectiveLines[1];
        expect(second.product.id, 20);
        expect(second.product.imageUrl, 'http://157.20.32.181:9000/katopos/semur.jpg');
        expect(second.qty, 1);

        // Verify DishRecognitionCategory.paket sends type=packet without threshold
        await repo.recognize(
          imageBytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
          category: DishRecognitionCategory.paket,
        );
        expect(adapter.lastBodyText, contains('packet'));
        expect(adapter.lastBodyText, isNot(contains('name="threshold"')));
      },
    );

    test(
      'returns unrecognized result when server returns empty items array',
      () async {
        final adapter = _RecordingMultipartAdapter((options) {
          return ResponseBody.fromString(
            jsonEncode({
              'success': true,
              'data': {
                'annotated_image_url': '',
                'grand_total': 0,
                'total_items': 0,
                'unrecognized_count': 2,
                'items': [],
              },
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

        final dio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
          ..httpClientAdapter = adapter;
        final repo = DishRecognitionRepositoryImpl(dio);

        final (result, failure) = await repo.recognize(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          category: DishRecognitionCategory.paket,
        );

        expect(failure, isNull);
        expect(result, isNotNull);
        expect(result!.isRecognized, isFalse);
        expect(result.effectiveLines, isEmpty);
        expect(result.unrecognizedCount, 2);
      },
    );

    test(
      'validates missing image and out-of-range threshold before sending network request',
      () async {
        var called = false;
        final adapter = _RecordingMultipartAdapter((options) {
          called = true;
          return ResponseBody.fromString('{}', 200);
        });

        final dio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
          ..httpClientAdapter = adapter;
        final repo = DishRecognitionRepositoryImpl(dio);

        final (missingRes, missingErr) = await repo.recognize(
          category: DishRecognitionCategory.satuan,
        );
        expect(missingRes, isNull);
        expect(missingErr, isA<ValidationFailure>());
        expect(called, isFalse);

        final (badThresholdRes, badThresholdErr) = await repo.recognize(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          category: DishRecognitionCategory.satuan,
          threshold: 1.5,
        );
        expect(badThresholdRes, isNull);
        expect(badThresholdErr, isA<ValidationFailure>());
        expect(called, isFalse);
      },
    );

    test('maps HTTP 400 and 403 error envelopes accurately', () async {
      final adapter400 = _RecordingMultipartAdapter((options) {
        return ResponseBody.fromString(
          jsonEncode({
            'success': false,
            'message': 'File gambar corrupt',
            'error': {'code': 'BAD_IMAGE', 'details': 'unsupported codec'},
          }),
          400,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });
      final dio400 = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
        ..httpClientAdapter = adapter400;
      final (_, err400) = await DishRecognitionRepositoryImpl(dio400).recognize(
        imageBytes: Uint8List.fromList([1, 2, 3]),
        category: DishRecognitionCategory.satuan,
      );
      expect(err400, isA<ValidationFailure>());
      expect(err400!.message, contains('File gambar corrupt'));

      final adapter403 = _RecordingMultipartAdapter((options) {
        return ResponseBody.fromString(
          jsonEncode({'success': false, 'message': 'Outlet tidak diizinkan'}),
          403,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });
      final dio403 = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
        ..httpClientAdapter = adapter403;
      final (_, err403) = await DishRecognitionRepositoryImpl(dio403).recognize(
        imageBytes: Uint8List.fromList([1, 2, 3]),
        category: DishRecognitionCategory.satuan,
      );
      expect(err403, isA<InvalidCredentialsFailure>());
      expect(err403!.message, contains('Outlet tidak diizinkan'));
    });

    test(
      'AuthTokenInterceptor safely clones FormData when retrying after 401 refresh',
      () async {
        final storage = _MemorySecureStorage({
          AppConstants.tokenKey: 'expired_token',
          AppConstants.refreshTokenKey: 'valid_refresh',
        });

        var callCount = 0;
        final adapter = _RecordingMultipartAdapter((options) {
          callCount++;
          if (callCount == 1) {
            return ResponseBody.fromString(
              jsonEncode({'success': false, 'message': 'Token expired'}),
              401,
              headers: {
                Headers.contentTypeHeader: [Headers.jsonContentType],
              },
            );
          }
          return ResponseBody.fromString(
            jsonEncode({
              'success': true,
              'data': {
                'grand_total': 10000,
                'total_items': 1,
                'unrecognized_count': 0,
                'items': [
                  {
                    'product_id': 77,
                    'sku': 'TEA-01',
                    'name': 'Es Teh Manis',
                    'price': 10000,
                    'quantity': 1,
                    'subtotal': 10000,
                    'confidence': 0.99,
                    'current_stock': 50,
                    'track_stock': true,
                    'image_url': '',
                  },
                ],
              },
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

        final refreshAdapter = _RecordingMultipartAdapter((options) {
          return ResponseBody.fromString(
            jsonEncode({
              'data': {
                'access_token': 'fresh_token',
                'token_type': 'Bearer',
              },
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

        final dio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
          ..httpClientAdapter = adapter;
        final refreshDio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
          ..httpClientAdapter = refreshAdapter;
        dio.interceptors.add(
          AuthTokenInterceptor(
            dio: dio,
            storage: storage,
            refreshDio: refreshDio,
          ),
        );

        final (result, failure) =
            await DishRecognitionRepositoryImpl(dio).recognize(
          imageBytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
          category: DishRecognitionCategory.satuan,
        );

        expect(failure, isNull);
        expect(callCount, 2);
        expect(adapter.lastOptions?.headers['Authorization'], 'Bearer fresh_token');
        expect(result?.effectiveLines.single.product.name, 'Es Teh Manis');
      },
    );
  });
}
