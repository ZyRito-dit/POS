import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pos_apps_umkm/core/router/app_router.dart';
import 'package:pos_apps_umkm/presentation/screens/pos/widgets/payment_background_scaffold.dart';

/// Kategori mode pemindaian AI Dish Recognition.
enum DishRecognitionCategory {
  paket,
  satuan,
}

/// Halaman awal AI Dish Recognition Kato POS.
/// Menampilkan pilihan kategori hidangan (Menu Paket dan Menu Satuan)
/// dengan latar kurva ungu identik dengan halaman Login serta tata letak
/// responsif untuk Tablet (side-by-side) dan Smartphone HP (vertikal/kompak).
class DishRecognitionScreen extends StatefulWidget {
  const DishRecognitionScreen({super.key});

  @override
  State<DishRecognitionScreen> createState() => _DishRecognitionScreenState();
}

class _DishRecognitionScreenState extends State<DishRecognitionScreen> {
  DishRecognitionCategory? _selectedCategory;

  void _handleBack(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      if (router.canPop()) {
        router.pop();
      } else {
        router.go(AppRoutes.home);
      }
      return;
    }
    Navigator.of(context).maybePop();
  }

  void _handleCategoryTap(DishRecognitionCategory category) {
    setState(() => _selectedCategory = category);
    final label = category == DishRecognitionCategory.paket
        ? 'Menu Paket'
        : 'Menu Satuan';
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Kategori $label dipilih',
          style: const TextStyle(
            fontFamily: 'Open Sans',
            fontWeight: FontWeight.w600,
          ),
        ),
        backgroundColor: const Color(0xFF3E3580),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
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

    return PaymentBackgroundScaffold(
      fillViewport: true,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // 1. Tombol Kembali Kiri Atas (aman dari tabrakan & mendukung iOS/Tablet)
          _buildTopNavigationBar(isShort: isShort),

          // 2. Konten Utama: Logo, Judul Halaman, Subjudul, dan Kartu Kategori
          Padding(
            padding: EdgeInsets.symmetric(
              vertical: isShort ? 12 : (isMobile ? 20 : 28),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _buildBrandLogoHeader(
                  isMobile: isMobile,
                  isTablet: isTablet,
                  isShort: isShort,
                ),
                SizedBox(height: isShort ? 20 : (isMobile ? 32 : 52)),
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
                SizedBox(height: isShort ? 14 : (isMobile ? 20 : 26)),
                _buildCategoryCards(
                  availableWidth: availableWidth,
                  isMobile: isMobile,
                  isShort: isShort,
                ),
              ],
            ),
          ),

          // 3. Footer Hak Cipta di Bawah Layar
          Padding(
            padding: EdgeInsets.only(
              top: isShort ? 8 : 16,
              bottom: isShort ? 4 : 8,
            ),
            child: Text(
              '2026 @ Kato POS. Hak Cipta Dilindungi Undang-Undang.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Open Sans',
                fontWeight: FontWeight.w400,
                fontSize: isMobile ? 11.5 : 13,
                color: Colors.white.withValues(alpha: 0.92),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopNavigationBar({required bool isShort}) {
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
        Image.asset(
          'assets/Logo/LogoText.png',
          height: logoHeight,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => Icon(
            Icons.storefront_rounded,
            color: Colors.white,
            size: logoHeight,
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
