import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pos_apps_umkm/core/errors/app_failure.dart';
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

class _UnavailableCameraDriver implements DishCameraDriver {
  @override
  Future<List<CameraDescription>> listCameras() async => const [];

  @override
  CameraController createController(CameraDescription description) {
    throw UnimplementedError();
  }
}

class _FakeCameraController extends CameraController {
  _FakeCameraController({
    required CameraDescription description,
    required DeviceOrientation initialOrientation,
    Size previewSize = const Size(1280, 720),
  })  : _initialOrientation = initialOrientation,
        _simulatedPreviewSize = previewSize,
        super(description, ResolutionPreset.high, enableAudio: false);

  final DeviceOrientation _initialOrientation;
  final Size _simulatedPreviewSize;

  @override
  Future<void> initialize() async {
    value = value.copyWith(
      isInitialized: true,
      previewSize: _simulatedPreviewSize,
      deviceOrientation: _initialOrientation,
    );
  }

  @override
  Widget buildPreview() => const ColoredBox(color: Color(0xFF1F2937));
}

class _ReadyCameraDriver implements DishCameraDriver {
  final DeviceOrientation deviceOrientation;
  final Size previewSize;

  const _ReadyCameraDriver({
    this.deviceOrientation = DeviceOrientation.portraitUp,
    this.previewSize = const Size(1280, 720),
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
          const MaterialApp(home: DishRecognitionScreen()),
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
          const MaterialApp(home: DishRecognitionScreen()),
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
            const MaterialApp(home: DishRecognitionScreen()),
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
          const MaterialApp(home: DishRecognitionScreen()),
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

        // Proses Pembayaran transfers items into cartProvider and opens PaymentScreen
        await tester.tap(find.text('Proses Pembayaran'));
        await tester.pumpAndSettle();
        expect(find.byType(PaymentScreen), findsOneWidget);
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
      'Drawer AI Dish Recognition -> Category -> Scan screen full flow (Tablet & Phone)',
      (WidgetTester tester) async {
        for (final size in [const Size(1280, 800), const Size(390, 844)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          final container = ProviderContainer(
            overrides: [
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

          // Login
          await tester.enterText(
            find.byType(TextFormField).first,
            'kasir@katopos.id',
          );
          await tester.enterText(find.byType(TextFormField).last, 'password');
          await tester.tap(find.text('Masuk'));
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();

          // Open Drawer
          await tester.tap(find.byTooltip('Menu Utama'));
          await tester.pumpAndSettle();

          // Verify AI Dish Recognition exists in Drawer and tap it
          final menuFinder = find.text('AI Dish Recognition');
          expect(menuFinder, findsOneWidget);
          await tester.tap(menuFinder);
          await tester.pumpAndSettle();

          // Verify navigated to DishRecognitionScreen
          expect(find.byType(DishRecognitionScreen), findsOneWidget);
          expect(find.text('Dish Recognition'), findsOneWidget);
          expect(find.text('Pilih Kategori Hidangan'), findsOneWidget);

          // Tap Menu Satuan to open DishRecognitionScanScreen via GoRouter
          await tester.tap(find.text('Menu Satuan'));
          await tester.pumpAndSettle();
          expect(find.byType(DishRecognitionScanScreen), findsOneWidget);
          expect(find.text('Detail Pesanan'), findsOneWidget);
          expect(find.text('Ambil Gambar'), findsOneWidget);

          // Navigate back to DishRecognitionScreen
          await tester.tap(find.byTooltip('Kembali'));
          await tester.pumpAndSettle();
          expect(find.byType(DishRecognitionScanScreen), findsNothing);
          expect(find.byType(DishRecognitionScreen), findsOneWidget);

          // Navigate back to HomeScreen via Kembali button
          await tester.tap(find.text('Kembali'));
          await tester.pumpAndSettle();
          expect(find.byType(DishRecognitionScreen), findsNothing);
          expect(find.text('Kato & Co. Sudirman'), findsOneWidget);

          container.dispose();
        }
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
      },
    );

    test(
      'DishCameraViewportGeometry maintains 1:1 sensor aspect without distortion or excessive zoom',
      () {
        final cases = [
          // Tablet Landscape (16:9 stream in ~1.42 stage)
          (w: 864.0, h: 608.0, ratio: 16 / 9),
          // Tablet Landscape (4:3 stream)
          (w: 864.0, h: 608.0, ratio: 4 / 3),
          // Tablet Portrait (9:16 stream in ~450x1090 stage)
          (w: 450.0, h: 1090.0, ratio: 9 / 16),
          // Phone Portrait (9:16 stream in ~362x330 stage)
          (w: 362.0, h: 330.0, ratio: 9 / 16),
          // Phone Portrait (3:4 stream)
          (w: 362.0, h: 330.0, ratio: 3 / 4),
          // Phone Landscape (16:9 stream)
          (w: 546.0, h: 210.0, ratio: 16 / 9),
        ];

        for (final c in cases) {
          final geo = DishCameraViewportGeometry.compute(
            maxWidth: c.w,
            maxHeight: c.h,
            previewAspectRatio: c.ratio,
          );
          expect(geo.frameSize.width, lessThanOrEqualTo(c.w + 0.01));
          expect(geo.frameSize.height, lessThanOrEqualTo(c.h + 0.01));
          expect(
            (geo.renderSize.width / geo.renderSize.height - c.ratio).abs(),
            lessThan(0.001),
          );
          expect(
            geo.renderSize.width / geo.frameSize.width,
            lessThanOrEqualTo(1.281),
          );
          expect(
            geo.renderSize.height / geo.frameSize.height,
            lessThanOrEqualTo(1.281),
          );
        }
      },
    );

    testWidgets(
      'Live CameraPreview keeps 1:1 natural UI proportions across Tablet Landscape & Phone Portrait even with mismatched sensor orientation',
      (WidgetTester tester) async {
        // 1. Tablet Landscape (1280x800) with accelerometer still reporting portraitUp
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

        final tabletFrame = tester.getSize(
          find.byKey(const ValueKey('live-camera-viewport-frame')),
        );
        final tabletRender = tester.getSize(
          find.byKey(const ValueKey('live-camera-render-surface')),
        );
        expect(tabletRender.width, greaterThan(tabletRender.height));
        expect(
          (tabletRender.width / tabletRender.height - (16 / 9)).abs(),
          lessThan(0.01),
        );
        expect(
          tabletRender.width / tabletFrame.width,
          lessThanOrEqualTo(1.281),
        );
        expect(tester.takeException(), isNull);

        // 2. Phone Portrait (390x844) with accelerometer reporting landscapeLeft
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('ready-phone'),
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

        final phoneFrame = tester.getSize(
          find.byKey(const ValueKey('live-camera-viewport-frame')),
        );
        final phoneRender = tester.getSize(
          find.byKey(const ValueKey('live-camera-render-surface')),
        );
        expect(phoneRender.height, greaterThan(phoneRender.width));
        expect(
          (phoneRender.width / phoneRender.height - (9 / 16)).abs(),
          lessThan(0.01),
        );
        expect(
          phoneRender.height / phoneFrame.height,
          lessThanOrEqualTo(1.281),
        );
        expect(tester.takeException(), isNull);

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

        expect(find.text('Nasi Putih (x2)'), findsOneWidget);
        expect(find.text('Rp 20.000'), findsNWidgets(2));

        await tester.tap(find.text('Proses Pembayaran'));
        await tester.pumpAndSettle();
        expect(find.byType(PaymentScreen), findsOneWidget);
        expect(container.read(cartProvider).single.qty, 2);
        expect(container.read(cartTotalAmountProvider), 20000);
      },
    );
  });
}
