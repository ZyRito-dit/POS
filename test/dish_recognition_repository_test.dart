import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_apps_umkm/core/constants/app_constants.dart';
import 'package:pos_apps_umkm/core/errors/app_failure.dart';
import 'package:pos_apps_umkm/core/network/dio_provider.dart';
import 'package:pos_apps_umkm/core/utils/camera_frame_encoder.dart';
import 'package:pos_apps_umkm/core/utils/live_scene_change_detector.dart';
import 'package:pos_apps_umkm/data/repositories/dish_recognition_repository_impl.dart';
import 'package:pos_apps_umkm/data/repositories/pos_repository_impl.dart';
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

    test(
      'maps server bbox coordinates when present and synthesizes display bounding boxes when omitted',
      () async {
        final adapter = _RecordingMultipartAdapter((options) {
          return ResponseBody.fromString(
            jsonEncode({
              'success': true,
              'data': {
                'image_width': 1000,
                'image_height': 500,
                'items': [
                  {
                    'product_id': 1,
                    'sku': 'A',
                    'name': 'Nasi Putih',
                    'price': 10000,
                    'quantity': 1,
                    'subtotal': 10000,
                    'confidence': 0.92,
                    'bbox': [100, 50, 500, 450],
                  },
                  {
                    'product_id': 2,
                    'sku': 'B',
                    'name': 'Ayam Bakar',
                    'price': 25000,
                    'quantity': 2,
                    'subtotal': 50000,
                    'confidence': 0.89,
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
        final (result, failure) = await DishRecognitionRepositoryImpl(dio).recognize(
          imageBytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
          category: DishRecognitionCategory.satuan,
        );

        expect(failure, isNull);
        expect(result, isNotNull);
        expect(result!.boxes.length, 2);

        final firstBox = result.boxes[0];
        expect(firstBox.isFromServerCoordinates, isTrue);
        expect(firstBox.normalizedRect.left, closeTo(0.1, 0.001));
        expect(firstBox.normalizedRect.top, closeTo(0.1, 0.001));
        expect(firstBox.normalizedRect.right, closeTo(0.5, 0.001));
        expect(firstBox.normalizedRect.bottom, closeTo(0.9, 0.001));

        final secondBox = result.boxes[1];
        expect(secondBox.isFromServerCoordinates, isFalse);
        expect(secondBox.qty, 2);
      },
    );

    test(
      'preserves duplicate detection bounding boxes while merging cart lines, matches by SKU fallback, and keeps track_stock=false orderable',
      () async {
        final adapter = _RecordingMultipartAdapter((options) {
          return ResponseBody.fromString(
            jsonEncode({
              'success': true,
              'data': {
                'items': [
                  {
                    'product_id': 0,
                    'sku': 'PKT-01',
                    'name': 'Paket Hemat Ayam',
                    'price': 35000,
                    'quantity': 1,
                    'subtotal': 35000,
                    'confidence': 0.94,
                    'current_stock': 0,
                    'track_stock': false,
                    'bbox': [0.05, 0.1, 0.45, 0.8],
                  },
                  {
                    'product_id': 101,
                    'sku': 'PKT-01',
                    'name': 'Paket Hemat Ayam',
                    'price': 35000,
                    'quantity': 1,
                    'subtotal': 35000,
                    'confidence': 0.97,
                    'current_stock': 0,
                    'track_stock': false,
                    'bbox': [0.55, 0.1, 0.95, 0.8],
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

        const catalog = [
          PosProduct(
            id: 101,
            sku: 'PKT-01',
            name: 'Paket Hemat Ayam',
            basePrice: 35000,
            categoryId: 5,
            categoryName: 'Paket Hemat',
            stock: 0,
            description: 'Ayam + Nasi + Es Teh',
            packagingInfo: 'Box',
            imageUrl: '',
          ),
        ];

        final dio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
          ..httpClientAdapter = adapter;
        final (result, failure) = await DishRecognitionRepositoryImpl(dio).recognize(
          imageBytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
          category: DishRecognitionCategory.paket,
          catalogProducts: catalog,
        );

        expect(failure, isNull);
        expect(result, isNotNull);
        expect(result!.boxes.length, 2);
        expect(result.effectiveLines.length, 1);
        final line = result.effectiveLines.single;
        expect(line.product.id, 101);
        expect(line.product.isOutOfStock, isFalse);
        expect(line.qty, 2);
        expect(line.subtotal, 70000);
        expect(line.confidence, 0.97);
      },
    );

    test(
      'preserves catalog stock when server omits current_stock and flags isOutOfStock when current_stock is 0 with track_stock=true',
      () async {
        final adapter = _RecordingMultipartAdapter((options) {
          return ResponseBody.fromString(
            jsonEncode({
              'success': true,
              'data': {
                'items': [
                  {
                    'product_id': 10,
                    'sku': 'NS-01',
                    'name': 'Nasi Putih',
                    'price': 10000,
                    'quantity': 1,
                    'subtotal': 10000,
                  },
                  {
                    'product_id': 20,
                    'sku': 'AYM-01',
                    'name': 'Ayam Bakar',
                    'price': 25000,
                    'quantity': 1,
                    'subtotal': 25000,
                    'current_stock': 0,
                    'track_stock': true,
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

        const catalog = [
          PosProduct(
            id: 10,
            sku: 'NS-01',
            name: 'Nasi Putih',
            basePrice: 10000,
            categoryId: 1,
            categoryName: 'Makanan',
            stock: 40,
            description: 'Nasi putih',
            packagingInfo: 'Piring',
            imageUrl: '',
          ),
        ];

        final dio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl))
          ..httpClientAdapter = adapter;
        final (result, failure) = await DishRecognitionRepositoryImpl(dio).recognize(
          imageBytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
          category: DishRecognitionCategory.satuan,
          catalogProducts: catalog,
        );

        expect(failure, isNull);
        expect(result!.effectiveLines.length, 2);
        expect(result.effectiveLines[0].product.stock, 40);
        expect(result.effectiveLines[0].product.isOutOfStock, isFalse);
        expect(result.effectiveLines[1].product.stock, 0);
        expect(result.effectiveLines[1].product.isOutOfStock, isTrue);
      },
    );
  });

  group('CameraFrameEncoder PNG Conversion', () {
    test(
      'encodes BGRA8888, YUV420, and NV21 camera frames into valid decodable PNG bytes',
      () async {
        // 1. BGRA8888 (iOS)
        final bgraBytes = Uint8List.fromList([
          for (var i = 0; i < 8 * 6; i++) ...[30, 120, 220, 255],
        ]);
        final bgraPng = CameraFrameEncoder.encodePayloadToPngSync(
          CameraFramePayload(
            width: 8,
            height: 6,
            format: CameraFramePixelFormat.bgra8888,
            planes: [bgraBytes],
            bytesPerRow: const [8 * 4],
            bytesPerPixel: const [4],
          ),
        );
        expect(bgraPng, isNotNull);
        final bgraCodec = await ui.instantiateImageCodec(bgraPng!);
        final bgraFrame = await bgraCodec.getNextFrame();
        expect(bgraFrame.image.width, 8);
        expect(bgraFrame.image.height, 6);

        // 2. YUV420 (Android 3-plane)
        final yuvPng = CameraFrameEncoder.encodePayloadToPngSync(
          CameraFramePayload(
            width: 8,
            height: 6,
            format: CameraFramePixelFormat.yuv420,
            planes: [
              Uint8List(8 * 6)..fillRange(0, 8 * 6, 180),
              Uint8List(4 * 3)..fillRange(0, 4 * 3, 100),
              Uint8List(4 * 3)..fillRange(0, 4 * 3, 160),
            ],
            bytesPerRow: const [8, 4, 4],
            bytesPerPixel: const [1, 1, 1],
          ),
        );
        expect(yuvPng, isNotNull);
        final yuvCodec = await ui.instantiateImageCodec(yuvPng!);
        final yuvFrame = await yuvCodec.getNextFrame();
        expect(yuvFrame.image.width, 8);
        expect(yuvFrame.image.height, 6);

        // 3. NV21 (Android semi-planar)
        final nv21Png = CameraFrameEncoder.encodePayloadToPngSync(
          CameraFramePayload(
            width: 8,
            height: 6,
            format: CameraFramePixelFormat.nv21,
            planes: [
              Uint8List(8 * 6)..fillRange(0, 8 * 6, 150),
              Uint8List(8 * 3)..fillRange(0, 8 * 3, 128),
            ],
            bytesPerRow: const [8, 8],
            bytesPerPixel: const [1, 2],
          ),
        );
        expect(nv21Png, isNotNull);
        final nv21Codec = await ui.instantiateImageCodec(nv21Png!);
        final nv21Frame = await nv21Codec.getNextFrame();
        expect(nv21Frame.image.width, 8);
        expect(nv21Frame.image.height, 6);
      },
    );
  });

  group('LiveSceneChangeDetector (Pattern 2 Motion + Settle Trigger)', () {
    SceneLumaSignature buildSignature({
      int baseLuma = 60,
      bool leftDish = false,
      bool rightDish = false,
      bool handWave = false,
    }) {
      const width = 48;
      const height = 36;
      final bytes = Uint8List(width * height)
        ..fillRange(0, width * height, baseLuma);

      void fillRect(int x0, int y0, int x1, int y1, int luma) {
        for (var y = y0; y < y1; y++) {
          for (var x = x0; x < x1; x++) {
            bytes[y * width + x] = luma;
          }
        }
      }

      if (leftDish) {
        fillRect(10, 10, 20, 26, (baseLuma + 120).clamp(0, 255));
      }
      if (rightDish) {
        fillRect(28, 10, 38, 26, (baseLuma + 125).clamp(0, 255));
      }
      if (handWave) {
        fillRect(14, 8, 34, 28, (baseLuma + 140).clamp(0, 255));
      }

      return SceneLumaSignature.fromGrayscaleBytes(
        bytes: bytes,
        width: width,
        height: height,
        bytesPerRow: width,
      );
    }

    test(
      'waits for scene stillness, fires once per stable change, and stays idle for stationary trays',
      () {
        final detector = LiveSceneChangeDetector(
          settleDuration: const Duration(milliseconds: 450),
          minScanInterval: const Duration(milliseconds: 1200),
          failureRetryInterval: const Duration(milliseconds: 3000),
        );
        final sigDishA = buildSignature(leftDish: true);
        final sigDishAB = buildSignature(leftDish: true, rightDish: true);
        final sigWave = buildSignature(handWave: true);

        final t0 = DateTime(2026, 11, 30, 9, 0, 0);

        // Initial scene starts settling; does not fire before settleDuration
        final d0 = detector.evaluate(sigDishA, now: t0);
        expect(d0.shouldScan, isFalse);
        expect(d0.phase, SceneTriggerPhase.settling);

        final dShort = detector.evaluate(
          sigDishA,
          now: t0.add(const Duration(milliseconds: 300)),
        );
        expect(dShort.shouldScan, isFalse);
        expect(dShort.phase, SceneTriggerPhase.settling);

        // Fires once after 450ms stillness
        final dReady = detector.evaluate(
          sigDishA,
          now: t0.add(const Duration(milliseconds: 460)),
        );
        expect(dReady.shouldScan, isTrue);
        detector.markScanSucceeded(sigDishA);

        // Stationary frames (even seconds later) emit 0 scans and stay idle
        for (var sec = 1; sec <= 5; sec++) {
          final idleDecision = detector.evaluate(
            sigDishA,
            now: t0.add(Duration(seconds: sec)),
          );
          expect(idleDecision.shouldScan, isFalse);
          expect(idleDecision.phase, SceneTriggerPhase.idle);
        }

        // Uniform ambient exposure shift (+40 luma everywhere) does not falsely retrigger
        final sigDishABrighter = buildSignature(baseLuma: 100, leftDish: true);
        final brighterDecision = detector.evaluate(
          sigDishABrighter,
          now: t0.add(const Duration(seconds: 6)),
        );
        expect(brighterDecision.shouldScan, isFalse);
        expect(brighterDecision.phase, SceneTriggerPhase.idle);

        // Hand waves across existing tray, then withdraws without changing the committed tray
        final waveStart = t0.add(const Duration(seconds: 7));
        final dWave = detector.evaluate(sigWave, now: waveStart);
        expect(dWave.shouldScan, isFalse);
        expect(dWave.phase, SceneTriggerPhase.settling);

        // Motion just ended when returning to sigDishA; waits 450ms stillness then cancels to idle
        final dWaveWithdraw = detector.evaluate(
          sigDishA,
          now: waveStart.add(const Duration(milliseconds: 100)),
        );
        expect(dWaveWithdraw.shouldScan, isFalse);
        expect(dWaveWithdraw.phase, SceneTriggerPhase.settling);

        final dWaveCancelled = detector.evaluate(
          sigDishA,
          now: waveStart.add(const Duration(milliseconds: 560)),
        );
        expect(dWaveCancelled.shouldScan, isFalse);
        expect(dWaveCancelled.phase, SceneTriggerPhase.idle);

        // Localized second dish added beside existing dish -> settles 450ms -> fires once!
        final addStart = t0.add(const Duration(seconds: 8));
        expect(detector.evaluate(sigDishAB, now: addStart).shouldScan, isFalse);
        expect(
          detector
              .evaluate(
                sigDishAB,
                now: addStart.add(const Duration(milliseconds: 300)),
              )
              .shouldScan,
          isFalse,
        );
        final addReady = detector.evaluate(
          sigDishAB,
          now: addStart.add(const Duration(milliseconds: 460)),
        );
        expect(addReady.shouldScan, isTrue);
        detector.markScanSucceeded(sigDishAB);

        expect(
          detector
              .evaluate(
                sigDishAB,
                now: addStart.add(const Duration(seconds: 2)),
              )
              .shouldScan,
          isFalse,
        );
      },
    );

    test(
      'enforces minScanInterval, failure backoff, in-flight lock, and reset',
      () {
        final detector = LiveSceneChangeDetector(
          settleDuration: const Duration(milliseconds: 450),
          minScanInterval: const Duration(milliseconds: 1200),
          failureRetryInterval: const Duration(milliseconds: 3000),
        );
        final sigEmpty = buildSignature();
        final sigDishA = buildSignature(leftDish: true);
        final sigDishB = buildSignature(rightDish: true);
        final t0 = DateTime(2026, 11, 30, 9, 5, 0);

        // Initial scan triggers and fails at t0 + 460ms
        expect(detector.evaluate(sigEmpty, now: t0).shouldScan, isFalse);
        final tFirstAttempt = t0.add(const Duration(milliseconds: 460));
        expect(
          detector.evaluate(sigEmpty, now: tFirstAttempt).shouldScan,
          isTrue,
        );
        detector.markScanFailed(tFirstAttempt);

        // Failure retry backoff suppresses immediate retry with same scene
        expect(
          detector
              .evaluate(
                sigEmpty,
                now: tFirstAttempt.add(const Duration(milliseconds: 1500)),
              )
              .shouldScan,
          isFalse,
        );

        // After failureRetryInterval (3000ms), retry is allowed
        final tRetry = tFirstAttempt.add(const Duration(milliseconds: 3100));
        expect(detector.evaluate(sigEmpty, now: tRetry).shouldScan, isTrue);
        detector.markScanSucceeded(sigEmpty);

        // Swap to dish A settled after 460ms, still inside 1200ms minScanInterval
        final tSwap = tRetry.add(const Duration(milliseconds: 200));
        expect(detector.evaluate(sigDishA, now: tSwap).shouldScan, isFalse);
        final tSwapSettledTooSoon = tSwap.add(const Duration(milliseconds: 500));
        expect(
          detector.evaluate(sigDishA, now: tSwapSettledTooSoon).shouldScan,
          isFalse,
        );

        // In-flight guard suppresses trigger even after cooldown expires
        final tCooldownDone = tRetry.add(const Duration(milliseconds: 1250));
        expect(
          detector
              .evaluate(sigDishA, now: tCooldownDone, isScanInFlight: true)
              .shouldScan,
          isFalse,
        );
        expect(
          detector
              .evaluate(sigDishA, now: tCooldownDone, isScanInFlight: false)
              .shouldScan,
          isTrue,
        );
        detector.markScanSucceeded(sigDishA);

        // Tray lifted -> returns to empty scene -> triggers once after cooldown + settle
        final tLift = tCooldownDone.add(const Duration(milliseconds: 1300));
        expect(detector.evaluate(sigEmpty, now: tLift).shouldScan, isFalse);
        expect(
          detector
              .evaluate(
                sigEmpty,
                now: tLift.add(const Duration(milliseconds: 460)),
              )
              .shouldScan,
          isTrue,
        );
        detector.markScanSucceeded(sigEmpty);

        // reset() clears committed baseline so an identical scene can re-scan cleanly
        detector.reset();
        final tReset = tLift.add(const Duration(seconds: 2));
        expect(detector.evaluate(sigDishB, now: tReset).shouldScan, isFalse);
        expect(
          detector
              .evaluate(
                sigDishB,
                now: tReset.add(const Duration(milliseconds: 460)),
              )
              .shouldScan,
          isTrue,
        );
      },
    );

    test(
      'maps updated RecognizeCartResult detections array (pixel bbox, polygon fallback, recognized=false) using uploaded image dimensions',
      () async {
        // Minimal PNG header declaring 1000x500 dimensions
        final png1000x500 = Uint8List.fromList([
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
          0x00, 0x00, 0x03, 0xE8, // width = 1000
          0x00, 0x00, 0x01, 0xF4, // height = 500
        ]);

        final adapter = _RecordingMultipartAdapter((options) {
          return ResponseBody.fromString(
            jsonEncode({
              'success': true,
              'message': 'OK',
              'data': {
                'annotated_image_url': 'http://157.20.32.181:8006/out.jpg',
                'grand_total': 20000,
                'total_items': 2,
                'unrecognized_count': 0,
                'items': [
                  {
                    'product_id': 12,
                    'sku': 'DR-NASI',
                    'name': 'Nasi Putih',
                    'price': 10000,
                    'quantity': 2,
                    'subtotal': 20000,
                    'confidence': 0.94,
                    'current_stock': 15,
                    'track_stock': true,
                  },
                ],
                'detections': [
                  {
                    'bbox': [100, 50, 300, 250],
                    'confidence': 0.94,
                    'detection_score': 0.96,
                    'name': 'Nasi Putih',
                    'product_id': 12,
                    'recognized': true,
                    'sku': 'DR-NASI',
                  },
                  {
                    'polygon': [
                      [500, 100],
                      [800, 100],
                      [800, 400],
                      [500, 400],
                    ],
                    'confidence': 0.89,
                    'detection_score': 0.92,
                    'name': 'Nasi Putih',
                    'product_id': 12,
                    'recognized': true,
                    'sku': 'DR-NASI',
                  },
                  {
                    'bbox': [850, 350, 950, 450],
                    'confidence': 0.0,
                    'detection_score': 0.78,
                    'name': '',
                    'product_id': 0,
                    'recognized': false,
                    'sku': '',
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
        final dio = Dio(BaseOptions(baseUrl: 'https://pos.example.com/api/v1'))
          ..httpClientAdapter = adapter;

        final (result, failure) = await DishRecognitionRepositoryImpl(dio)
            .recognize(
          imageBytes: png1000x500,
          fileName: 'tray.png',
          category: DishRecognitionCategory.satuan,
        );

        expect(failure, isNull);
        expect(result, isNotNull);
        expect(result!.isRecognized, isTrue);
        expect(result.items, hasLength(1));
        expect(result.items.first.qty, 2);
        expect(result.items.first.product.stock, 15);
        expect(result.unrecognizedCount, 1);

        // Two recognized detections yield 2 distinct bounding boxes normalized against 1000x500
        expect(result.boxes, hasLength(2));
        expect(result.boxes[0].isFromServerCoordinates, isTrue);
        expect(result.boxes[0].qty, 1);
        expect(result.boxes[0].normalizedRect.left, closeTo(0.1, 0.001));
        expect(result.boxes[0].normalizedRect.top, closeTo(0.1, 0.001));
        expect(result.boxes[0].normalizedRect.right, closeTo(0.3, 0.001));
        expect(result.boxes[0].normalizedRect.bottom, closeTo(0.5, 0.001));

        // Second detection falls back to polygon bounds normalized against 1000x500
        expect(result.boxes[1].isFromServerCoordinates, isTrue);
        expect(result.boxes[1].qty, 1);
        expect(result.boxes[1].normalizedRect.left, closeTo(0.5, 0.001));
        expect(result.boxes[1].normalizedRect.top, closeTo(0.2, 0.001));
        expect(result.boxes[1].normalizedRect.right, closeTo(0.8, 0.001));
        expect(result.boxes[1].normalizedRect.bottom, closeTo(0.8, 0.001));
      },
    );

    test(
      'Kiosk Mode sends /kiosk/* endpoints, injects X-Device-UUID & X-Device-Token, omits outlet_id on /kiosk/checkout, and never triggers /auth/refresh on 401',
      () async {
        final pathsCalled = <String>[];
        String? checkoutBody;
        Map<String, dynamic>? lastHeaders;

        final adapter = _RecordingMultipartAdapter((options) {
          pathsCalled.add('${options.method} ${options.path}');
          lastHeaders = Map<String, dynamic>.from(options.headers);

          if (options.path == AppConstants.kioskRecognizeEndpoint) {
            return ResponseBody.fromString(
              jsonEncode({'success': false, 'message': 'Unauthorized'}),
              401,
              headers: {
                Headers.contentTypeHeader: [Headers.jsonContentType],
              },
            );
          }

          if (options.path == AppConstants.kioskCheckoutEndpoint) {
            checkoutBody = adapterDataToString(options.data);
            return ResponseBody.fromString(
              jsonEncode({
                'success': true,
                'data': {
                  'sale_id': 77,
                  'transaction_no': 'KIOSK-77',
                  'outlet_name': 'Kato Kiosk',
                  'cashier_name': 'Kiosk',
                  'status': 'PENDING',
                  'payment_status': 'UNPAID',
                  'payment_method': 'QRIS',
                  'total_amount': 15000,
                  'paid_amount': 0,
                  'change_amount': 0,
                  'discount_amount': 0,
                  'tax_amount': 0,
                  'subtotal': 15000,
                  'receipt_format': 'A',
                  'created_at': DateTime.now().toIso8601String(),
                  'items': const [],
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: [Headers.jsonContentType],
              },
            );
          }

          if (options.path == AppConstants.kioskInitiateQrisEndpoint(77) ||
              options.path == AppConstants.kioskPaymentStatusEndpoint(88)) {
            return ResponseBody.fromString(
              jsonEncode({
                'success': true,
                'data': {
                  'payment_id': 88,
                  'sale_id': 77,
                  'amount': 15000,
                  'status': 'PENDING',
                  'qr_payload': '000201KIOSK',
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: [Headers.jsonContentType],
              },
            );
          }

          if (options.path == AppConstants.kioskVerifyPaymentEndpoint(88)) {
            return ResponseBody.fromString(
              jsonEncode({
                'success': true,
                'data': {'status': 'PAID', 'message': 'Lunas'},
              }),
              200,
              headers: {
                Headers.contentTypeHeader: [Headers.jsonContentType],
              },
            );
          }

          return ResponseBody.fromString(
            jsonEncode({
              'success': true,
              'message': 'OK',
              'data': {'status': 'ONLINE'},
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

        final storage = _MemorySecureStorage({
          AppConstants.kioskDeviceUuidKey: 'dev-uuid-xyz',
          AppConstants.kioskDeviceTokenKey: 'dev-tok-xyz',
          AppConstants.tokenKey: 'should-not-be-sent',
        });
        final dio = Dio(BaseOptions(baseUrl: 'https://pos.example.com/api/v1'))
          ..httpClientAdapter = adapter;
        dio.interceptors.add(
          AuthTokenInterceptor(dio: dio, storage: storage, refreshDio: dio),
        );

        // 1. /kiosk/recognize 401 -> uses device headers, NO Bearer, NO /auth/refresh
        final recognizeRepo = DishRecognitionRepositoryImpl(
          dio,
          isKioskMode: () => true,
        );
        final (_, recFailure) = await recognizeRepo.recognize(
          imageBytes: Uint8List.fromList([1, 2, 3, 4]),
          category: DishRecognitionCategory.satuan,
        );
        expect(recFailure, isA<InvalidCredentialsFailure>());
        expect(pathsCalled, ['POST /kiosk/recognize']);
        expect(lastHeaders?['X-Device-UUID'], 'dev-uuid-xyz');
        expect(lastHeaders?['X-Device-Token'], 'dev-tok-xyz');
        expect(lastHeaders?['Authorization'], isNull);

        // 2. PosRepositoryImpl Kiosk endpoints
        final posRepo = PosRepositoryImpl(dio, isKioskMode: () => true);
        const item = CartItem(
          product: PosProduct(
            id: 5,
            sku: 'SK-5',
            name: 'Ayam Bakar',
            basePrice: 15000,
            categoryId: 1,
            categoryName: 'Makanan',
            stock: 10,
            description: '',
            packagingInfo: '',
            imageUrl: '',
          ),
          qty: 1,
        );

        final (chk, chkErr) = await posRepo.checkout(
          outletId: 99,
          paymentMethod: 'CASH', // Forced to QRIS in kiosk mode
          items: const [item],
        );
        expect(chkErr, isNull);
        expect(chk?.saleId, 77);
        final decodedBody = jsonDecode(checkoutBody!) as Map<String, dynamic>;
        expect(decodedBody.containsKey('outlet_id'), isFalse);
        expect(decodedBody['payment_method'], 'QRIS');

        await posRepo.initiateQris(saleId: 77);
        await posRepo.checkPaymentStatus(paymentId: 88);
        final (isPaid, _, _) = await posRepo.verifyPayment(paymentId: 88);
        expect(isPaid, isTrue);
        await posRepo.cancelSale(saleId: 77, reason: 'test');
        await posRepo.pingPos();

        expect(pathsCalled, [
          'POST /kiosk/recognize',
          'POST /kiosk/checkout',
          'POST /kiosk/sales/77/payments/qris',
          'GET /kiosk/payments/88',
          'POST /kiosk/payments/88/verify',
          'POST /kiosk/sales/77/cancel',
          'GET /kiosk/ping',
        ]);
      },
    );
  });
}

String adapterDataToString(dynamic data) {
  if (data is String) return data;
  return jsonEncode(data);
}
