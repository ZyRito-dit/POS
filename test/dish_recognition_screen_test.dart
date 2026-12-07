import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pos_apps_umkm/core/errors/app_failure.dart';
import 'package:pos_apps_umkm/core/network/dio_provider.dart';
import 'package:pos_apps_umkm/core/services/dish_camera_service.dart';
import 'package:pos_apps_umkm/data/repositories/auth_repository_impl.dart';
import 'package:pos_apps_umkm/data/repositories/dish_recognition_repository_impl.dart';
import 'package:pos_apps_umkm/data/repositories/pos_repository_impl.dart';
import 'package:pos_apps_umkm/domain/entities/auth_entity.dart';
import 'package:pos_apps_umkm/domain/entities/dish_recognition_models.dart';
import 'package:pos_apps_umkm/domain/entities/pos_entities.dart';
import 'package:pos_apps_umkm/domain/repositories/auth_repository.dart';
import 'package:pos_apps_umkm/domain/repositories/dish_recognition_repository.dart';
import 'package:pos_apps_umkm/domain/repositories/pos_repository.dart';
import 'package:pos_apps_umkm/main.dart';
import 'package:pos_apps_umkm/presentation/providers/pos_provider.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/dish_recognition_scan_screen.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/dish_recognition_screen.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/payment_screen.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/payment_success_screen.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/widgets/qris_code_display.dart';

class _UnavailableCameraDriver implements DishCameraDriver {
  @override
  Future<List<CameraDescription>> listCameras() async => const [];

  @override
  CameraController createController(CameraDescription description) {
    throw UnimplementedError();
  }
}

class _FakePlane implements Plane {
  @override
  final Uint8List bytes;
  @override
  final int? bytesPerPixel;
  @override
  final int bytesPerRow;
  @override
  final int? height;
  @override
  final int? width;

  const _FakePlane({
    required this.bytes,
    required this.bytesPerRow,
    this.bytesPerPixel,
    this.height,
    this.width,
  });
}

class _FakeImageFormat implements ImageFormat {
  const _FakeImageFormat();

  @override
  ImageFormatGroup get group => ImageFormatGroup.bgra8888;
  @override
  dynamic get raw => 0;
}

class _FakeCameraImage implements CameraImage {
  @override
  final ImageFormat format;
  @override
  final int width;
  @override
  final int height;
  @override
  final List<Plane> planes;
  @override
  double? get lensAperture => null;
  @override
  int? get sensorExposureTime => null;
  @override
  double? get sensorSensitivity => null;

  _FakeCameraImage({
    required this.width,
    required this.height,
    required Uint8List bgraBytes,
  })  : format = const _FakeImageFormat(),
        planes = List.unmodifiable([
          _FakePlane(
            bytes: bgraBytes,
            bytesPerRow: width * 4,
            bytesPerPixel: 4,
            width: width,
            height: height,
          ),
        ]);
}

class _FakeCameraController extends CameraController {
  _FakeCameraController({
    required CameraDescription description,
    required DeviceOrientation initialOrientation,
    Size previewSize = const Size(1280, 720),
    this.enableStreaming = false,
    this.onControllerCreated,
  })  : _initialOrientation = initialOrientation,
        _simulatedPreviewSize = previewSize,
        super(description, ResolutionPreset.high, enableAudio: false);

  final DeviceOrientation _initialOrientation;
  final Size _simulatedPreviewSize;
  final bool enableStreaming;
  final void Function(_FakeCameraController controller)? onControllerCreated;
  onLatestImageAvailable? _streamCallback;
  bool streamStoppedOnCapture = false;
  final List<FlashMode> flashModesSet = [];
  FlashMode? flashModeAtCapture;

  @override
  Future<void> initialize() async {
    value = value.copyWith(
      isInitialized: true,
      previewSize: _simulatedPreviewSize,
      deviceOrientation: _initialOrientation,
      flashMode: FlashMode.auto,
    );
    onControllerCreated?.call(this);
  }

  @override
  Future<void> setFlashMode(FlashMode mode) async {
    flashModesSet.add(mode);
    value = value.copyWith(flashMode: mode);
  }

  @override
  bool supportsImageStreaming() => enableStreaming;

  @override
  Future<void> startImageStream(onLatestImageAvailable onAvailable) async {
    _streamCallback = onAvailable;
    value = value.copyWith(isStreamingImages: true);
  }

  @override
  Future<void> stopImageStream() async {
    _streamCallback = null;
    if (value.isStreamingImages) {
      streamStoppedOnCapture = true;
    }
    value = value.copyWith(isStreamingImages: false);
  }

  void emitSyntheticFrame({
    int width = 24,
    int height = 18,
    int patternVariant = 0,
  }) {
    final cb = _streamCallback;
    if (cb == null) return;
    final bytes = Uint8List(width * height * 4);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        var luma = 60;
        final inLeftDish = x >= 5 && x < 10 && y >= 5 && y < 13;
        final inRightDish = x >= 14 && x < 19 && y >= 5 && y < 13;
        final inCenterDish = x >= 8 && x < 16 && y >= 5 && y < 13;
        final inTopCenterDish = x >= 9 && x < 15 && y >= 3 && y < 8;

        switch (patternVariant) {
          case 1:
            if (inLeftDish) luma = 220;
            break;
          case 2:
            if (inLeftDish) luma = 220;
            if (inRightDish) luma = 230;
            break;
          case 3:
            if (inCenterDish) luma = 225;
            break;
          case 4:
            if (inLeftDish) luma = 220;
            if (inRightDish) luma = 230;
            if (inTopCenterDish) luma = 240;
            break;
          case 0:
          default:
            break;
        }
        final offset = (y * width + x) * 4;
        bytes[offset] = luma;
        bytes[offset + 1] = luma;
        bytes[offset + 2] = luma;
        bytes[offset + 3] = 255;
      }
    }
    cb(_FakeCameraImage(width: width, height: height, bgraBytes: bytes));
  }

  @override
  Future<XFile> takePicture() async {
    flashModeAtCapture = value.flashMode;
    return XFile('stub_captured_tray.jpg');
  }

  @override
  Widget buildPreview() => const ColoredBox(color: Color(0xFF1F2937));
}

class _ReadyCameraDriver implements DishCameraDriver {
  final DeviceOrientation deviceOrientation;
  final Size previewSize;
  final bool enableStreaming;
  final void Function(_FakeCameraController controller)? onControllerCreated;

  const _ReadyCameraDriver({
    this.deviceOrientation = DeviceOrientation.portraitUp,
    this.previewSize = const Size(1280, 720),
    this.enableStreaming = false,
    this.onControllerCreated,
  });

  static const _description = CameraDescription(
    name: '0',
    lensDirection: CameraLensDirection.back,
    sensorOrientation: 90,
  );

  @override
  Future<List<CameraDescription>> listCameras() async => const [_description];

  @override
  CameraController createController(CameraDescription description) {
    return _FakeCameraController(
      description: description,
      initialOrientation: deviceOrientation,
      previewSize: previewSize,
      enableStreaming: enableStreaming,
      onControllerCreated: onControllerCreated,
    );
  }
}

class _DeniedCameraDriver implements DishCameraDriver {
  @override
  Future<List<CameraDescription>> listCameras() async {
    throw CameraException('CameraAccessDenied', 'Permission denied');
  }

  @override
  CameraController createController(CameraDescription description) {
    throw UnimplementedError();
  }
}

class _StubDishRecognitionRepository implements DishRecognitionRepository {
  int _satuanSeq = 0;

  @override
  Future<(DishRecognitionResult?, AppFailure?)> recognize({
    String? imagePath,
    Uint8List? imageBytes,
    String fileName = 'dish_capture.jpg',
    required DishRecognitionCategory category,
    double? threshold,
    List<PosProduct> catalogProducts = const [],
  }) async {
    final result = _buildStubRecognitionResult(
      category: category,
      captureSequence: _satuanSeq,
    );
    if (category == DishRecognitionCategory.satuan) {
      _satuanSeq += 1;
    }
    return (result, null);
  }

  DishRecognitionResult _buildStubRecognitionResult({
    required DishRecognitionCategory category,
    required int captureSequence,
  }) {
    if (category == DishRecognitionCategory.paket) {
      const matched = PosProduct(
        id: 9101,
        sku: 'DR-PKT-001',
        name: 'Nasi Semur Daging Sapi',
        basePrice: 48000,
        categoryId: 0,
        categoryName: 'Menu Paket',
        stock: 99,
        description: 'Stub paket uji widget',
        packagingInfo: 'Menu Paket',
        imageUrl: '',
      );
      return const DishRecognitionResult(
        isRecognized: true,
        boxes: [
          DishDetectedBox(
            label: 'Nasi Semur Daging Sapi',
            price: 48000,
            normalizedRect: Rect.fromLTRB(0.14, 0.12, 0.86, 0.88),
            product: matched,
            fallbackAsset: 'assets/images/dish_menu_paket.png',
          ),
        ],
      );
    }

    if (captureSequence % 2 == 1) {
      const riceAlt = PosProduct(
        id: 9203,
        sku: 'DR-STN-003',
        name: 'Nasi Pilau',
        basePrice: 13000,
        categoryId: 0,
        categoryName: 'Makanan',
        stock: 99,
        description: 'Stub satuan uji widget',
        packagingInfo: 'Menu Satuan',
        imageUrl: '',
      );
      const sideAlt = PosProduct(
        id: 9204,
        sku: 'DR-STN-004',
        name: 'Kari Ayam Manis',
        basePrice: 38000,
        categoryId: 0,
        categoryName: 'Makanan',
        stock: 99,
        description: 'Stub satuan uji widget',
        packagingInfo: 'Menu Satuan',
        imageUrl: '',
      );
      return const DishRecognitionResult(
        isRecognized: true,
        boxes: [
          DishDetectedBox(
            label: 'Nasi Pilau',
            price: 13000,
            normalizedRect: Rect.fromLTRB(0.10, 0.16, 0.56, 0.62),
            product: riceAlt,
            fallbackAsset: 'assets/images/dish_satuan_nasi.png',
          ),
          DishDetectedBox(
            label: 'Kari Ayam Manis',
            price: 38000,
            normalizedRect: Rect.fromLTRB(0.46, 0.38, 0.90, 0.88),
            product: sideAlt,
            fallbackAsset: 'assets/images/dish_satuan_ayam.png',
          ),
        ],
      );
    }

    const rice = PosProduct(
      id: 9201,
      sku: 'DR-STN-001',
      name: 'Nasi Putih',
      basePrice: 10000,
      categoryId: 0,
      categoryName: 'Makanan',
      stock: 99,
      description: 'Stub satuan uji widget',
      packagingInfo: 'Menu Satuan',
      imageUrl: '',
    );
    const sideDish = PosProduct(
      id: 9202,
      sku: 'DR-STN-002',
      name: 'Semur Daging Sapi',
      basePrice: 48000,
      categoryId: 0,
      categoryName: 'Makanan',
      stock: 99,
      description: 'Stub satuan uji widget',
      packagingInfo: 'Menu Satuan',
      imageUrl: '',
    );
    return const DishRecognitionResult(
      isRecognized: true,
      boxes: [
        DishDetectedBox(
          label: 'Nasi Putih',
          price: 10000,
          normalizedRect: Rect.fromLTRB(0.16, 0.16, 0.56, 0.58),
          product: rice,
          fallbackAsset: 'assets/images/dish_satuan_nasi.png',
        ),
        DishDetectedBox(
          label: 'Semur Daging Sapi',
          price: 48000,
          normalizedRect: Rect.fromLTRB(0.28, 0.38, 0.86, 0.86),
          product: sideDish,
          fallbackAsset: 'assets/images/dish_satuan_ayam.png',
        ),
      ],
    );
  }
}

class _StubAuthRepository implements AuthRepository {
  @override
  Future<(AuthToken?, AppFailure?)> login({
    required String email,
    required String password,
  }) async {
    const user = UserProfile(
      id: 1,
      username: 'kasir@katopos.id',
      email: 'kasir@katopos.id',
      fullName: 'Sekarisma Putri',
      isActive: true,
      role: 'CASHIER',
    );
    return (
      const AuthToken(
        accessToken: 'stub_token',
        tokenType: 'Bearer',
        user: user,
      ),
      null,
    );
  }

  @override
  Future<(UserProfile?, AppFailure?)> getCurrentUser() async {
    return (
      const UserProfile(
        id: 1,
        username: 'kasir@katopos.id',
        email: 'kasir@katopos.id',
        fullName: 'Sekarisma Putri',
        isActive: true,
        role: 'CASHIER',
      ),
      null,
    );
  }

  @override
  Future<bool> hasValidSession() async => false;

  @override
  Future<(List<Outlet>?, AppFailure?)> getAccessibleOutlets() async => (
        const [
          Outlet(
            id: 1,
            tenantId: 1,
            code: 'OUT-01',
            name: 'Kato & Co. Sudirman',
          ),
        ],
        null,
      );

  @override
  Future<void> logout() async {}

  @override
  Future<(AuthToken?, AppFailure?)> refreshToken() async => (null, null);

  @override
  Future<(UserProfile?, AppFailure?)> register({
    required String username,
    required String password,
    required String email,
    String? fullName,
  }) async =>
      (null, null);
}

class _StubPosRepository implements PosRepository {
  @override
  Future<(List<PosProduct>?, AppFailure?)> getCatalog({
    int? categoryId,
    String? search,
    int? outletId,
    int page = 1,
    int perPage = 50,
  }) async =>
      (const <PosProduct>[], null);

  @override
  Future<(List<ProductCategory>?, AppFailure?)> getCategories({
    int? outletId,
  }) async =>
      (const [ProductCategory(id: 0, name: 'Semua')], null);

  @override
  Future<(CheckoutResult?, AppFailure?)> checkout({
    int? saleId,
    required int outletId,
    required String paymentMethod,
    int? cashReceived,
    required List<CartItem> items,
    String receiptFormat = 'A',
    String? idempotencyKey,
  }) async =>
      (null, null);

  @override
  Future<(QrisPaymentInfo?, AppFailure?)> initiateQris({
    required int saleId,
    String? idempotencyKey,
  }) async =>
      (null, null);

  @override
  Future<(QrisPaymentInfo?, AppFailure?)> checkPaymentStatus({
    required int paymentId,
  }) async =>
      (null, null);

  @override
  Future<(bool, String?, AppFailure?)> verifyPayment({
    required int paymentId,
  }) async =>
      (true, null, null);

  @override
  Future<(bool, String?, AppFailure?)> simulateQrisPayment({
    required int paymentId,
  }) async =>
      (true, null, null);

  @override
  Future<(List<SaleRecord>?, AppFailure?)> getSales({
    int? outletId,
    String? startDate,
    String? endDate,
    String? status,
    int page = 1,
    int perPage = 50,
  }) async =>
      (const <SaleRecord>[], null);

  @override
  Future<(PosConnectivity?, AppFailure?)> pingPos() async =>
      (PosConnectivity.initial(), null);

  @override
  Future<(bool, String?, AppFailure?)> cancelSale({
    required int saleId,
    String? reason,
  }) async =>
      (true, null, null);

  @override
  Future<((List<SystemNotification>, int)?, AppFailure?)> getNotifications({
    bool? isRead,
    int page = 1,
    int perPage = 20,
  }) async =>
      ((const <SystemNotification>[], 0), null);

  @override
  Future<(bool, AppFailure?)> markNotificationAsRead({required int id}) async =>
      (true, null);

  @override
  Future<(bool, AppFailure?)> markAllNotificationsAsRead() async =>
      (true, null);
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('DishRecognitionScreen Responsive & Drawer Navigation Tests', () {
    testWidgets(
      'Tablet Landscape (1280x800): Cards render side-by-side cleanly with zero overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: DishRecognitionScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Kato POS'), findsNothing);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Image &&
                w.image is AssetImage &&
                (w.image as AssetImage).assetName == 'assets/Logo/LogoText.png',
          ),
          findsOneWidget,
        );
        expect(find.text('Dish Recognition'), findsOneWidget);
        expect(find.text('Pilih Kategori Hidangan'), findsOneWidget);
        expect(find.text('Menu Paket'), findsOneWidget);
        expect(find.text('Menu Satuan'), findsOneWidget);
        expect(
          find.text('2026 @ Kato POS. Hak Cipta Dilindungi Undang-Undang.'),
          findsNothing,
        );

        final headerRect = tester.getRect(find.text('Dish Recognition'));
        final promptRect = tester.getRect(find.text('Pilih Kategori Hidangan'));
        expect(promptRect.top - headerRect.bottom, greaterThanOrEqualTo(100.0));

        final paketCardRect = tester.getRect(
          find.ancestor(
            of: find.text('Menu Paket'),
            matching: find.byType(InkWell),
          ).first,
        );
        final satuanCardRect = tester.getRect(
          find.ancestor(
            of: find.text('Menu Satuan'),
            matching: find.byType(InkWell),
          ).first,
        );
        expect(paketCardRect.left, lessThan(satuanCardRect.left));
        expect((paketCardRect.top - satuanCardRect.top).abs(), lessThan(1.0));
        expect((paketCardRect.height - satuanCardRect.height).abs(), lessThan(1.0));
      },
    );

    testWidgets(
      'Tablet Portrait (800x1280): Cards render side-by-side cleanly with zero overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(800, 1280);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: DishRecognitionScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final paketPos = tester.getTopLeft(find.text('Menu Paket'));
        final satuanPos = tester.getTopLeft(find.text('Menu Satuan'));
        expect(paketPos.dx, lessThan(satuanPos.dx));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Mobile Portrait (390x844) & Narrow Phone (320x640): Cards stack vertically with zero overflow',
      (WidgetTester tester) async {
        for (final size in [const Size(390, 844), const Size(320, 640)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            const ProviderScope(
              child: MaterialApp(home: DishRecognitionScreen()),
            ),
          );
          await tester.pumpAndSettle();

          final paketPos = tester.getTopLeft(find.text('Menu Paket'));
          final satuanPos = tester.getTopLeft(find.text('Menu Satuan'));
          expect(paketPos.dy, lessThan(satuanPos.dy));
          expect(tester.takeException(), isNull);
        }
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
      },
    );

    testWidgets(
      'Phone Landscape (844x360): Compact layout scrolls cleanly without RenderFlex overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(844, 360);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: DishRecognitionScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Dish Recognition'), findsOneWidget);
        expect(find.text('Menu Paket'), findsOneWidget);
        expect(find.text('Menu Satuan'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Both Menu Paket and Menu Satuan navigate to DishRecognitionScanScreen with active mode badge',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              posRepositoryProvider.overrideWithValue(_StubPosRepository()),
              dishRecognitionRepositoryProvider.overrideWithValue(
                _StubDishRecognitionRepository(),
              ),
              dishCameraDriverProvider.overrideWithValue(
                _UnavailableCameraDriver(),
              ),
            ],
            child: const MaterialApp(home: DishRecognitionScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Tap Menu Paket -> navigates to DishRecognitionScanScreen with Menu Paket badge
        await tester.tap(find.text('Menu Paket'));
        await tester.pumpAndSettle();
        expect(find.byType(DishRecognitionScanScreen), findsOneWidget);
        expect(find.text('Menu Paket'), findsOneWidget);
        expect(find.text('Detail Pesanan'), findsOneWidget);
        expect(find.text('Belum ada menu terdeteksi.'), findsOneWidget);
        expect(
          find.text(
            'Posisikan makanan Anda tepat dibawah kamera, sistem akan mendeteksi menu yang diambil.',
          ),
          findsOneWidget,
        );
        expect(find.text('Ambil Gambar'), findsOneWidget);
        expect(find.text('Online'), findsOneWidget);

        // Capture in Menu Paket -> 1 unified package bounding box + 1 item in Detail Pesanan
        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();
        expect(find.text('Nasi Semur Daging Sapi'), findsNWidgets(2));
        expect(find.text('Rp 48.000'), findsNWidgets(3));
        expect(find.text('Gambar Berikutnya'), findsOneWidget);
        expect(find.text('Pilih ulang kategori'), findsOneWidget);
        expect(find.text('Proses Pembayaran'), findsOneWidget);

        // Return to category selection
        await tester.tap(find.byTooltip('Kembali'));
        await tester.pumpAndSettle();
        expect(find.byType(DishRecognitionScanScreen), findsNothing);
        expect(find.byType(DishRecognitionScreen), findsOneWidget);

        // Tap Menu Satuan -> navigates to the SAME DishRecognitionScanScreen with Menu Satuan badge
        await tester.tap(find.text('Menu Satuan'));
        await tester.pumpAndSettle();
        expect(find.byType(DishRecognitionScanScreen), findsOneWidget);
        expect(find.text('Menu Satuan'), findsOneWidget);
        expect(find.text('Ambil Gambar'), findsOneWidget);

        // Capture in Menu Satuan -> 2 separate component bounding boxes + 2 items in Detail Pesanan
        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();
        expect(find.text('Nasi Putih'), findsNWidgets(2));
        expect(find.text('Semur Daging Sapi'), findsNWidgets(2));
        expect(find.text('Rp 10.000'), findsNWidgets(2));
        expect(find.text('Rp 58.000'), findsOneWidget);
      },
    );

    testWidgets(
      'Menu Satuan multi-capture accumulates items via Gambar Berikutnya and proceeds to PaymentScreen',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final container = ProviderContainer(
          overrides: [
            posRepositoryProvider.overrideWithValue(_StubPosRepository()),
            dishRecognitionRepositoryProvider.overrideWithValue(
              _StubDishRecognitionRepository(),
            ),
            dishCameraDriverProvider.overrideWithValue(
              _UnavailableCameraDriver(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Capture 1: Nasi Putih (10k) + Semur Daging Sapi (48k) -> 58k
        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();
        expect(find.text('Rp 58.000'), findsOneWidget);

        // Next shot
        await tester.tap(find.text('Gambar Berikutnya'));
        await tester.pumpAndSettle();
        expect(find.text('Gambar Berikutnya'), findsNothing);
        expect(find.text('Rp 58.000'), findsOneWidget);

        // Capture 2: Nasi Pilau (13k) + Kari Ayam Manis (38k) -> total 109k
        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();
        expect(find.text('Nasi Pilau'), findsNWidgets(2));
        expect(find.text('Kari Ayam Manis'), findsNWidgets(2));
        expect(find.text('Rp 109.000'), findsOneWidget);

        // Proses Pembayaran transfers items into cartProvider and opens QRIS directly (no Cash)
        await tester.tap(find.text('Proses Pembayaran'));
        await tester.pumpAndSettle();
        expect(find.byType(QrisPaymentScreen), findsOneWidget);
        expect(find.byType(CashPaymentScreen), findsNothing);
        // Preferensi Tunai/QRIS pada halaman Home tetap tidak berubah
        expect(container.read(selectedPaymentMethodProvider), PaymentMethod.cash);
        expect(container.read(cartProvider).length, 4);
        expect(container.read(cartTotalAmountProvider), 109000);
      },
    );

    testWidgets(
      'Unrecognized menu capture displays Menu tidak terdeteksi modal without errors',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              posRepositoryProvider.overrideWithValue(_StubPosRepository()),
              dishCameraDriverProvider.overrideWithValue(
                _UnavailableCameraDriver(),
              ),
              dishRecognizerProvider.overrideWithValue(
                ({
                  required category,
                  required catalogProducts,
                  required captureSequence,
                  imagePath,
                  imageBytes,
                  threshold,
                }) async =>
                    (const DishRecognitionResult.unrecognized(), null),
              ),
            ],
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.paket,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();

        expect(find.text('Menu tidak terdeteksi'), findsOneWidget);
        expect(
          find.text(
            'Makanan berhasil terdeteksi, namun tidak sesuai dengan menu yang tersedia. Silakan periksa kembali.',
          ),
          findsOneWidget,
        );
        expect(find.text('Pilih ulang kategori'), findsOneWidget);
        expect(find.text('Belum ada menu terdeteksi.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Camera permission denied shows safe recovery UI with zero crashes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              posRepositoryProvider.overrideWithValue(_StubPosRepository()),
              dishCameraDriverProvider.overrideWithValue(_DeniedCameraDriver()),
            ],
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Izin Kamera Diperlukan'), findsOneWidget);
        expect(find.text('Coba Aktifkan Kamera'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'DishRecognitionScanScreen Responsive Tests (Live & Captured): Tablet Landscape/Portrait, Phone Portrait, Narrow Phone, Phone Landscape',
      (WidgetTester tester) async {
        final cases = [
          (size: const Size(1280, 800), sideBySide: true),
          (size: const Size(800, 1280), sideBySide: true),
          (size: const Size(844, 360), sideBySide: true),
          (size: const Size(390, 844), sideBySide: false),
          (size: const Size(320, 640), sideBySide: false),
        ];

        for (final c in cases) {
          tester.view.physicalSize = c.size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey(c.size),
              overrides: [
                posRepositoryProvider.overrideWithValue(_StubPosRepository()),
                dishRecognitionRepositoryProvider.overrideWithValue(
                  _StubDishRecognitionRepository(),
                ),
                dishCameraDriverProvider.overrideWithValue(
                  _UnavailableCameraDriver(),
                ),
              ],
              child: const MaterialApp(
                home: DishRecognitionScanScreen(
                  initialCategory: DishRecognitionCategory.satuan,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Menu Satuan'), findsOneWidget);
          expect(find.text('Ambil Gambar'), findsOneWidget);
          expect(find.text('Detail Pesanan'), findsOneWidget);
          expect(find.text('Belum ada menu terdeteksi.'), findsOneWidget);

          final capturePos = tester.getTopLeft(find.text('Ambil Gambar'));
          final detailPos = tester.getTopLeft(find.text('Detail Pesanan'));
          if (c.sideBySide) {
            expect(capturePos.dx, lessThan(detailPos.dx));
          } else {
            expect(capturePos.dy, lessThan(detailPos.dy));
          }

          // Capture to verify post-detection layout across all viewports without overflow
          await tester.tap(find.text('Ambil Gambar'));
          await tester.pumpAndSettle();
          expect(find.text('Gambar Berikutnya'), findsOneWidget);
          expect(find.text('Proses Pembayaran'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
      },
    );

    testWidgets(
      'Login 5x logo tap -> Setup Perangkat Kiosk (/kiosk/ping) -> DishRecognitionScreen -> Scan -> 5x logo tap exit to Login (Tablet & Phone)',
      (WidgetTester tester) async {
        for (final size in [const Size(1280, 800), const Size(390, 844)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          final storage = _InMemorySecureStorage({});
          String? pingUuid;
          String? pingToken;
          final mockDio = Dio(BaseOptions(baseUrl: 'https://pos.example.com/api/v1'))
            ..httpClientAdapter = _KioskPingAdapter((options) {
              pingUuid = options.headers['X-Device-UUID'] as String?;
              pingToken = options.headers['X-Device-Token'] as String?;
              return ResponseBody.fromString(
                jsonEncode({
                  'success': true,
                  'data': {'outlet_id': 7, 'outlet_name': 'Kato Kiosk Sudirman'},
                }),
                200,
                headers: {
                  Headers.contentTypeHeader: [Headers.jsonContentType],
                },
              );
            });

          final container = ProviderContainer(
            overrides: [
              secureStorageProvider.overrideWithValue(storage),
              dioProvider.overrideWithValue(mockDio),
              authRepositoryProvider.overrideWithValue(_StubAuthRepository()),
              posRepositoryProvider.overrideWithValue(_StubPosRepository()),
              dishRecognitionRepositoryProvider.overrideWithValue(
                _StubDishRecognitionRepository(),
              ),
              dishCameraDriverProvider.overrideWithValue(
                _UnavailableCameraDriver(),
              ),
            ],
          );

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const NexSellApp(),
            ),
          );
          await tester.pumpAndSettle();

          // Tap logo 5x on LoginScreen to open Setup Perangkat Kiosk popup
          final logoTrigger = find.byKey(
            const ValueKey('login-kiosk-logo-trigger'),
          );
          await tester.ensureVisible(logoTrigger);
          for (var i = 0; i < 5; i++) {
            await tester.tap(logoTrigger);
          }
          await tester.pumpAndSettle();

          expect(find.text('Setup Perangkat Kiosk'), findsOneWidget);
          await tester.enterText(
            find.widgetWithText(TextField, 'Device UUID'),
            'uuid-kiosk-001',
          );
          await tester.enterText(
            find.widgetWithText(TextField, 'Device Token'),
            'secret-token-001',
          );
          await tester.tap(find.text('Simpan'));
          await tester.pumpAndSettle();

          expect(pingUuid, 'uuid-kiosk-001');
          expect(pingToken, 'secret-token-001');

          // Redirects straight into DishRecognitionScreen (Kembali hidden in Kiosk mode)
          expect(find.byType(DishRecognitionScreen), findsOneWidget);
          expect(find.text('Pilih Kategori Hidangan'), findsOneWidget);
          expect(find.text('Kato Kiosk Sudirman'), findsOneWidget);
          expect(find.text('Kembali'), findsNothing);

          // Tap Menu Satuan -> opens DishRecognitionScanScreen
          await tester.tap(find.text('Menu Satuan'));
          await tester.pumpAndSettle();
          expect(find.byType(DishRecognitionScanScreen), findsOneWidget);
          expect(find.text('Ambil Gambar'), findsOneWidget);

          // Back to DishRecognitionScreen
          await tester.tap(find.byTooltip('Kembali'));
          await tester.pumpAndSettle();
          expect(find.byType(DishRecognitionScreen), findsOneWidget);

          // Hidden 5x logo tap on DishRecognitionScreen exits Kiosk mode -> LoginScreen
          final exitTrigger = find.byKey(
            const ValueKey('kiosk-exit-logo-trigger'),
          );
          for (var i = 0; i < 5; i++) {
            await tester.tap(exitTrigger);
          }
          await tester.pumpAndSettle();
          expect(find.text('Keluar dari Mode Kiosk?'), findsOneWidget);
          await tester.tap(find.text('Keluar ke Login'));
          await tester.pumpAndSettle();

          expect(find.byType(DishRecognitionScreen), findsNothing);
          expect(find.text('Masuk ke akun Anda'), findsOneWidget);

          container.dispose();
        }
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
      },
    );

    test(
      'DishCameraViewportGeometry fills stage full-frame while maintaining 1:1 sensor aspect without distortion',
      () {
        final cases = [
          // Tablet Landscape (16:9 stream in ~920x736 stage)
          (w: 920.0, h: 736.0, ratio: 16 / 9),
          // Tablet Landscape (4:3 stream)
          (w: 920.0, h: 736.0, ratio: 4 / 3),
          // Tablet Portrait (9:16 stream in ~490x1216 stage)
          (w: 490.0, h: 1216.0, ratio: 9 / 16),
          // Phone Portrait (9:16 stream in ~390x436 stage)
          (w: 390.0, h: 436.0, ratio: 9 / 16),
          // Phone Portrait (3:4 stream)
          (w: 390.0, h: 436.0, ratio: 3 / 4),
          // Phone Landscape (16:9 stream)
          (w: 574.0, h: 306.0, ratio: 16 / 9),
        ];

        for (final c in cases) {
          final full = DishCameraViewportGeometry.compute(
            maxWidth: c.w,
            maxHeight: c.h,
            previewAspectRatio: c.ratio,
          );
          expect(full.frameSize.width, closeTo(c.w, 0.01));
          expect(full.frameSize.height, closeTo(c.h, 0.01));
          expect(
            (full.renderSize.width / full.renderSize.height - c.ratio).abs(),
            lessThan(0.001),
          );
          expect(full.renderSize.width, greaterThanOrEqualTo(full.frameSize.width - 0.01));
          expect(full.renderSize.height, greaterThanOrEqualTo(full.frameSize.height - 0.01));

          // Optional finite crop cap remains honored when requested explicitly
          final capped = DishCameraViewportGeometry.compute(
            maxWidth: c.w,
            maxHeight: c.h,
            previewAspectRatio: c.ratio,
            maxCropFactor: 1.28,
          );
          expect(capped.frameSize.width, lessThanOrEqualTo(c.w + 0.01));
          expect(capped.frameSize.height, lessThanOrEqualTo(c.h + 0.01));
          expect(
            (capped.renderSize.width / capped.renderSize.height - c.ratio).abs(),
            lessThan(0.001),
          );
          expect(
            capped.renderSize.width / capped.frameSize.width,
            lessThanOrEqualTo(1.281),
          );
          expect(
            capped.renderSize.height / capped.frameSize.height,
            lessThanOrEqualTo(1.281),
          );
        }
      },
    );

    testWidgets(
      'Live CameraPreview renders full-frame 1:1 proportions with overlaid controls across Tablet & Phone orientations',
      (WidgetTester tester) async {
        // 1. Tablet Landscape (1280x800) with accelerometer reporting portraitUp
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('ready-tablet'),
            overrides: [
              posRepositoryProvider.overrideWithValue(_StubPosRepository()),
              dishCameraDriverProvider.overrideWithValue(
                const _ReadyCameraDriver(
                  deviceOrientation: DeviceOrientation.portraitUp,
                  previewSize: Size(1280, 720),
                ),
              ),
            ],
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tabletStageRect = tester.getRect(
          find.byKey(const ValueKey('dish-camera-stage')),
        );
        final tabletFrameRect = tester.getRect(
          find.byKey(const ValueKey('live-camera-viewport-frame')),
        );
        final tabletRender = tester.getSize(
          find.byKey(const ValueKey('live-camera-render-surface')),
        );
        expect(tabletFrameRect.width, closeTo(tabletStageRect.width, 0.5));
        expect(tabletFrameRect.height, closeTo(tabletStageRect.height, 0.5));
        expect(tabletRender.width, greaterThan(tabletRender.height));
        expect(
          (tabletRender.width / tabletRender.height - (16 / 9)).abs(),
          lessThan(0.01),
        );
        expect(
          tabletRender.width,
          greaterThanOrEqualTo(tabletFrameRect.width - 0.5),
        );
        expect(
          tabletRender.height,
          greaterThanOrEqualTo(tabletFrameRect.height - 0.5),
        );

        final tabletAiRect = tester.getRect(
          find.byKey(const ValueKey('live-ai-status-pill')),
        );
        final tabletCategoryRect = tester.getRect(find.text('Menu Satuan'));
        final tabletCaptureRect = tester.getRect(find.text('Ambil Gambar'));
        expect(tabletAiRect.top, greaterThanOrEqualTo(tabletStageRect.top));
        expect(tabletAiRect.left, greaterThanOrEqualTo(tabletStageRect.left));
        expect(tabletCategoryRect.right, lessThanOrEqualTo(tabletStageRect.right));
        expect(tabletCaptureRect.bottom, lessThanOrEqualTo(tabletStageRect.bottom));
        expect(tabletAiRect.bottom, lessThan(tabletCaptureRect.top));
        expect(tabletCategoryRect.bottom, lessThan(tabletCaptureRect.top));
        expect(tabletAiRect.right, lessThan(tabletCategoryRect.left));
        expect(tester.takeException(), isNull);

        // 2. Phone Portrait (390x844), Narrow Phone (320x640), Phone Landscape (844x360)
        for (final size in [
          const Size(390, 844),
          const Size(320, 640),
          const Size(844, 360),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('ready-${size.width}x${size.height}'),
              overrides: [
                posRepositoryProvider.overrideWithValue(_StubPosRepository()),
                dishCameraDriverProvider.overrideWithValue(
                  const _ReadyCameraDriver(
                    deviceOrientation: DeviceOrientation.landscapeLeft,
                    previewSize: Size(1280, 720),
                  ),
                ),
              ],
              child: const MaterialApp(
                home: DishRecognitionScanScreen(
                  initialCategory: DishRecognitionCategory.paket,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final stageRect = tester.getRect(
            find.byKey(const ValueKey('dish-camera-stage')),
          );
          final frameRect = tester.getRect(
            find.byKey(const ValueKey('live-camera-viewport-frame')),
          );
          final renderSize = tester.getSize(
            find.byKey(const ValueKey('live-camera-render-surface')),
          );
          expect(frameRect.width, closeTo(stageRect.width, 0.5));
          expect(frameRect.height, closeTo(stageRect.height, 0.5));
          final isStagePortrait = size.height > size.width;
          if (isStagePortrait) {
            expect(renderSize.height, greaterThan(renderSize.width));
            expect(
              (renderSize.width / renderSize.height - (9 / 16)).abs(),
              lessThan(0.01),
            );
          } else {
            expect(renderSize.width, greaterThan(renderSize.height));
            expect(
              (renderSize.width / renderSize.height - (16 / 9)).abs(),
              lessThan(0.01),
            );
          }
          expect(renderSize.width, greaterThanOrEqualTo(frameRect.width - 0.5));
          expect(renderSize.height, greaterThanOrEqualTo(frameRect.height - 0.5));

          final aiRect = tester.getRect(
            find.byKey(const ValueKey('live-ai-status-pill')),
          );
          final categoryRect = tester.getRect(find.text('Menu Paket'));
          final captureRect = tester.getRect(find.text('Ambil Gambar'));
          expect(aiRect.top, greaterThanOrEqualTo(stageRect.top));
          expect(categoryRect.right, lessThanOrEqualTo(stageRect.right));
          expect(captureRect.bottom, lessThanOrEqualTo(stageRect.bottom));
          expect(aiRect.bottom, lessThan(captureRect.top));
          expect(categoryRect.bottom, lessThan(captureRect.top));
          expect(aiRect.right, lessThan(categoryRect.left));
          expect(tester.takeException(), isNull);
        }

        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
      },
    );

    testWidgets(
      'API recognize failure shows error SnackBar without false Menu tidak terdeteksi modal',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              posRepositoryProvider.overrideWithValue(_StubPosRepository()),
              dishCameraDriverProvider.overrideWithValue(
                _UnavailableCameraDriver(),
              ),
              dishRecognizerProvider.overrideWithValue(
                ({
                  required category,
                  required catalogProducts,
                  required captureSequence,
                  imagePath,
                  imageBytes,
                  threshold,
                }) async =>
                    (null, const NetworkFailure('Koneksi ke server timeout.')),
              ),
            ],
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();

        expect(find.text('Koneksi ke server timeout.'), findsOneWidget);
        expect(find.text('Menu tidak terdeteksi'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Ready camera automatically resumes Live AI Siaga stream after Ambil Gambar fails on backend',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        _FakeCameraController? activeController;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              posRepositoryProvider.overrideWithValue(_StubPosRepository()),
              dishCameraDriverProvider.overrideWithValue(
                _ReadyCameraDriver(
                  deviceOrientation: DeviceOrientation.landscapeLeft,
                  enableStreaming: true,
                  onControllerCreated: (ctrl) => activeController = ctrl,
                ),
              ),
              dishRecognizerProvider.overrideWithValue(
                ({
                  required category,
                  required catalogProducts,
                  required captureSequence,
                  imagePath,
                  imageBytes,
                  threshold,
                }) async =>
                    (
                  null,
                  const ServerFailure(
                    'gagal memproses gambar pada AI Recognizer: Client.Timeout exceeded',
                  ),
                ),
              ),
            ],
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(activeController!.value.isStreamingImages, isTrue);
        expect(find.text('Live AI Siaga'), findsOneWidget);

        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('gagal memproses gambar pada AI Recognizer'),
          findsOneWidget,
        );
        // Must resume live stream ('Live AI Siaga'), not stall at 'Live Kamera'
        expect(activeController!.value.isStreamingImages, isTrue);
        expect(find.text('Live AI Siaga'), findsOneWidget);
        expect(find.text('Live Kamera'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'API multi-quantity recognize result populates Detail Pesanan with exact qty and transfers to cartProvider',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final container = ProviderContainer(
          overrides: [
            posRepositoryProvider.overrideWithValue(_StubPosRepository()),
            dishCameraDriverProvider.overrideWithValue(
              _UnavailableCameraDriver(),
            ),
            dishRecognizerProvider.overrideWithValue(
              ({
                required category,
                required catalogProducts,
                required captureSequence,
                imagePath,
                imageBytes,
                threshold,
              }) async => (
                const DishRecognitionResult(
                  isRecognized: true,
                  items: [
                    DishOrderLine(
                      product: PosProduct(
                        id: 501,
                        sku: 'NS-01',
                        name: 'Nasi Putih',
                        basePrice: 10000,
                        categoryId: 1,
                        categoryName: 'Menu Satuan',
                        stock: 30,
                        description: 'Nasi putih hangat',
                        packagingInfo: 'Piring',
                        imageUrl: '',
                      ),
                      qty: 2,
                      fallbackAsset: 'assets/images/dish_satuan_nasi.png',
                      confidence: 0.94,
                    ),
                  ],
                  totalItems: 2,
                  grandTotal: 20000,
                ),
                null,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();

        expect(find.text('Nasi Putih (x2)'), findsNWidgets(2));
        expect(find.text('Rp 10.000'), findsOneWidget);
        expect(find.text('Rp 20.000'), findsNWidgets(2));

        await tester.tap(find.text('Proses Pembayaran'));
        await tester.pumpAndSettle();
        expect(find.byType(QrisPaymentScreen), findsOneWidget);
        expect(find.byType(CashPaymentScreen), findsNothing);
        expect(container.read(cartProvider).single.qty, 2);
        expect(container.read(cartTotalAmountProvider), 20000);
      },
    );

    testWidgets(
      'Real-time camera stream detects food automatically with Live Bounding Boxes while Ambil Gambar still commits cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        _FakeCameraController? activeController;
        final recognizerCalls = <(DishRecognitionCategory, Uint8List?, String?)>[];

        final container = ProviderContainer(
          overrides: [
            posRepositoryProvider.overrideWithValue(_StubPosRepository()),
            dishLiveSettleDurationProvider.overrideWithValue(Duration.zero),
            dishLiveScanCooldownProvider.overrideWithValue(
              const Duration(milliseconds: 50),
            ),
            dishCameraDriverProvider.overrideWithValue(
              _ReadyCameraDriver(
                deviceOrientation: DeviceOrientation.landscapeLeft,
                enableStreaming: true,
                onControllerCreated: (ctrl) => activeController = ctrl,
              ),
            ),
            dishRecognizerProvider.overrideWithValue(
              ({
                required category,
                required catalogProducts,
                required captureSequence,
                imagePath,
                imageBytes,
                threshold,
              }) async {
                recognizerCalls.add((category, imageBytes, imagePath));
                const rice = PosProduct(
                  id: 9201,
                  sku: 'DR-STN-001',
                  name: 'Nasi Putih',
                  basePrice: 10000,
                  categoryId: 0,
                  categoryName: 'Makanan',
                  stock: 99,
                  description: 'Real-time scan',
                  packagingInfo: 'Menu Satuan',
                  imageUrl: '',
                );
                const side = PosProduct(
                  id: 9202,
                  sku: 'DR-STN-002',
                  name: 'Semur Daging Sapi',
                  basePrice: 48000,
                  categoryId: 0,
                  categoryName: 'Makanan',
                  stock: 99,
                  description: 'Real-time scan',
                  packagingInfo: 'Menu Satuan',
                  imageUrl: '',
                );
                const lines = [
                  DishOrderLine(
                    product: rice,
                    qty: 1,
                    fallbackAsset: 'assets/images/dish_satuan_nasi.png',
                  ),
                  DishOrderLine(
                    product: side,
                    qty: 1,
                    fallbackAsset: 'assets/images/dish_satuan_ayam.png',
                  ),
                ];
                return (
                  DishRecognitionResult(
                    isRecognized: true,
                    items: lines,
                    boxes: DishDetectedBox.buildDisplayBoxes(
                      lines: lines,
                      category: category,
                    ),
                    totalItems: 2,
                    grandTotal: 58000,
                  ),
                  null,
                );
              },
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(activeController, isNotNull);
        expect(activeController!.value.isStreamingImages, isTrue);
        expect(find.byKey(const ValueKey('live-ai-status-pill')), findsOneWidget);
        expect(find.text('Live AI Siaga'), findsOneWidget);

        // Emit a real-time camera stream frame without tapping "Ambil Gambar"
        await tester.runAsync(() async {
          activeController!.emitSyntheticFrame(patternVariant: 1);
          await Future<void>.delayed(const Duration(milliseconds: 120));
        });
        await tester.pumpAndSettle();

        expect(recognizerCalls.length, 1);
        expect(recognizerCalls.first.$1, DishRecognitionCategory.satuan);
        expect(recognizerCalls.first.$2, isNotNull);
        expect(find.text('Live AI • 2 Terdeteksi'), findsOneWidget);
        // Live Bounding Box + Detail Pesanan render both detected items in real time
        expect(find.text('Nasi Putih'), findsNWidgets(2));
        expect(find.text('Semur Daging Sapi'), findsNWidgets(2));
        expect(find.text('Rp 58.000'), findsOneWidget);

        // Stationary identical scene after cooldown does not retrigger API calls (Pattern 2)
        await tester.runAsync(() async {
          activeController!.emitSyntheticFrame(patternVariant: 1);
          await Future<void>.delayed(const Duration(milliseconds: 60));
          activeController!.emitSyntheticFrame(patternVariant: 1);
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        await tester.pumpAndSettle();
        expect(recognizerCalls.length, 1);
        expect(find.text('Rp 58.000'), findsOneWidget);

        // Toggle pause Live AI cleanly
        await tester.tap(find.byKey(const ValueKey('live-ai-status-pill')));
        await tester.pumpAndSettle();
        expect(find.text('Live AI Dijeda'), findsOneWidget);
        expect(find.text('Belum ada menu terdeteksi.'), findsOneWidget);

        // Manual "Ambil Gambar" still works: stops stream, captures photo, locks items
        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();
        expect(recognizerCalls.length, 2);
        expect(recognizerCalls.last.$3, 'stub_captured_tray.jpg');
        expect(find.text('Gambar Berikutnya'), findsOneWidget);
        expect(find.text('Rp 58.000'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Real-time stream auto-dismisses Menu tidak terdeteksi modal and clears detection automatically when tray is lifted or swapped',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        _FakeCameraController? activeController;
        var nextResult = const DishRecognitionResult.unrecognized(
          unrecognizedCount: 1,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              posRepositoryProvider.overrideWithValue(_StubPosRepository()),
              dishLiveSettleDurationProvider.overrideWithValue(Duration.zero),
              dishLiveScanCooldownProvider.overrideWithValue(
                const Duration(milliseconds: 10),
              ),
              dishCameraDriverProvider.overrideWithValue(
                _ReadyCameraDriver(
                  deviceOrientation: DeviceOrientation.landscapeLeft,
                  enableStreaming: true,
                  onControllerCreated: (ctrl) => activeController = ctrl,
                ),
              ),
              dishRecognizerProvider.overrideWithValue(
                ({
                  required category,
                  required catalogProducts,
                  required captureSequence,
                  imagePath,
                  imageBytes,
                  threshold,
                }) async =>
                    (nextResult, null),
              ),
            ],
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.paket,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(activeController!.value.isStreamingImages, isTrue);

        // 1. Unknown dish placed under camera -> popup appears while stream keeps watching
        await tester.runAsync(() async {
          activeController!.emitSyntheticFrame(patternVariant: 3);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(activeController!.value.isStreamingImages, isTrue);
        expect(find.text('Menu tidak terdeteksi'), findsOneWidget);
        expect(find.text('Pilih ulang kategori'), findsOneWidget);
        expect(find.text('Belum ada menu terdeteksi.'), findsOneWidget);

        // 2. Tray lifted -> items: [], unrecognizedCount: 0 -> popup auto-dismisses!
        nextResult = const DishRecognitionResult.unrecognized(
          unrecognizedCount: 0,
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          activeController!.emitSyntheticFrame(patternVariant: 0);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(find.text('Menu tidak terdeteksi'), findsNothing);
        expect(find.text('Ambil Gambar'), findsOneWidget);

        // 3. Valid dish placed -> auto-detected with Live Bounding Box & Detail Pesanan
        const validProduct = PosProduct(
          id: 9101,
          sku: 'DR-PKT-001',
          name: 'Nasi Semur Daging Sapi',
          basePrice: 48000,
          categoryId: 0,
          categoryName: 'Menu Paket',
          stock: 20,
          description: 'Paket lengkap',
          packagingInfo: 'Piring',
          imageUrl: '',
        );
        const validLines = [
          DishOrderLine(
            product: validProduct,
            qty: 1,
            fallbackAsset: 'assets/images/dish_menu_paket.png',
          ),
        ];
        nextResult = DishRecognitionResult(
          isRecognized: true,
          items: validLines,
          boxes: DishDetectedBox.buildDisplayBoxes(
            lines: validLines,
            category: DishRecognitionCategory.paket,
          ),
          totalItems: 1,
          grandTotal: 48000,
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          activeController!.emitSyntheticFrame(patternVariant: 1);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(find.text('Nasi Semur Daging Sapi'), findsNWidgets(2));
        expect(find.text('Rp 48.000'), findsNWidgets(3));

        // 4. Valid tray lifted -> detection & live boxes clear automatically!
        nextResult = const DishRecognitionResult.unrecognized(
          unrecognizedCount: 0,
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          activeController!.emitSyntheticFrame(patternVariant: 0);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(find.text('Nasi Semur Daging Sapi'), findsNothing);
        expect(find.text('Belum ada menu terdeteksi.'), findsOneWidget);
        expect(find.text('Menu tidak terdeteksi'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Adding extra dishes in live camera view without lifting existing dish updates items, bounding boxes, Total, and payment amount automatically',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        _FakeCameraController? activeController;
        var recognizerCallCount = 0;
        const rice = PosProduct(
          id: 9201,
          sku: 'DR-STN-001',
          name: 'Nasi Putih',
          basePrice: 10000,
          categoryId: 0,
          categoryName: 'Menu Satuan',
          stock: 99,
          description: 'Nasi putih',
          packagingInfo: 'Piring',
          imageUrl: '',
        );
        const beef = PosProduct(
          id: 9202,
          sku: 'DR-STN-002',
          name: 'Semur Daging Sapi',
          basePrice: 48000,
          categoryId: 0,
          categoryName: 'Menu Satuan',
          stock: 99,
          description: 'Semur sapi',
          packagingInfo: 'Mangkuk',
          imageUrl: '',
        );

        var nextResult = DishRecognitionResult(
          isRecognized: true,
          items: const [
            DishOrderLine(
              product: rice,
              qty: 1,
              fallbackAsset: 'assets/images/dish_satuan_nasi.png',
            ),
          ],
          boxes: DishDetectedBox.buildDisplayBoxes(
            lines: const [
              DishOrderLine(
                product: rice,
                qty: 1,
                fallbackAsset: 'assets/images/dish_satuan_nasi.png',
              ),
            ],
            category: DishRecognitionCategory.satuan,
          ),
          totalItems: 1,
          grandTotal: 10000,
        );

        final container = ProviderContainer(
          overrides: [
            posRepositoryProvider.overrideWithValue(_StubPosRepository()),
            dishLiveSettleDurationProvider.overrideWithValue(Duration.zero),
            dishLiveScanCooldownProvider.overrideWithValue(
              const Duration(milliseconds: 10),
            ),
            dishCameraDriverProvider.overrideWithValue(
              _ReadyCameraDriver(
                deviceOrientation: DeviceOrientation.landscapeLeft,
                enableStreaming: true,
                onControllerCreated: (ctrl) => activeController = ctrl,
              ),
            ),
            dishRecognizerProvider.overrideWithValue(
              ({
                required category,
                required catalogProducts,
                required captureSequence,
                imagePath,
                imageBytes,
                threshold,
              }) async {
                recognizerCallCount++;
                return (nextResult, null);
              },
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Step 1: 1 dish placed -> Rp 10.000
        await tester.runAsync(() async {
          activeController!.emitSyntheticFrame(patternVariant: 1);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
        expect(recognizerCallCount, 1);
        expect(find.text('Nasi Putih'), findsNWidgets(2));
        expect(find.text('Rp 10.000'), findsNWidgets(3));

        // Stationary identical scene after cooldown does not fire redundant requests (Pattern 2)
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          activeController!.emitSyntheticFrame(patternVariant: 1);
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        await tester.pumpAndSettle();
        expect(recognizerCallCount, 1);

        // Step 2: Second dish added directly onto same tray without lifting first -> Rp 58.000
        const twoLines = [
          DishOrderLine(
            product: rice,
            qty: 1,
            fallbackAsset: 'assets/images/dish_satuan_nasi.png',
          ),
          DishOrderLine(
            product: beef,
            qty: 1,
            fallbackAsset: 'assets/images/dish_satuan_ayam.png',
          ),
        ];
        nextResult = DishRecognitionResult(
          isRecognized: true,
          items: twoLines,
          boxes: DishDetectedBox.buildDisplayBoxes(
            lines: twoLines,
            category: DishRecognitionCategory.satuan,
          ),
          totalItems: 2,
          grandTotal: 58000,
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          activeController!.emitSyntheticFrame(patternVariant: 2);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(recognizerCallCount, 2);
        expect(find.text('Nasi Putih'), findsNWidgets(2));
        expect(find.text('Semur Daging Sapi'), findsNWidgets(2));
        expect(find.text('Rp 58.000'), findsOneWidget);

        // Step 3: Extra Rice added onto tray (total 2 Nasi + 1 Semur = Rp 68.000)
        const threeQtyLines = [
          DishOrderLine(
            product: rice,
            qty: 2,
            fallbackAsset: 'assets/images/dish_satuan_nasi.png',
          ),
          DishOrderLine(
            product: beef,
            qty: 1,
            fallbackAsset: 'assets/images/dish_satuan_ayam.png',
          ),
        ];
        nextResult = DishRecognitionResult(
          isRecognized: true,
          items: threeQtyLines,
          boxes: DishDetectedBox.buildDisplayBoxes(
            lines: threeQtyLines,
            category: DishRecognitionCategory.satuan,
          ),
          totalItems: 3,
          grandTotal: 68000,
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          activeController!.emitSyntheticFrame(patternVariant: 4);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(recognizerCallCount, 3);

        expect(find.text('Nasi Putih (x2)'), findsNWidgets(2));
        expect(find.text('Semur Daging Sapi'), findsNWidgets(2));
        expect(find.text('Rp 68.000'), findsOneWidget);

        // Step 4: Proceed directly to QRIS PaymentScreen with updated live total (no Cash)
        await tester.tap(find.text('Proses Pembayaran'));
        await tester.pumpAndSettle();
        expect(find.byType(QrisPaymentScreen), findsOneWidget);
        expect(find.byType(CashPaymentScreen), findsNothing);
        expect(find.text('Kato POS System'), findsOneWidget);
        expect(find.text('Total Tagihan'), findsOneWidget);
        expect(find.text('Rp 68.000'), findsOneWidget);
        expect(find.text('Batalkan Pembayaran'), findsOneWidget);
        expect(container.read(cartTotalAmountProvider), 68000);

        // Cancel on QRIS shows Buat Ulang QR & Kembali without Ganti ke Tunai
        await tester.tap(find.text('Batalkan Pembayaran'));
        await tester.pumpAndSettle();
        expect(find.text('Buat Ulang QR'), findsOneWidget);
        expect(find.text('Kembali'), findsOneWidget);
        expect(find.text('Ganti ke Tunai'), findsNothing);

        // Step 5: Navigating back via Kembali resumes live detection stream automatically
        await tester.tap(find.text('Kembali'));
        await tester.pumpAndSettle();
        expect(find.byType(DishRecognitionScanScreen), findsOneWidget);
        expect(activeController!.value.isStreamingImages, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Switching Menu Satuan <-> Menu Paket discards stale in-flight responses, unlocks scan, and clamps edge bounding boxes within viewport',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        _FakeCameraController? activeController;
        final slowSatuanCompleter =
            Completer<(DishRecognitionResult?, AppFailure?)>();
        final requestedCategories = <DishRecognitionCategory>[];

        final container = ProviderContainer(
          overrides: [
            posRepositoryProvider.overrideWithValue(_StubPosRepository()),
            dishLiveSettleDurationProvider.overrideWithValue(Duration.zero),
            dishLiveScanCooldownProvider.overrideWithValue(Duration.zero),
            dishCameraDriverProvider.overrideWithValue(
              _ReadyCameraDriver(
                deviceOrientation: DeviceOrientation.landscapeLeft,
                enableStreaming: true,
                onControllerCreated: (ctrl) => activeController = ctrl,
              ),
            ),
            dishRecognizerProvider.overrideWithValue(
              ({
                required category,
                required catalogProducts,
                required captureSequence,
                imagePath,
                imageBytes,
                threshold,
              }) async {
                requestedCategories.add(category);
                if (category == DishRecognitionCategory.satuan) {
                  return slowSatuanCompleter.future;
                }
                const paketProduct = PosProduct(
                  id: 777,
                  sku: 'PKT-AYM-01',
                  name: 'Paket Ayam Bakar',
                  basePrice: 38000,
                  categoryId: 3,
                  categoryName: 'Menu Paket',
                  stock: 50,
                  description: 'Paket lengkap',
                  packagingInfo: 'Piring',
                  imageUrl: '',
                );
                return (
                  const DishRecognitionResult(
                    isRecognized: true,
                    items: [
                      DishOrderLine(
                        product: paketProduct,
                        qty: 1,
                        fallbackAsset: 'assets/images/dish_menu_paket.png',
                      ),
                    ],
                    boxes: [
                      DishDetectedBox(
                        label: 'Paket Ayam Bakar',
                        price: 38000,
                        normalizedRect: Rect.fromLTRB(0.88, 0.85, 0.99, 0.99),
                        product: paketProduct,
                        fallbackAsset: 'assets/images/dish_menu_paket.png',
                        qty: 1,
                        isFromServerCoordinates: true,
                      ),
                    ],
                    totalItems: 1,
                    grandTotal: 38000,
                  ),
                  null,
                );
              },
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger slow Satuan scan while still in Menu Satuan mode
        await tester.runAsync(() async {
          activeController!.emitSyntheticFrame(patternVariant: 1);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pump();
        expect(requestedCategories, [DishRecognitionCategory.satuan]);

        // Switch immediately to Menu Paket while Satuan request is still pending
        await tester.tap(find.text('Menu Satuan'));
        await tester.pumpAndSettle();
        expect(find.text('Menu Paket'), findsOneWidget);

        // New Paket frame must scan immediately without stalling behind slow Satuan HTTP call
        await tester.runAsync(() async {
          activeController!.emitSyntheticFrame(patternVariant: 2);
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();
        expect(requestedCategories, [
          DishRecognitionCategory.satuan,
          DishRecognitionCategory.paket,
        ]);

        // Resolve the old stale Satuan HTTP call afterward -> must be discarded cleanly!
        const staleProduct = PosProduct(
          id: 999,
          sku: 'STALE-01',
          name: 'Nasi Putih Stale',
          basePrice: 12000,
          categoryId: 1,
          categoryName: 'Menu Satuan',
          stock: 10,
          description: 'Stale',
          packagingInfo: 'Piring',
          imageUrl: '',
        );
        slowSatuanCompleter.complete((
          const DishRecognitionResult(
            isRecognized: true,
            items: [
              DishOrderLine(
                product: staleProduct,
                qty: 1,
                fallbackAsset: 'assets/images/dish_satuan_nasi.png',
              ),
            ],
            totalItems: 1,
            grandTotal: 12000,
          ),
          null,
        ));
        await tester.pumpAndSettle();

        expect(find.text('Nasi Putih Stale'), findsNothing);
        expect(find.text('Paket Ayam Bakar'), findsNWidgets(2));
        expect(find.text('Rp 38.000'), findsNWidgets(3));

        // Edge bounding box must be clamped cleanly inside viewport bounds
        final viewportRect = tester.getRect(
          find.byKey(const ValueKey('live-camera-viewport-frame')),
        );
        final labelRect = tester.getRect(find.text('Paket Ayam Bakar').first);
        expect(labelRect.right, lessThanOrEqualTo(viewportRect.right + 1.0));
        expect(labelRect.bottom, lessThanOrEqualTo(viewportRect.bottom + 1.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Displays Stok Menu Habis popup, blocks QRIS payment until out-of-stock item is removed or replaced, and auto-dismisses when tray is lifted',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        _FakeCameraController? activeController;
        const stockedRice = PosProduct(
          id: 9201,
          sku: 'DR-STN-001',
          name: 'Nasi Putih',
          basePrice: 10000,
          categoryId: 0,
          categoryName: 'Makanan',
          stock: 10,
          description: 'Tersedia',
          packagingInfo: 'Piring',
          imageUrl: '',
        );
        const outOfStockChicken = PosProduct(
          id: 9205,
          sku: 'DR-STN-005',
          name: 'Ayam Bakar Madu',
          basePrice: 25000,
          categoryId: 0,
          categoryName: 'Makanan',
          stock: 0,
          description: 'Habis',
          packagingInfo: 'Piring',
          imageUrl: '',
        );

        var nextResult = DishRecognitionResult(
          isRecognized: true,
          items: const [
            DishOrderLine(
              product: stockedRice,
              qty: 1,
              fallbackAsset: 'assets/images/dish_satuan_nasi.png',
            ),
            DishOrderLine(
              product: outOfStockChicken,
              qty: 1,
              fallbackAsset: 'assets/images/dish_satuan_ayam.png',
            ),
          ],
          boxes: DishDetectedBox.buildDisplayBoxes(
            lines: const [
              DishOrderLine(
                product: stockedRice,
                qty: 1,
                fallbackAsset: 'assets/images/dish_satuan_nasi.png',
              ),
              DishOrderLine(
                product: outOfStockChicken,
                qty: 1,
                fallbackAsset: 'assets/images/dish_satuan_ayam.png',
              ),
            ],
            category: DishRecognitionCategory.satuan,
          ),
          totalItems: 2,
          grandTotal: 35000,
        );

        final container = ProviderContainer(
          overrides: [
            posRepositoryProvider.overrideWithValue(_StubPosRepository()),
            dishLiveSettleDurationProvider.overrideWithValue(Duration.zero),
            dishLiveScanCooldownProvider.overrideWithValue(Duration.zero),
            dishCameraDriverProvider.overrideWithValue(
              _ReadyCameraDriver(
                deviceOrientation: DeviceOrientation.landscapeLeft,
                enableStreaming: true,
                onControllerCreated: (ctrl) => activeController = ctrl,
              ),
            ),
            dishRecognizerProvider.overrideWithValue(
              ({
                required category,
                required catalogProducts,
                required captureSequence,
                imagePath,
                imageBytes,
                threshold,
              }) async =>
                  (nextResult, null),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Live frame detects stocked Nasi Putih + out-of-stock Ayam Bakar Madu -> popup Stok Menu Habis appears
        await tester.runAsync(() async {
          activeController!.emitSyntheticFrame(patternVariant: 2);
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        await tester.pumpAndSettle();

        expect(find.text('Stok Menu Habis'), findsOneWidget);
        expect(find.textContaining('Ayam Bakar Madu (stok habis)'), findsOneWidget);
        expect(find.text('Stok Habis'), findsOneWidget);

        // 2. Dismiss modal -> try Proses Pembayaran while out-of-stock item still exists -> blocked with popup!
        await tester.tap(find.text('Tutup'));
        await tester.pumpAndSettle();
        expect(find.text('Stok Menu Habis'), findsNothing);

        await tester.tap(find.text('Proses Pembayaran'));
        await tester.pumpAndSettle();
        expect(find.byType(QrisPaymentScreen), findsNothing);
        expect(find.text('Stok Menu Habis'), findsOneWidget);

        // 3. Lifting tray in live mode auto-dismisses Stok Menu Habis popup
        nextResult = const DishRecognitionResult.unrecognized(unrecognizedCount: 0);
        await tester.runAsync(() async {
          activeController!.emitSyntheticFrame(patternVariant: 0);
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        await tester.pumpAndSettle();
        expect(find.text('Stok Menu Habis'), findsNothing);

        // 4. Re-detect mixed tray, close modal, remove out-of-stock item, then pay cleanly via QRIS
        nextResult = DishRecognitionResult(
          isRecognized: true,
          items: const [
            DishOrderLine(
              product: stockedRice,
              qty: 1,
              fallbackAsset: 'assets/images/dish_satuan_nasi.png',
            ),
            DishOrderLine(
              product: outOfStockChicken,
              qty: 1,
              fallbackAsset: 'assets/images/dish_satuan_ayam.png',
            ),
          ],
          boxes: DishDetectedBox.buildDisplayBoxes(
            lines: const [
              DishOrderLine(
                product: stockedRice,
                qty: 1,
                fallbackAsset: 'assets/images/dish_satuan_nasi.png',
              ),
              DishOrderLine(
                product: outOfStockChicken,
                qty: 1,
                fallbackAsset: 'assets/images/dish_satuan_ayam.png',
              ),
            ],
            category: DishRecognitionCategory.satuan,
          ),
          totalItems: 2,
          grandTotal: 35000,
        );
        await tester.runAsync(() async {
          activeController!.emitSyntheticFrame(patternVariant: 2);
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        await tester.pumpAndSettle();
        expect(find.text('Stok Menu Habis'), findsOneWidget);

        await tester.tap(find.text('Tutup'));
        await tester.pumpAndSettle();

        // Tap remove button (Hapus Item) on the second card (Ayam Bakar Madu)
        await tester.tap(find.byTooltip('Hapus Item').last);
        await tester.pumpAndSettle();
        expect(find.text('Stok Habis'), findsNothing);
        expect(find.text('Rp 10.000'), findsNWidgets(3));

        await tester.tap(find.text('Proses Pembayaran'));
        await tester.pumpAndSettle();
        expect(find.byType(QrisPaymentScreen), findsOneWidget);
        expect(container.read(cartTotalAmountProvider), 10000);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Kiosk Mode auto-restores on startup, skips fetchCatalog and /cancel on QRIS PAID, and returns to DishRecognitionScreen',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final storage = _InMemorySecureStorage({
          'nexsell_kiosk_device_uuid': 'stored-uuid-123',
          'nexsell_kiosk_device_token': 'stored-token-123',
          'nexsell_kiosk_outlet_id': '9',
          'nexsell_kiosk_outlet_name': 'Kato Kiosk Restored',
        });
        final checkoutRepo = _CheckoutSuccessStubPosRepository();

        final container = ProviderContainer(
          overrides: [
            secureStorageProvider.overrideWithValue(storage),
            authRepositoryProvider.overrideWithValue(_StubAuthRepository()),
            posRepositoryProvider.overrideWithValue(checkoutRepo),
            dishRecognitionRepositoryProvider.overrideWithValue(
              _StubDishRecognitionRepository(),
            ),
            dishCameraDriverProvider.overrideWithValue(
              _UnavailableCameraDriver(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const NexSellApp(),
          ),
        );
        await tester.pumpAndSettle();

        // App boots straight into DishRecognitionScreen in Kiosk Mode
        expect(find.byType(DishRecognitionScreen), findsOneWidget);
        expect(find.text('Kato Kiosk Restored'), findsOneWidget);
        expect(find.text('Kembali'), findsNothing);

        await tester.tap(find.text('Menu Satuan'));
        await tester.pumpAndSettle();
        expect(find.byType(DishRecognitionScanScreen), findsOneWidget);

        // Scan -> Proses Pembayaran -> QrisPaymentScreen
        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Proses Pembayaran'));
        await tester.pumpAndSettle();
        expect(find.byType(QrisPaymentScreen), findsOneWidget);

        final catalogCallsBeforePaid = checkoutRepo.getCatalogCallCount;

        // Pelunasan QRIS -> PaymentSuccessScreen tanpa hit /pos/catalog atau /cancel
        await tester.tap(find.byType(QrisCodeDisplay));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(PaymentSuccessScreen), findsOneWidget);
        expect(find.text('Pembayaran Berhasil!'), findsOneWidget);
        expect(find.text('Cetak Struk'), findsOneWidget);
        expect(find.text('Pilih Kategori Menu'), findsOneWidget);
        expect(find.text('Kembali ke Katalog'), findsNothing);
        expect(checkoutRepo.getCatalogCallCount, catalogCallsBeforePaid);
        expect(checkoutRepo.cancelSaleCallCount, 0);

        // Tap Pilih Kategori Menu -> kembali ke DishRecognitionScreen (tetap terkunci di Kiosk)
        await tester.tap(find.text('Pilih Kategori Menu'));
        await tester.pumpAndSettle();
        expect(find.byType(DishRecognitionScreen), findsOneWidget);
        expect(find.text('Menu Paket'), findsOneWidget);
        expect(find.text('Menu Satuan'), findsOneWidget);
        expect(find.text('Kembali'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Camera session disables auto-flash (FlashMode.off) on initialization and keeps flash off when Ambil Gambar is pressed',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        _FakeCameraController? activeController;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              posRepositoryProvider.overrideWithValue(_StubPosRepository()),
              dishRecognitionRepositoryProvider.overrideWithValue(
                _StubDishRecognitionRepository(),
              ),
              dishCameraDriverProvider.overrideWithValue(
                _ReadyCameraDriver(
                  deviceOrientation: DeviceOrientation.landscapeLeft,
                  onControllerCreated: (c) => activeController = c,
                ),
              ),
            ],
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(activeController, isNotNull);
        expect(activeController!.flashModesSet, contains(FlashMode.off));
        expect(activeController!.value.flashMode, FlashMode.off);

        // Simulasikan OS mereset flash kembali ke auto sebelum tombol ditekan
        await activeController!.setFlashMode(FlashMode.auto);
        expect(activeController!.value.flashMode, FlashMode.auto);

        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();

        expect(activeController!.flashModeAtCapture, FlashMode.off);
        expect(activeController!.value.flashMode, FlashMode.off);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Captured view labels left button as Foto Ulang, Gambar Berikutnya preserves first capture in Detail Pesanan with active camera, and Foto Ulang retakes cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              posRepositoryProvider.overrideWithValue(_StubPosRepository()),
              dishRecognitionRepositoryProvider.overrideWithValue(
                _StubDishRecognitionRepository(),
              ),
              dishCameraDriverProvider.overrideWithValue(
                const _ReadyCameraDriver(
                  deviceOrientation: DeviceOrientation.landscapeLeft,
                  enableStreaming: true,
                ),
              ),
            ],
            child: const MaterialApp(
              home: DishRecognitionScanScreen(
                initialCategory: DishRecognitionCategory.satuan,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Live view: Ambil Gambar
        expect(find.text('Ambil Gambar'), findsOneWidget);
        expect(find.text('Foto Ulang'), findsNothing);

        // Capture 1: Nasi Putih (10k) + Semur Daging Sapi (48k) -> 58k
        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();
        expect(find.text('Foto Ulang'), findsOneWidget);
        expect(find.text('Gambar Berikutnya'), findsOneWidget);
        expect(find.text('Rp 58.000'), findsOneWidget);

        // Gambar Berikutnya keeps Capture 1 items in Detail Pesanan & returns to Live camera
        await tester.tap(find.text('Gambar Berikutnya'));
        await tester.pumpAndSettle();
        expect(find.text('Ambil Gambar'), findsOneWidget);
        expect(find.text('Foto Ulang'), findsNothing);
        expect(find.text('Nasi Putih'), findsOneWidget);
        expect(find.text('Semur Daging Sapi'), findsOneWidget);
        expect(find.text('Rp 58.000'), findsOneWidget);

        // Capture 2: Nasi Pilau (13k) + Kari Ayam Manis (38k) -> accumulated 109k
        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();
        expect(find.text('Foto Ulang'), findsOneWidget);
        expect(find.text('Rp 109.000'), findsOneWidget);

        // Foto Ulang cancels Capture 2 only, keeping Capture 1 (58k) intact
        await tester.tap(find.text('Foto Ulang'));
        await tester.pumpAndSettle();
        expect(find.text('Ambil Gambar'), findsOneWidget);
        expect(find.text('Nasi Putih'), findsOneWidget);
        expect(find.text('Nasi Pilau'), findsNothing);
        expect(find.text('Rp 58.000'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _CheckoutSuccessStubPosRepository extends _StubPosRepository {
  int getCatalogCallCount = 0;
  int cancelSaleCallCount = 0;

  @override
  Future<(List<PosProduct>?, AppFailure?)> getCatalog({
    int? categoryId,
    String? search,
    int? outletId,
    int page = 1,
    int perPage = 50,
  }) async {
    getCatalogCallCount += 1;
    return super.getCatalog(
      categoryId: categoryId,
      search: search,
      outletId: outletId,
      page: page,
      perPage: perPage,
    );
  }

  @override
  Future<(bool, String?, AppFailure?)> cancelSale({
    required int saleId,
    String? reason,
  }) async {
    cancelSaleCallCount += 1;
    return super.cancelSale(saleId: saleId, reason: reason);
  }

  @override
  Future<(CheckoutResult?, AppFailure?)> checkout({
    int? saleId,
    required int outletId,
    required String paymentMethod,
    int? cashReceived,
    required List<CartItem> items,
    String receiptFormat = 'A',
    String? idempotencyKey,
  }) async {
    final total = items.fold<int>(0, (sum, i) => sum + i.subtotal);
    return (
      CheckoutResult(
        saleId: saleId ?? 501,
        transactionNo: 'INV-AI-501',
        outletName: 'Kato & Co. Sudirman',
        cashierName: 'Sekarisma Putri',
        status: 'PENDING',
        paymentStatus: 'UNPAID',
        paymentMethod: 'QRIS',
        totalAmount: total,
        paidAmount: 0,
        changeAmount: 0,
        discountAmount: 0,
        taxAmount: 0,
        subtotal: total,
        receiptFormat: receiptFormat,
        createdAt: DateTime.now(),
        items: const [],
      ),
      null,
    );
  }

  @override
  Future<(QrisPaymentInfo?, AppFailure?)> initiateQris({
    required int saleId,
    String? idempotencyKey,
  }) async {
    return (
      const QrisPaymentInfo(
        paymentId: 901,
        saleId: 501,
        amount: 58000,
        status: 'PENDING',
        qrPayload: '00020101021226680016ID.CO.KATOPOS.WWW',
      ),
      null,
    );
  }

  @override
  Future<(QrisPaymentInfo?, AppFailure?)> checkPaymentStatus({
    required int paymentId,
  }) async {
    return (
      QrisPaymentInfo(
        paymentId: paymentId,
        saleId: 501,
        amount: 58000,
        status: 'PENDING',
        qrPayload: '00020101021226680016ID.CO.KATOPOS.WWW',
      ),
      null,
    );
  }
}

class _KioskPingAdapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions options) responder;

  _KioskPingAdapter(this.responder);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      responder(options);

  @override
  void close({bool force = false}) {}
}

class _InMemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> store;

  _InMemorySecureStorage(this.store);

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

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    store.remove(key);
  }
}
