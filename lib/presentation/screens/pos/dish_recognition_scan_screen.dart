import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:pos_apps_umkm/core/router/app_router.dart';
import 'package:pos_apps_umkm/presentation/screens/home/widgets/kato_topbar.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/dish_recognition_screen.dart';

/// Halaman pemindaian kamera AI Dish Recognition Kato POS.
/// Kedua pilihan ("Menu Paket" & "Menu Satuan") diarahkan ke halaman terpadu ini:
/// - Topbar ungu (#5247A1) dengan tombol kembali (<), logo Kato POS, dan badge Online/Offline.
/// - Area kamera di sisi kiri (atau atas di HP portrait) dengan badge mode aktif & tombol "Ambil Gambar".
/// - Panel "Detail Pesanan" di sisi kanan (atau bawah di HP portrait) dengan status deteksi hidangan.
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
    extends ConsumerState<DishRecognitionScanScreen> {
  late DishRecognitionCategory _activeCategory;

  @override
  void initState() {
    super.initState();
    _activeCategory = widget.initialCategory;
  }

  String get _categoryLabel => _activeCategory == DishRecognitionCategory.paket
      ? 'Menu Paket'
      : 'Menu Satuan';

  void _handleBack(BuildContext context) {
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
    });
  }

  void _handleCapturePressed() {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Memindai $_categoryLabel — memproses gambar hidangan...',
          style: const TextStyle(
            fontFamily: 'Open Sans',
            fontWeight: FontWeight.w600,
          ),
        ),
        backgroundColor: const Color(0xFF5247A1),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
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
        : (isShort ? 260.0 : 300.0);

    return Scaffold(
      backgroundColor: const Color(0xFF56595C),
      body: Column(
        children: [
          // 1. Topbar Ungu (#5247A1): Tombol Kembali (<) + LogoText + Status Online
          _buildTopbar(isMobile: isMobile, isShort: isShort),

          // 2. Konten Utama Responsif (Side-by-Side Tablet/Landscape vs Stacked Portrait)
          Expanded(
            child: SafeArea(
              top: false,
              child: useSideBySide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _buildCameraStage(isShort: isShort),
                        ),
                        SizedBox(
                          width: rightPanelWidth,
                          child: _buildDetailPanel(
                            isSideBySide: true,
                            isShort: isShort,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: 56,
                          child: _buildCameraStage(isShort: isShort),
                        ),
                        Expanded(
                          flex: 44,
                          child: _buildDetailPanel(
                            isSideBySide: false,
                            isShort: isShort,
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
          padding: EdgeInsets.symmetric(
            horizontal: isMobile ? 12 : 20,
          ),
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
              // Kiri: Tombol kembali (<) + Logo Kato POS
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    IconButton(
                      onPressed: () => _handleBack(context),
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

              // Kanan: Status Online / Offline Pill
              KatoOnlineStatusPill(isMobile: isMobile),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCameraStage({required bool isShort}) {
    return Container(
      color: const Color(0xFF56595C),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Area Pratinjau Kamera + Tombol "Ambil Gambar"
          LayoutBuilder(
            builder: (context, constraints) {
              final topClearance = isShort ? 42.0 : 56.0;
              final bottomClearance = isShort ? 28.0 : 38.0;
              final horizontalMargin = isShort ? 16.0 : 28.0;

              var boxWidth = (constraints.maxWidth - horizontalMargin * 2)
                  .clamp(160.0, 560.0);
              var boxHeight =
                  (constraints.maxHeight - topClearance - bottomClearance)
                      .clamp(100.0, 400.0);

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
                      // Frame Area Kamera & Tray Hidangan
                      Container(
                        width: boxWidth,
                        height: boxHeight,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.22),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        padding: EdgeInsets.all(boxHeight * 0.06),
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFFFAFAFA),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: const Color(0xFFD1D5DB),
                              width: 1.4,
                            ),
                          ),
                          padding: EdgeInsets.all(boxHeight * 0.08),
                          child: Center(
                            child: _buildPlatePreview(
                              maxDiameter: boxHeight * 0.68,
                            ),
                          ),
                        ),
                      ),

                      // Tombol "Ambil Gambar" menempel tepat di tepi bawah viewfinder
                      Positioned(
                        bottom: isShort ? -18 : -20,
                        child: _buildCaptureButton(isShort: isShort),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          // Badge Mode Aktif di Kanan Atas ("Menu Paket" / "Menu Satuan")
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

  Widget _buildPlatePreview({required double maxDiameter}) {
    final isPaket = _activeCategory == DishRecognitionCategory.paket;

    if (isPaket) {
      return Image.asset(
        'assets/images/dish_menu_paket.png',
        width: maxDiameter,
        height: maxDiameter,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) => Icon(
          Icons.restaurant_rounded,
          size: maxDiameter * 0.45,
          color: const Color(0xFF9CA3AF),
        ),
      );
    }

    final singleDishSize = maxDiameter * 0.72;
    return SizedBox(
      width: maxDiameter,
      height: maxDiameter,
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
                size: maxDiameter * 0.45,
                color: const Color(0xFF9CA3AF),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCaptureButton({required bool isShort}) {
    return ElevatedButton.icon(
      onPressed: _handleCapturePressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF5247A1),
        foregroundColor: Colors.white,
        elevation: 4,
        shadowColor: Colors.black.withValues(alpha: 0.3),
        padding: EdgeInsets.symmetric(
          horizontal: isShort ? 16 : 22,
          vertical: isShort ? 10 : 12,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
      ),
      icon: Icon(
        Icons.photo_camera_outlined,
        size: isShort ? 17 : 19,
        color: Colors.white,
      ),
      label: Text(
        'Ambil Gambar',
        style: TextStyle(
          fontFamily: 'Open Sans',
          fontWeight: FontWeight.w600,
          fontSize: isShort ? 13 : 14,
          color: Colors.white,
        ),
      ),
    );
  }

  Widget _buildDetailPanel({
    required bool isSideBySide,
    required bool isShort,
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
              isShort ? 12 : 18,
              20,
              isShort ? 10 : 14,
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
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: isShort ? 12 : 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SvgPicture.asset(
                      'assets/Icons_SVG/icons_food_scan.svg',
                      width: isShort ? 38 : 48,
                      height: isShort ? 38 : 48,
                      placeholderBuilder: (context) => Icon(
                        Icons.lunch_dining_outlined,
                        size: isShort ? 38 : 48,
                        color: const Color(0xFF565656),
                      ),
                      errorBuilder: (context, error, stackTrace) => Icon(
                        Icons.lunch_dining_outlined,
                        size: isShort ? 38 : 48,
                        color: const Color(0xFF565656),
                      ),
                    ),
                    SizedBox(height: isShort ? 10 : 14),
                    Text(
                      'Belum ada makanan terdeteksi.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'Open Sans',
                        fontWeight: FontWeight.w700,
                        fontSize: isShort ? 14 : 15,
                        color: const Color(0xFF565656),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Posisikan makanan di dalam area kamera. Sistem akan mendeteksi hidangan secara otomatis.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'Open Sans',
                        fontWeight: FontWeight.w400,
                        fontSize: isShort ? 12 : 13,
                        color: const Color(0xFF808080),
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
