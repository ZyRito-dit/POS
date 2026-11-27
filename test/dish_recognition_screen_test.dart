import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pos_apps_umkm/core/errors/app_failure.dart';
import 'package:pos_apps_umkm/data/repositories/auth_repository_impl.dart';
import 'package:pos_apps_umkm/data/repositories/pos_repository_impl.dart';
import 'package:pos_apps_umkm/domain/entities/auth_entity.dart';
import 'package:pos_apps_umkm/domain/entities/pos_entities.dart';
import 'package:pos_apps_umkm/domain/repositories/auth_repository.dart';
import 'package:pos_apps_umkm/domain/repositories/pos_repository.dart';
import 'package:pos_apps_umkm/main.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/dish_recognition_scan_screen.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/dish_recognition_screen.dart';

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
        expect(find.text('Belum ada makanan terdeteksi.'), findsOneWidget);
        expect(
          find.text(
            'Posisikan makanan di dalam area kamera. Sistem akan mendeteksi hidangan secara otomatis.',
          ),
          findsOneWidget,
        );
        expect(find.text('Ambil Gambar'), findsOneWidget);
        expect(find.text('Online'), findsOneWidget);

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
      },
    );

    testWidgets(
      'DishRecognitionScanScreen Responsive Tests: Tablet Landscape/Portrait, Phone Portrait, Narrow Phone, Phone Landscape',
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
              overrides: [
                posRepositoryProvider.overrideWithValue(_StubPosRepository()),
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
          expect(find.text('Belum ada makanan terdeteksi.'), findsOneWidget);

          final capturePos = tester.getTopLeft(find.text('Ambil Gambar'));
          final detailPos = tester.getTopLeft(find.text('Detail Pesanan'));
          if (c.sideBySide) {
            expect(capturePos.dx, lessThan(detailPos.dx));
          } else {
            expect(capturePos.dy, lessThan(detailPos.dy));
          }
          expect(tester.takeException(), isNull);
        }

        // Verify capture button interaction
        await tester.tap(find.text('Ambil Gambar'));
        await tester.pumpAndSettle();
        expect(
          find.text('Memindai Menu Satuan — memproses gambar hidangan...'),
          findsOneWidget,
        );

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
  });
}
