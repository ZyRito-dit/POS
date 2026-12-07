import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pos_apps_umkm/core/router/app_router.dart';
import 'package:pos_apps_umkm/domain/entities/dish_recognition_models.dart';
import 'package:pos_apps_umkm/presentation/providers/auth_provider.dart';
import 'package:pos_apps_umkm/presentation/providers/kiosk_provider.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/dish_recognition_scan_screen.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/widgets/payment_background_scaffold.dart';

export 'package:pos_apps_umkm/domain/entities/dish_recognition_models.dart'
    show DishRecognitionCategory;

/// Halaman awal AI Dish Recognition Kato POS.
/// Menampilkan pilihan kategori hidangan (Menu Paket dan Menu Satuan)
/// dengan latar kurva ungu identik dengan halaman Login serta tata letak
/// responsif untuk Tablet (side-by-side) dan Smartphone HP (vertikal/kompak).
class DishRecognitionScreen extends ConsumerStatefulWidget {
  const DishRecognitionScreen({super.key});

  @override
  ConsumerState<DishRecognitionScreen> createState() =>
      _DishRecognitionScreenState();
}

class _DishRecognitionScreenState extends ConsumerState<DishRecognitionScreen> {
  DishRecognitionCategory? _selectedCategory;
  int _logoTapCount = 0;
  DateTime? _lastLogoTapAt;

  void _handleBack(BuildContext context) {
    if (ref.read(isKioskModeProvider)) return;
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      if (router.canPop()) {
        router.pop();
      } else {
        final hasSession = ref.read(isAuthenticatedSessionProvider);
        router.go(hasSession ? AppRoutes.home : AppRoutes.login);
      }
      return;
    }
    Navigator.of(context).maybePop();
  }

  void _handleLogoTap() {
    if (!ref.read(isKioskModeProvider)) return;
    final now = DateTime.now();
    if (_lastLogoTapAt == null ||
        now.difference(_lastLogoTapAt!) > const Duration(seconds: 2)) {
      _logoTapCount = 1;
    } else {
      _logoTapCount += 1;
    }
    _lastLogoTapAt = now;
    if (_logoTapCount >= 5) {
      _logoTapCount = 0;
      _lastLogoTapAt = null;
      _showExitKioskDialog();
    }
  }

  Future<void> _showExitKioskDialog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text(
          'Keluar dari Mode Kiosk?',
          style: TextStyle(
            fontFamily: 'Open Sans',
            fontWeight: FontWeight.w700,
            fontSize: 17,
          ),
        ),
        content: const Text(
          'Anda akan keluar dari tampilan Kiosk dan kembali ke halaman Login / Setup Perangkat.',
          style: TextStyle(fontFamily: 'Open Sans', fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            child: const Text('Keluar ke Login'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await ref.read(kioskSetupServiceProvider).exitKioskMode();
      if (!mounted) return;
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        router.go(AppRoutes.login);
      } else {
        Navigator.of(context).maybePop();
      }
    }
  }

  void _handleCategoryTap(DishRecognitionCategory category) {
    setState(() => _selectedCategory = category);
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      final modeParam =
          category == DishRecognitionCategory.paket ? 'paket' : 'satuan';
      router.push(
        '${AppRoutes.dishRecognitionScan}?mode=$modeParam',
        extra: category,
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DishRecognitionScanScreen(initialCategory: category),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final isMobile = screenSize.width < 600;
    final isTablet = screenSize.width >= 600 && screenSize.width < 1024;
    final isShort = screenSize.height < 520;
    final outerHorizontalInset =
        (isMobile ? 32.0 : 48.0) + MediaQuery.paddingOf(context).horizontal;
    final availableWidth =
        (screenSize.width - outerHorizontalInset).clamp(240.0, 2000.0);

    final headerToMenuGap = isShort
        ? 28.0
        : (isMobile
            ? (screenSize.height * 0.09).clamp(56.0, 96.0)
            : (screenSize.height * 0.15).clamp(100.0, 150.0));

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack(context);
      },
      child: PaymentBackgroundScaffold(
        fillViewport: true,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // 1. Tombol Kembali Kiri Atas (aman dari tabrakan & mendukung iOS/Tablet)
          _buildTopNavigationBar(isShort: isShort),

          SizedBox(height: isShort ? 8 : (isMobile ? 16 : 20)),

          // 2. Header Brand LogoText & Judul Halaman di bagian atas
          _buildBrandLogoHeader(
            isMobile: isMobile,
            isTablet: isTablet,
            isShort: isShort,
          ),

          SizedBox(height: headerToMenuGap),

          // 3. Judul Pilihan Kategori & Kartu Menu Paket / Satuan
          Text(
            'Pilih Kategori Hidangan',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Open Sans',
              fontWeight: FontWeight.w700,
              fontSize: isShort ? 17 : (isMobile ? 18 : 22),
              color: Colors.white,
              letterSpacing: 0,
            ),
          ),
          SizedBox(height: isShort ? 14 : (isMobile ? 20 : 28)),
          _buildCategoryCards(
            availableWidth: availableWidth,
            isMobile: isMobile,
            isShort: isShort,
          ),
          SizedBox(height: isShort ? 16 : 32),
        ],
      ),
    ),
    );
  }

  Widget _buildTopNavigationBar({required bool isShort}) {
    final isKiosk = ref.watch(isKioskModeProvider);
    if (isKiosk) {
      final outletName = ref.watch(kioskConfigProvider)?.outletName;
      return Align(
        alignment: Alignment.centerRight,
        child: (outletName != null && outletName.isNotEmpty)
            ? Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isShort ? 10 : 14,
                  vertical: isShort ? 5 : 7,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Text(
                  outletName,
                  style: const TextStyle(
                    fontFamily: 'Open Sans',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              )
            : const SizedBox(height: 36),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Material(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => _handleBack(context),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: isShort ? 10 : 14,
              vertical: isShort ? 6 : 8,
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.arrow_back_rounded,
                  color: Colors.white,
                  size: 18,
                ),
                SizedBox(width: 6),
                Text(
                  'Kembali',
                  style: TextStyle(
                    fontFamily: 'Open Sans',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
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

  Widget _buildBrandLogoHeader({
    required bool isMobile,
    required bool isTablet,
    required bool isShort,
  }) {
    final logoHeight = isShort ? 22.0 : (isMobile ? 24.0 : 30.0);
    final titleFontSize = isShort
        ? 26.0
        : (isMobile ? 28.0 : (isTablet ? 34.0 : 38.0));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        GestureDetector(
          key: const ValueKey('kiosk-exit-logo-trigger'),
          behavior: HitTestBehavior.opaque,
          onTap: _handleLogoTap,
          child: Image.asset(
            'assets/Logo/LogoText.png',
            height: logoHeight,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) => Icon(
              Icons.storefront_rounded,
              color: Colors.white,
              size: logoHeight,
            ),
          ),
        ),
        SizedBox(height: isShort ? 6 : 10),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            'Dish Recognition',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Open Sans',
              fontWeight: FontWeight.w700,
              fontSize: titleFontSize,
              color: Colors.white,
              height: 1.15,
              letterSpacing: 0,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryCards({
    required double availableWidth,
    required bool isMobile,
    required bool isShort,
  }) {
    final useSideBySide = availableWidth >= 640;

    if (useSideBySide) {
      final gap = availableWidth >= 900 ? 28.0 : 18.0;
      final cardWidth = ((availableWidth - gap) / 2).clamp(280.0, 390.0);

      return IntrinsicHeight(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: cardWidth,
              child: _DishCategoryCard(
                title: 'Menu Paket',
                description:
                    'Kenali beberapa komponen hidangan dalam satu paket makanan.',
                visual: _buildPaketVisual(isCompact: false),
                isSelected:
                    _selectedCategory == DishRecognitionCategory.paket,
                isCompact: isShort,
                onTap: () =>
                    _handleCategoryTap(DishRecognitionCategory.paket),
              ),
            ),
            SizedBox(width: gap),
            SizedBox(
              width: cardWidth,
              child: _DishCategoryCard(
                title: 'Menu Satuan',
                description:
                    'Kenali hidangan atau item makanan secara terpisah',
                visual: _buildSatuanVisual(isCompact: false),
                isSelected:
                    _selectedCategory == DishRecognitionCategory.satuan,
                isCompact: isShort,
                onTap: () =>
                    _handleCategoryTap(DishRecognitionCategory.satuan),
              ),
            ),
          ],
        ),
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DishCategoryCard(
            title: 'Menu Paket',
            description:
                'Kenali beberapa komponen hidangan dalam satu paket makanan.',
            visual: _buildPaketVisual(isCompact: isMobile),
            isSelected: _selectedCategory == DishRecognitionCategory.paket,
            isCompact: isMobile,
            onTap: () => _handleCategoryTap(DishRecognitionCategory.paket),
          ),
          const SizedBox(height: 16),
          _DishCategoryCard(
            title: 'Menu Satuan',
            description: 'Kenali hidangan atau item makanan secara terpisah',
            visual: _buildSatuanVisual(isCompact: isMobile),
            isSelected: _selectedCategory == DishRecognitionCategory.satuan,
            isCompact: isMobile,
            onTap: () => _handleCategoryTap(DishRecognitionCategory.satuan),
          ),
        ],
      ),
    );
  }

  Widget _buildPaketVisual({required bool isCompact}) {
    final size = isCompact ? 86.0 : 104.0;
    return SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        'assets/images/dish_menu_paket.png',
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) => _FallbackDishIcon(
          size: size,
          icon: Icons.bento_rounded,
        ),
      ),
    );
  }

  Widget _buildSatuanVisual({required bool isCompact}) {
    final size = isCompact ? 86.0 : 104.0;
    final subDishSize = size * 0.62;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: 0,
            bottom: 2,
            child: Image.asset(
              'assets/images/dish_satuan_nasi.png',
              width: subDishSize,
              height: subDishSize,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) =>
                  const SizedBox.shrink(),
            ),
          ),
          Positioned(
            left: 0,
            top: 2,
            child: Image.asset(
              'assets/images/dish_satuan_ayam.png',
              width: subDishSize * 1.05,
              height: subDishSize * 1.05,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => _FallbackDishIcon(
                size: size,
                icon: Icons.rice_bowl_rounded,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DishCategoryCard extends StatelessWidget {
  final String title;
  final String description;
  final Widget visual;
  final bool isSelected;
  final bool isCompact;
  final VoidCallback onTap;

  const _DishCategoryCard({
    required this.title,
    required this.description,
    required this.visual,
    required this.isSelected,
    required this.isCompact,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isSelected
              ? const Color(0xFF3E3580)
              : const Color(0xFFE5E7EB),
          width: isSelected ? 2.0 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: isSelected
                ? Colors.white.withValues(alpha: 0.92)
                : const Color(0x14000000),
            blurRadius: isSelected ? 0 : 16,
            offset: isSelected ? const Offset(4, 5) : const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(13),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: isCompact ? 16 : 22,
              vertical: isCompact ? 16 : 22,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                visual,
                SizedBox(width: isCompact ? 14 : 18),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontFamily: 'Open Sans',
                          fontWeight: FontWeight.w700,
                          fontSize: isCompact ? 16 : 18,
                          color: const Color(0xFF1E1E1E),
                          letterSpacing: 0,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        description,
                        style: TextStyle(
                          fontFamily: 'Open Sans',
                          fontWeight: FontWeight.w400,
                          fontSize: isCompact ? 12.5 : 13.5,
                          color: const Color(0xFF4B5563),
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FallbackDishIcon extends StatelessWidget {
  final double size;
  final IconData icon;

  const _FallbackDishIcon({
    required this.size,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(size * 0.5),
      ),
      alignment: Alignment.center,
      child: Icon(
        icon,
        size: size * 0.48,
        color: const Color(0xFF5247A1),
      ),
    );
  }
}
