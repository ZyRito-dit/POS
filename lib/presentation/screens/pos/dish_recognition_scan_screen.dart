import 'dart:io';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:pos_apps_umkm/core/errors/app_failure.dart';
import 'package:pos_apps_umkm/core/router/app_router.dart';
import 'package:pos_apps_umkm/core/services/dish_camera_service.dart';
import 'package:pos_apps_umkm/core/utils/formatters.dart';
import 'package:pos_apps_umkm/data/repositories/dish_recognition_repository_impl.dart';
import 'package:pos_apps_umkm/domain/entities/dish_recognition_models.dart';
import 'package:pos_apps_umkm/domain/entities/pos_entities.dart';
import 'package:pos_apps_umkm/presentation/providers/pos_provider.dart';
import 'package:pos_apps_umkm/presentation/screens/home/widgets/kato_topbar.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/payment_screen.dart';

/// Signature fungsi pengenalan hidangan dari foto hasil tangkapan kamera.
typedef DishRecognizeFn = Future<(DishRecognitionResult?, AppFailure?)> Function({
  required DishRecognitionCategory category,
  required List<PosProduct> catalogProducts,
  required int captureSequence,
  String? imagePath,
  Uint8List? imageBytes,
  double? threshold,
});

/// Provider pengenalan hidangan yang terhubung ke endpoint backend
/// `POST /api/v1/pos/recognize` dan dapat di-override pada pengujian.
final dishRecognizerProvider = Provider<DishRecognizeFn>((ref) {
  final repository = ref.watch(dishRecognitionRepositoryProvider);
  return ({
    required category,
    required catalogProducts,
    required captureSequence,
    imagePath,
    imageBytes,
    threshold,
  }) {
    return repository.recognize(
      imagePath: imagePath,
      imageBytes: imageBytes,
      category: category,
      threshold: threshold,
      catalogProducts: catalogProducts,
    );
  };
});

/// Halaman pemindaian kamera AI Dish Recognition Kato POS.
/// Mendukung kamera bawaan HP, Tablet Android, dan iPad secara langsung,
/// dengan pembeda visual dan deteksi antara mode "Menu Paket" dan "Menu Satuan".
class DishRecognitionScanScreen extends ConsumerStatefulWidget {
  final DishRecognitionCategory initialCategory;

  const DishRecognitionScanScreen({
    super.key,
    this.initialCategory = DishRecognitionCategory.satuan,
  });

  @override
  ConsumerState<DishRecognitionScanScreen> createState() =>
      _DishRecognitionScanScreenState();
}

class _DishRecognitionScanScreenState
    extends ConsumerState<DishRecognitionScanScreen>
    with WidgetsBindingObserver {
  late DishRecognitionCategory _activeCategory;
  late DishCameraSession _cameraSession;
  DishCameraState _cameraState = const DishCameraState.initializing();

  bool _isCapturing = false;
  bool _isCapturedView = false;
  bool _isUnrecognizedVisible = false;
  String? _capturedImagePath;
  String? _annotatedImageUrl;
  int _captureSequence = 0;

  List<DishDetectedBox> _currentBoxes = const [];
  List<DishOrderLine> _lastShotLines = const [];
  final List<DishOrderLine> _orderLines = [];

  @override
  void initState() {
    super.initState();
    _activeCategory = widget.initialCategory;
    _cameraSession = DishCameraSession(driver: ref.read(dishCameraDriverProvider));
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cameraSession.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _cameraSession.pauseOrDisposeForBackground();
      if (mounted && _cameraState.status == DishCameraStatus.ready) {
        setState(() {
          _cameraState = const DishCameraState.initializing();
        });
      }
    } else if (state == AppLifecycleState.resumed && !_isCapturedView) {
      _initCamera();
    }
  }

  Future<void> _initCamera() async {
    if (!mounted) return;
    setState(() {
      _cameraState = const DishCameraState.initializing();
    });
    final nextState = await _cameraSession.initialize();
    if (!mounted) return;
    setState(() {
      _cameraState = nextState;
    });
  }

  String get _categoryLabel => _activeCategory == DishRecognitionCategory.paket
      ? 'Menu Paket'
      : 'Menu Satuan';

  int get _totalOrderAmount =>
      _orderLines.fold<int>(0, (sum, line) => sum + line.subtotal);

  void _handleBackToCategory(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      if (router.canPop()) {
        router.pop();
      } else {
        router.go(AppRoutes.dishRecognition);
      }
      return;
    }
    Navigator.of(context).maybePop();
  }

  void _toggleCategoryMode() {
    setState(() {
      _activeCategory = _activeCategory == DishRecognitionCategory.paket
          ? DishRecognitionCategory.satuan
          : DishRecognitionCategory.paket;
      _isCapturedView = false;
      _isUnrecognizedVisible = false;
      _capturedImagePath = null;
      _annotatedImageUrl = null;
      _currentBoxes = const [];
      _lastShotLines = const [];
    });
    if (_cameraState.controller == null &&
        _cameraState.status != DishCameraStatus.unavailable &&
        _cameraState.status != DishCameraStatus.permissionDenied) {
      _initCamera();
    }
  }

  Future<void> _handleCapturePressed() async {
    if (_isCapturing) return;

    // Jika sedang meninjau hasil foto, tombol "Ambil Gambar" mengulang bidikan saat ini.
    if (_isCapturedView) {
      _retakeCurrentCapture();
      return;
    }

    setState(() => _isCapturing = true);
    try {
      String? photoPath;
      Uint8List? fallbackBytes;
      if (_cameraState.status == DishCameraStatus.ready) {
        final capturedFile = await _cameraSession.takePicture();
        photoPath = capturedFile?.path;
        if (photoPath == null || photoPath.isEmpty) {
          _showErrorSnackBar(
            'Gagal mengambil foto dari kamera. Silakan coba lagi.',
          );
          return;
        }
      } else {
        // Fallback aman untuk desktop / simulator tanpa kamera fisik.
        final fallbackAsset = _activeCategory == DishRecognitionCategory.paket
            ? 'assets/images/dish_menu_paket.png'
            : 'assets/images/dish_satuan_nasi.png';
        try {
          final byteData = await rootBundle.load(fallbackAsset);
          fallbackBytes = byteData.buffer.asUint8List();
        } catch (_) {}
      }

      final catalogProducts = ref.read(posProductsProvider);
      final recognizer = ref.read(dishRecognizerProvider);
      final (result, failure) = await recognizer(
        category: _activeCategory,
        catalogProducts: catalogProducts,
        captureSequence: _captureSequence,
        imagePath: photoPath,
        imageBytes: fallbackBytes,
      );

      if (!mounted) return;

      if (failure != null) {
        _showErrorSnackBar(failure.message);
        return;
      }

      final shotLines = result?.effectiveLines ?? const <DishOrderLine>[];
      if (result == null || !result.isRecognized || shotLines.isEmpty) {
        setState(() {
          _capturedImagePath = photoPath;
          _annotatedImageUrl = result?.annotatedImageUrl;
          _isCapturedView = false;
          _isUnrecognizedVisible = true;
          _currentBoxes = const [];
          _lastShotLines = const [];
        });
        return;
      }

      setState(() {
        _capturedImagePath = photoPath;
        _annotatedImageUrl = result.annotatedImageUrl;
        _isCapturedView = true;
        _isUnrecognizedVisible = false;
        _currentBoxes = result.boxes;
        _lastShotLines = shotLines;
        _captureSequence += 1;
        _mergeShotIntoOrderLines(shotLines);
      });

      if (result.unrecognizedCount > 0) {
        _showInfoSnackBar(
          '${shotLines.length} item dikenali (${result.unrecognizedCount} objek belum dikenali).',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isCapturing = false);
      }
    }
  }

  void _showErrorSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xFFDC2626),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _showInfoSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xFF5247A1),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _mergeShotIntoOrderLines(List<DishOrderLine> shotLines) {
    for (final shot in shotLines) {
      final idx = _orderLines.indexWhere(
        (existing) => existing.product.id == shot.product.id,
      );
      if (idx == -1) {
        _orderLines.add(shot);
      } else {
        final existing = _orderLines[idx];
        _orderLines[idx] = existing.copyWith(qty: existing.qty + shot.qty);
      }
    }
  }

  void _retakeCurrentCapture() {
    setState(() {
      // Batalkan kontribusi bidikan terakhir saat kasir menekan "Ambil Gambar" ulang.
      for (final shot in _lastShotLines) {
        final idx = _orderLines.indexWhere(
          (line) => line.product.id == shot.product.id,
        );
        if (idx != -1) {
          final nextQty = _orderLines[idx].qty - shot.qty;
          if (nextQty <= 0) {
            _orderLines.removeAt(idx);
          } else {
            _orderLines[idx] = _orderLines[idx].copyWith(qty: nextQty);
          }
        }
      }
      _lastShotLines = const [];
      _currentBoxes = const [];
      _capturedImagePath = null;
      _annotatedImageUrl = null;
      _isCapturedView = false;
      _isUnrecognizedVisible = false;
    });
  }

  void _handleNextCapture() {
    // Pertahankan _orderLines yang sudah terdeteksi, lalu buka kamera lagi untuk nampan berikutnya.
    setState(() {
      _isCapturedView = false;
      _isUnrecognizedVisible = false;
      _capturedImagePath = null;
      _annotatedImageUrl = null;
      _currentBoxes = const [];
      _lastShotLines = const [];
    });
  }

  void _dismissUnrecognizedModal() {
    setState(() {
      _isUnrecognizedVisible = false;
      _capturedImagePath = null;
      _annotatedImageUrl = null;
      _currentBoxes = const [];
    });
  }

  void _removeOrderLine(int index) {
    if (index < 0 || index >= _orderLines.length) return;
    setState(() {
      _orderLines.removeAt(index);
    });
  }

  void _proceedToPayment() {
    if (_orderLines.isEmpty) return;

    final cartNotifier = ref.read(cartProvider.notifier);
    cartNotifier.clear();
    for (final line in _orderLines) {
      cartNotifier.setExactQuantity(line.product, line.qty);
    }

    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push(AppRoutes.payment);
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const PaymentScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final isMobile = screenSize.width < 600;
    final isShort = screenSize.height < 520;
    final useSideBySide =
        screenSize.width >= 760 || (isShort && screenSize.width >= 600);
    final rightPanelWidth = screenSize.width >= 1024
        ? 360.0
        : (isShort ? 270.0 : 310.0);

    return Scaffold(
      backgroundColor: const Color(0xFF4F5256),
      body: Column(
        children: [
          _buildTopbar(isMobile: isMobile, isShort: isShort),
          Expanded(
            child: SafeArea(
              top: false,
              child: useSideBySide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _buildCameraStage(
                            isMobile: isMobile,
                            isShort: isShort,
                          ),
                        ),
                        SizedBox(
                          width: rightPanelWidth,
                          child: _buildDetailPanel(
                            isSideBySide: true,
                            isShort: isShort,
                            compactVertical: isShort,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: screenSize.height >= 720 ? 56 : 52,
                          child: _buildCameraStage(
                            isMobile: isMobile,
                            isShort: isShort,
                          ),
                        ),
                        Expanded(
                          flex: screenSize.height >= 720 ? 44 : 48,
                          child: _buildDetailPanel(
                            isSideBySide: false,
                            isShort: isShort,
                            compactVertical: screenSize.height < 760,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopbar({required bool isMobile, required bool isShort}) {
    return Container(
      color: const Color(0xFF5247A1),
      child: SafeArea(
        bottom: false,
        child: Container(
          height: isShort ? 54 : 64,
          padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 20),
          decoration: const BoxDecoration(
            color: Color(0xFF5247A1),
            boxShadow: [
              BoxShadow(
                color: Color(0x1A000000),
                blurRadius: 10,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    IconButton(
                      onPressed: () => _handleBackToCategory(context),
                      tooltip: 'Kembali',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      icon: const Icon(
                        Icons.chevron_left_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Image.asset(
                        'assets/Logo/LogoText.png',
                        height: isShort ? 20 : (isMobile ? 21 : 24),
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) =>
                            const Text(
                          'Kato POS',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Open Sans',
                            fontWeight: FontWeight.w700,
                            fontSize: 18,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              KatoOnlineStatusPill(isMobile: isMobile),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCameraStage({
    required bool isMobile,
    required bool isShort,
  }) {
    return Container(
      color: const Color(0xFF4F5256),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Pratinjau Kamera Bawaan atau Hasil Foto + Bounding Box
          if (_isCapturedView)
            _buildCapturedDetectionStage(
              isMobile: isMobile,
              isShort: isShort,
            )
          else
            _buildLiveCameraStage(
              isMobile: isMobile,
              isShort: isShort,
            ),

          // 2. Overlay "Menu tidak terdeteksi" bila hasil foto tidak cocok katalog
          if (_isUnrecognizedVisible)
            _buildUnrecognizedOverlay(isMobile: isMobile, isShort: isShort),

          // 3. Badge Mode Kategori Aktif di Kanan Atas ("Menu Paket" / "Menu Satuan")
          Positioned(
            top: isShort ? 10 : 16,
            right: isShort ? 12 : 20,
            child: Material(
              color: Colors.white,
              elevation: 3,
              shadowColor: Colors.black.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(100),
              child: InkWell(
                onTap: _toggleCategoryMode,
                borderRadius: BorderRadius.circular(100),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: isShort ? 14 : 18,
                    vertical: isShort ? 6 : 8,
                  ),
                  child: Text(
                    _categoryLabel,
                    style: TextStyle(
                      fontFamily: 'Open Sans',
                      fontWeight: FontWeight.w700,
                      fontSize: isShort ? 12 : 13.5,
                      color: const Color(0xFF5247A1),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveCameraStage({
    required bool isMobile,
    required bool isShort,
  }) {
    final showViewfinder = !_isUnrecognizedVisible &&
        _cameraState.status != DishCameraStatus.permissionDenied &&
        _cameraState.status != DishCameraStatus.error &&
        _cameraState.status != DishCameraStatus.initializing;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Live Camera Preview dalam frame proporsional UI atau Fallback Aman
        Positioned.fill(
          child: _buildCameraFeedSurface(
            isMobile: isMobile,
            isShort: isShort,
            showViewfinder: showViewfinder,
          ),
        ),

        // Tombol "Ambil Gambar" di Bawah Tengah Area Kamera
        if (!_isUnrecognizedVisible &&
            _cameraState.status != DishCameraStatus.permissionDenied)
          Positioned(
            left: 16,
            right: 16,
            bottom: isShort ? 10 : 14,
            child: Center(
              child: _buildCaptureButton(
                isShort: isShort,
                isBusy: _isCapturing,
              ),
            ),
          ),
      ],
    );
  }

  double _resolveCameraPreviewAspectRatio(
    BuildContext context,
    CameraValue value,
  ) {
    final raw = value.aspectRatio;
    final landscapeRatio = raw > 0.1
        ? (raw >= 1.0 ? raw : (1.0 / raw))
        : (4 / 3);

    // Pada Android (CameraX SurfaceTextureRotatedPreview), buffer preview selalu
    // diputar mengikuti orientasi layar UI (display rotation), sementara sensor
    // deviceOrientation (akselerometer) bisa berubah saat perangkat menunduk ke piring.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final isUiLandscape =
          MediaQuery.orientationOf(context) == Orientation.landscape;
      return isUiLandscape ? landscapeRatio : (1.0 / landscapeRatio);
    }

    // Pada iOS/macOS, orientasi buffer mengikuti lockedCaptureOrientation/deviceOrientation.
    final applicable = value.previewPauseOrientation ??
        value.lockedCaptureOrientation ??
        value.deviceOrientation;
    final isCameraLandscape =
        applicable == DeviceOrientation.landscapeLeft ||
        applicable == DeviceOrientation.landscapeRight;
    return isCameraLandscape ? landscapeRatio : (1.0 / landscapeRatio);
  }

  Widget _buildCameraFeedSurface({
    required bool isMobile,
    required bool isShort,
    required bool showViewfinder,
  }) {
    final status = _cameraState.status;
    final controller = _cameraState.controller;

    if (status == DishCameraStatus.ready &&
        controller != null &&
        controller.value.isInitialized) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final horizontalMargin = isShort ? 14.0 : (isMobile ? 14.0 : 26.0);
          final topClearance = isShort ? 42.0 : 54.0;
          final bottomClearance = isShort ? 50.0 : 62.0;
          final maxW = (constraints.maxWidth - horizontalMargin * 2)
              .clamp(120.0, constraints.maxWidth);
          final maxH = (constraints.maxHeight - topClearance - bottomClearance)
              .clamp(90.0, constraints.maxHeight);

          return Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalMargin,
              topClearance,
              horizontalMargin,
              bottomClearance,
            ),
            child: Center(
              child: ValueListenableBuilder<CameraValue>(
                valueListenable: controller,
                builder: (context, value, _) {
                  final previewAspect = _resolveCameraPreviewAspectRatio(
                    context,
                    value,
                  );
                  final geometry = DishCameraViewportGeometry.compute(
                    maxWidth: maxW,
                    maxHeight: maxH,
                    previewAspectRatio: previewAspect,
                  );

                  return Container(
                    key: const ValueKey('live-camera-viewport-frame'),
                    width: geometry.frameSize.width,
                    height: geometry.frameSize.height,
                    decoration: BoxDecoration(
                      color: const Color(0xFF2B2D30),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.45),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.25),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRect(
                          child: OverflowBox(
                            alignment: Alignment.center,
                            minWidth: geometry.renderSize.width,
                            maxWidth: geometry.renderSize.width,
                            minHeight: geometry.renderSize.height,
                            maxHeight: geometry.renderSize.height,
                            child: SizedBox(
                              key: const ValueKey('live-camera-render-surface'),
                              width: geometry.renderSize.width,
                              height: geometry.renderSize.height,
                              child: CameraPreview(controller),
                            ),
                          ),
                        ),
                        if (showViewfinder)
                          IgnorePointer(
                            child: Padding(
                              padding: EdgeInsets.all(isShort ? 12 : 18),
                              child: CustomPaint(
                                painter: _ViewfinderCornerPainter(
                                  color: Colors.white.withValues(alpha: 0.72),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          );
        },
      );
    }

    if (status == DishCameraStatus.initializing) {
      return const Center(
        child: CircularProgressIndicator(
          color: Colors.white,
          strokeWidth: 2.5,
        ),
      );
    }

    if (status == DishCameraStatus.permissionDenied ||
        status == DishCameraStatus.error) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    status == DishCameraStatus.permissionDenied
                        ? Icons.no_photography_outlined
                        : Icons.videocam_off_outlined,
                    size: 40,
                    color: const Color(0xFF5247A1),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    status == DishCameraStatus.permissionDenied
                        ? 'Izin Kamera Diperlukan'
                        : 'Kamera Tidak Dapat Dibuka',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: 'Open Sans',
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: Color(0xFF1E1E1E),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _cameraState.errorMessage ??
                        'Pastikan kamera perangkat tersedia dan diizinkan untuk aplikasi Kato POS.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: 'Open Sans',
                      fontSize: 12.5,
                      color: Color(0xFF4B5563),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton(
                    onPressed: _initCamera,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF5247A1),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: const Text(
                      'Coba Aktifkan Kamera',
                      style: TextStyle(
                        fontFamily: 'Open Sans',
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Fallback aman untuk desktop / environment tanpa sensor kamera fisik.
    return LayoutBuilder(
      builder: (context, constraints) {
        final topPad = isShort ? 42.0 : 54.0;
        final bottomPad = isShort ? 50.0 : 64.0;
        final maxH = (constraints.maxHeight - topPad - bottomPad)
            .clamp(90.0, 380.0);
        final maxW = (constraints.maxWidth - (isMobile ? 28.0 : 48.0))
            .clamp(160.0, 540.0);
        final fallbackGeometry = DishCameraViewportGeometry.compute(
          maxWidth: maxW,
          maxHeight: maxH,
          previewAspectRatio: 4 / 3,
        );

        return Padding(
          padding: EdgeInsets.only(top: topPad, bottom: bottomPad),
          child: Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: fallbackGeometry.frameSize.width,
                  height: fallbackGeometry.frameSize.height,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.7),
                      width: 1.5,
                    ),
                  ),
                  padding: EdgeInsets.all(
                    fallbackGeometry.frameSize.height * 0.08,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFFAFAFA),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFD1D5DB)),
                    ),
                    padding: EdgeInsets.all(
                      fallbackGeometry.frameSize.height * 0.08,
                    ),
                    child: Center(
                      child: _buildFallbackDishArtwork(
                        maxSize: fallbackGeometry.frameSize.height * 0.64,
                      ),
                    ),
                  ),
                ),
                if (showViewfinder)
                  IgnorePointer(
                    child: SizedBox(
                      width: fallbackGeometry.frameSize.width,
                      height: fallbackGeometry.frameSize.height,
                      child: Padding(
                        padding: EdgeInsets.all(isShort ? 12 : 18),
                        child: CustomPaint(
                          painter: _ViewfinderCornerPainter(
                            color: Colors.black.withValues(alpha: 0.25),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCapturedDetectionStage({
    required bool isMobile,
    required bool isShort,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final topClearance = isShort ? 42.0 : 56.0;
        final bottomClearance = isShort ? 32.0 : 44.0;
        final horizontalMargin = isShort ? 14.0 : (isMobile ? 16.0 : 28.0);

        var boxWidth = (constraints.maxWidth - horizontalMargin * 2)
            .clamp(160.0, 560.0);
        var boxHeight =
            (constraints.maxHeight - topClearance - bottomClearance)
                .clamp(100.0, 410.0);

        if (boxWidth / boxHeight > 1.55) {
          boxWidth = boxHeight * 1.48;
        } else if (boxHeight / boxWidth > 1.05) {
          boxHeight = boxWidth * 0.85;
        }

        return Padding(
          padding: EdgeInsets.only(
            top: topClearance,
            bottom: bottomClearance,
            left: horizontalMargin,
            right: horizontalMargin,
          ),
          child: Center(
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                // Foto Hasil Tangkapan + Overlay Bounding Boxes Menu Paket / Satuan
                SizedBox(
                  width: boxWidth,
                  height: boxHeight,
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(6),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.25),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _buildCapturedPhotoBackground(
                          boxWidth: boxWidth,
                          boxHeight: boxHeight,
                        ),
                        for (final box in _currentBoxes)
                          _buildBoundingBoxOverlay(
                            box: box,
                            canvasWidth: boxWidth,
                            canvasHeight: boxHeight,
                            isCompact: isShort || isMobile,
                          ),
                      ],
                    ),
                  ),
                ),

                // Dua Tombol Aksi di Tepi Bawah Frame ("Ambil Gambar" & "Gambar Berikutnya ->")
                Positioned(
                  bottom: isShort ? -18 : -22,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth - 16,
                    ),
                    child: Wrap(
                      spacing: isShort ? 8 : 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        _buildCaptureButton(
                          isShort: isShort || isMobile,
                          isBusy: _isCapturing,
                        ),
                        _buildNextCaptureButton(isShort: isShort || isMobile),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCapturedPhotoBackground({
    required double boxWidth,
    required double boxHeight,
  }) {
    final annotatedUrl = _annotatedImageUrl;
    if (annotatedUrl != null && annotatedUrl.isNotEmpty) {
      return Container(
        color: const Color(0xFF1F2937),
        child: Image.network(
          annotatedUrl,
          fit: BoxFit.contain,
          loadingBuilder: (context, child, loadingProgress) {
            if (loadingProgress == null) return child;
            return Stack(
              fit: StackFit.expand,
              children: [
                _buildLocalOrFallbackPhoto(boxHeight: boxHeight),
                const Center(
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2.5,
                  ),
                ),
              ],
            );
          },
          errorBuilder: (context, error, stackTrace) =>
              _buildLocalOrFallbackPhoto(boxHeight: boxHeight),
        ),
      );
    }
    return _buildLocalOrFallbackPhoto(boxHeight: boxHeight);
  }

  Widget _buildLocalOrFallbackPhoto({required double boxHeight}) {
    final path = _capturedImagePath;
    if (path != null && path.isNotEmpty) {
      return Image.file(
        File(path),
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => _buildTrayFallbackCanvas(
          boxHeight: boxHeight,
        ),
      );
    }
    return _buildTrayFallbackCanvas(boxHeight: boxHeight);
  }

  Widget _buildTrayFallbackCanvas({required double boxHeight}) {
    return Container(
      color: const Color(0xFFF3F4F6),
      padding: EdgeInsets.all(boxHeight * 0.06),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFFAFAFA),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFD1D5DB), width: 1.4),
        ),
        padding: EdgeInsets.all(boxHeight * 0.08),
        child: Center(
          child: _buildFallbackDishArtwork(maxSize: boxHeight * 0.68),
        ),
      ),
    );
  }

  Widget _buildFallbackDishArtwork({required double maxSize}) {
    if (_activeCategory == DishRecognitionCategory.paket) {
      return Image.asset(
        'assets/images/dish_menu_paket.png',
        width: maxSize,
        height: maxSize,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) => Icon(
          Icons.restaurant_rounded,
          size: maxSize * 0.45,
          color: const Color(0xFF9CA3AF),
        ),
      );
    }

    final singleDishSize = maxSize * 0.68;
    return SizedBox(
      width: maxSize,
      height: maxSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            right: 0,
            bottom: 0,
            child: Image.asset(
              'assets/images/dish_satuan_ayam.png',
              width: singleDishSize,
              height: singleDishSize,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) =>
                  const SizedBox.shrink(),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            child: Image.asset(
              'assets/images/dish_satuan_nasi.png',
              width: singleDishSize,
              height: singleDishSize,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => Icon(
                Icons.rice_bowl_rounded,
                size: maxSize * 0.45,
                color: const Color(0xFF9CA3AF),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBoundingBoxOverlay({
    required DishDetectedBox box,
    required double canvasWidth,
    required double canvasHeight,
    required bool isCompact,
  }) {
    final left = box.normalizedRect.left * canvasWidth;
    final top = box.normalizedRect.top * canvasHeight;
    final width = (box.normalizedRect.width * canvasWidth).clamp(90.0, canvasWidth);
    final height = (box.normalizedRect.height * canvasHeight).clamp(50.0, canvasHeight);
    final priceText = AppFormatters.formatRupiah(box.price);

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: const Color(0xFF5247A1),
            width: 1.8,
          ),
        ),
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            width: double.infinity,
            color: const Color(0xFF5247A1),
            padding: EdgeInsets.symmetric(
              horizontal: isCompact ? 5 : 8,
              vertical: isCompact ? 3 : 4,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    box.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Open Sans',
                      fontWeight: FontWeight.w600,
                      fontSize: isCompact ? 9.5 : 11,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  priceText,
                  style: TextStyle(
                    fontFamily: 'Open Sans',
                    fontWeight: FontWeight.w700,
                    fontSize: isCompact ? 9.5 : 11,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUnrecognizedOverlay({
    required bool isMobile,
    required bool isShort,
  }) {
    return Container(
      color: Colors.black.withValues(alpha: 0.45),
      padding: EdgeInsets.all(isShort ? 14 : 24),
      child: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: isMobile ? 20 : 28,
                vertical: isShort ? 18 : 26,
              ),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  Positioned(
                    top: -6,
                    right: -6,
                    child: IconButton(
                      onPressed: _dismissUnrecognizedModal,
                      tooltip: 'Tutup Peringatan',
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: Color(0xFF9CA3AF),
                      ),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: isShort ? 44 : 58,
                        color: const Color(0xFF5247A1),
                      ),
                      SizedBox(height: isShort ? 10 : 14),
                      Text(
                        'Menu tidak terdeteksi',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Open Sans',
                          fontWeight: FontWeight.w700,
                          fontSize: isMobile ? 16 : 18,
                          color: const Color(0xFF1E1E1E),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Makanan berhasil terdeteksi, namun tidak sesuai dengan menu yang tersedia. Silakan periksa kembali.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Open Sans',
                          fontWeight: FontWeight.w400,
                          fontSize: isMobile ? 12.5 : 13,
                          color: const Color(0xFF4B5563),
                          height: 1.45,
                        ),
                      ),
                      SizedBox(height: isShort ? 14 : 20),
                      ElevatedButton(
                        onPressed: () => _handleBackToCategory(context),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF5247A1),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: const Text(
                          'Pilih ulang kategori',
                          style: TextStyle(
                            fontFamily: 'Open Sans',
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCaptureButton({required bool isShort, required bool isBusy}) {
    return ElevatedButton.icon(
      onPressed: isBusy ? null : _handleCapturePressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF5247A1),
        disabledBackgroundColor: const Color(0xFF5247A1).withValues(alpha: 0.7),
        foregroundColor: Colors.white,
        elevation: 4,
        shadowColor: Colors.black.withValues(alpha: 0.3),
        padding: EdgeInsets.symmetric(
          horizontal: isShort ? 14 : 20,
          vertical: isShort ? 9 : 11,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
      ),
      icon: isBusy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : Icon(
              Icons.photo_camera_outlined,
              size: isShort ? 16 : 18,
              color: Colors.white,
            ),
      label: Text(
        'Ambil Gambar',
        style: TextStyle(
          fontFamily: 'Open Sans',
          fontWeight: FontWeight.w600,
          fontSize: isShort ? 12.5 : 13.5,
          color: Colors.white,
        ),
      ),
    );
  }

  Widget _buildNextCaptureButton({required bool isShort}) {
    return ElevatedButton(
      onPressed: _handleNextCapture,
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF1E1E1E),
        elevation: 4,
        shadowColor: Colors.black.withValues(alpha: 0.22),
        padding: EdgeInsets.symmetric(
          horizontal: isShort ? 14 : 18,
          vertical: isShort ? 9 : 11,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Gambar Berikutnya',
            style: TextStyle(
              fontFamily: 'Open Sans',
              fontWeight: FontWeight.w600,
              fontSize: isShort ? 12.5 : 13.5,
              color: const Color(0xFF1E1E1E),
            ),
          ),
          const SizedBox(width: 6),
          Icon(
            Icons.arrow_forward_rounded,
            size: isShort ? 16 : 18,
            color: const Color(0xFF1E1E1E),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailPanel({
    required bool isSideBySide,
    required bool isShort,
    required bool compactVertical,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(
          left: isSideBySide
              ? const BorderSide(color: Color(0xFFF0F0F0), width: 1)
              : BorderSide.none,
          top: isSideBySide
              ? BorderSide.none
              : const BorderSide(color: Color(0xFFE5E7EB), width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              compactVertical ? 10 : 18,
              20,
              compactVertical ? 8 : 14,
            ),
            child: const Text(
              'Detail Pesanan',
              style: TextStyle(
                fontFamily: 'Open Sans',
                fontWeight: FontWeight.w700,
                fontSize: 16,
                color: Color(0xFF1E1E1E),
                letterSpacing: 0,
              ),
            ),
          ),
          const Divider(height: 1, thickness: 1, color: Color(0xFFF3F4F6)),
          if (_orderLines.isEmpty)
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: compactVertical ? 12 : 24,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SvgPicture.asset(
                        'assets/Icons_SVG/icons_food_scan.svg',
                        width: isShort ? 36 : 46,
                        height: isShort ? 36 : 46,
                        placeholderBuilder: (context) => Icon(
                          Icons.lunch_dining_outlined,
                          size: isShort ? 36 : 46,
                          color: const Color(0xFF565656),
                        ),
                        errorBuilder: (context, error, stackTrace) => Icon(
                          Icons.lunch_dining_outlined,
                          size: isShort ? 36 : 46,
                          color: const Color(0xFF565656),
                        ),
                      ),
                      SizedBox(height: isShort ? 10 : 14),
                      Text(
                        'Belum ada menu terdeteksi.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Open Sans',
                          fontWeight: FontWeight.w700,
                          fontSize: isShort ? 13.5 : 15,
                          color: const Color(0xFF565656),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Posisikan makanan Anda tepat dibawah kamera, sistem akan mendeteksi menu yang diambil.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Open Sans',
                          fontWeight: FontWeight.w400,
                          fontSize: isShort ? 11.5 : 12.5,
                          color: const Color(0xFF808080),
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            Expanded(
              child: ListView.separated(
                padding: EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: compactVertical ? 10 : 14,
                ),
                itemCount: _orderLines.length,
                separatorBuilder: (_, _) =>
                    SizedBox(height: compactVertical ? 8 : 10),
                itemBuilder: (context, index) {
                  return _buildOrderLineCard(
                    line: _orderLines[index],
                    compact: compactVertical,
                    onRemove: () => _removeOrderLine(index),
                  );
                },
              ),
            ),
            _buildDetailFooter(compact: compactVertical),
          ],
        ],
      ),
    );
  }

  Widget _buildOrderLineCard({
    required DishOrderLine line,
    required bool compact,
    required VoidCallback onRemove,
  }) {
    final thumbSize = compact ? 38.0 : 44.0;
    final imageUrl = line.product.imageUrl.trim();
    final title = line.qty > 1
        ? '${line.product.name} (x${line.qty})'
        : line.product.name;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: compact ? 8 : 10,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(thumbSize / 2),
            child: Container(
              width: thumbSize,
              height: thumbSize,
              color: const Color(0xFFF3F4F6),
              child: imageUrl.isNotEmpty
                  ? Image.network(
                      imageUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => Image.asset(
                        line.fallbackAsset,
                        fit: BoxFit.contain,
                      ),
                    )
                  : Image.asset(
                      line.fallbackAsset,
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) => const Icon(
                        Icons.fastfood_rounded,
                        size: 20,
                        color: Color(0xFF5247A1),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Open Sans',
                    fontWeight: FontWeight.w700,
                    fontSize: compact ? 13 : 14,
                    color: const Color(0xFF1E1E1E),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  AppFormatters.formatRupiah(line.subtotal),
                  style: TextStyle(
                    fontFamily: 'Open Sans',
                    fontWeight: FontWeight.w400,
                    fontSize: compact ? 12 : 13,
                    color: const Color(0xFF4B5563),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onRemove,
            tooltip: 'Hapus Item',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: const Icon(
              Icons.close_rounded,
              size: 16,
              color: Color(0xFF9CA3AF),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailFooter({required bool compact}) {
    final btnHeight = compact ? 38.0 : 44.0;
    return Container(
      padding: EdgeInsets.fromLTRB(
        16,
        compact ? 8 : 12,
        16,
        compact ? 10 : 16,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          top: BorderSide(color: Color(0xFFF3F4F6), width: 1),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: 14,
              vertical: compact ? 8 : 12,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Total',
                  style: TextStyle(
                    fontFamily: 'Open Sans',
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: Color(0xFF1E1E1E),
                  ),
                ),
                Text(
                  AppFormatters.formatRupiah(_totalOrderAmount),
                  style: const TextStyle(
                    fontFamily: 'Open Sans',
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: Color(0xFF1E1E1E),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: compact ? 8 : 14),
          SizedBox(
            height: btnHeight,
            child: OutlinedButton(
              onPressed: () => _handleBackToCategory(context),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF5247A1),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                side: const BorderSide(color: Color(0xFF5247A1), width: 1.2),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text(
                'Pilih ulang kategori',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Open Sans',
                  fontWeight: FontWeight.w600,
                  fontSize: compact ? 12.5 : 13.0,
                  color: const Color(0xFF5247A1),
                ),
              ),
            ),
          ),
          SizedBox(height: compact ? 6 : 10),
          SizedBox(
            height: btnHeight,
            child: ElevatedButton(
              onPressed: _proceedToPayment,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF5247A1),
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      'Proses Pembayaran',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Open Sans',
                        fontWeight: FontWeight.w600,
                        fontSize: compact ? 12.5 : 13.0,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: Colors.white,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Menghitung dimensi bingkai UI [frameSize] dan ukuran render kamera asli
/// [renderSize] agar pratinjau kamera selalu proporsional 1:1 (tanpa melar/
/// menyempit ekstrem), menyatu rapi dengan frame UI, dan membatasi pemotongan
/// tepi maksimal `maxCropFactor` pada layar dengan rasio berbeda.
class DishCameraViewportGeometry {
  final Size frameSize;
  final Size renderSize;

  const DishCameraViewportGeometry({
    required this.frameSize,
    required this.renderSize,
  });

  static DishCameraViewportGeometry compute({
    required double maxWidth,
    required double maxHeight,
    required double previewAspectRatio,
    double maxCropFactor = 1.28,
  }) {
    final safeMaxW = maxWidth.clamp(120.0, 4000.0);
    final safeMaxH = maxHeight.clamp(90.0, 4000.0);
    final aspect = previewAspectRatio > 0.1 ? previewAspectRatio : (4 / 3);

    late final double containW;
    late final double containH;
    if (safeMaxW / safeMaxH > aspect) {
      containH = safeMaxH;
      containW = containH * aspect;
    } else {
      containW = safeMaxW;
      containH = containW / aspect;
    }

    var frameW = containW;
    var frameH = containH;
    if (containW < safeMaxW) {
      frameW = math.min(safeMaxW, containW * maxCropFactor);
    } else if (containH < safeMaxH * 0.85 && containH < containW * 1.15) {
      frameH = math.min(safeMaxH, containH * maxCropFactor);
    }

    final double renderW;
    final double renderH;
    if (frameW / aspect >= frameH) {
      renderW = frameW;
      renderH = frameW / aspect;
    } else {
      renderH = frameH;
      renderW = frameH * aspect;
    }

    return DishCameraViewportGeometry(
      frameSize: Size(frameW, frameH),
      renderSize: Size(renderW, renderH),
    );
  }
}

class _ViewfinderCornerPainter extends CustomPainter {
  final Color color;

  const _ViewfinderCornerPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 2.5;
    const cornerLen = 22.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(0, cornerLen)
        ..lineTo(0, 0)
        ..lineTo(cornerLen, 0),
      paint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(size.width - cornerLen, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width, cornerLen),
      paint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(0, size.height - cornerLen)
        ..lineTo(0, size.height)
        ..lineTo(cornerLen, size.height),
      paint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(size.width - cornerLen, size.height)
        ..lineTo(size.width, size.height)
        ..lineTo(size.width, size.height - cornerLen),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _ViewfinderCornerPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}
