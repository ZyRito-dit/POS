import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pos_apps_umkm/core/constants/app_constants.dart';
import 'package:pos_apps_umkm/core/errors/app_failure.dart';
import 'package:pos_apps_umkm/core/errors/error_mapper.dart';
import 'package:pos_apps_umkm/core/network/dio_provider.dart';
import 'package:pos_apps_umkm/domain/entities/auth_entity.dart';
import 'package:pos_apps_umkm/presentation/providers/auth_provider.dart';

/// Konfigurasi perangkat Kiosk yang terikat dengan satu outlet tanpa login kasir.
class KioskDeviceConfig {
  final String deviceUuid;
  final String deviceToken;
  final int? outletId;
  final String? outletName;

  const KioskDeviceConfig({
    required this.deviceUuid,
    required this.deviceToken,
    this.outletId,
    this.outletName,
  });

  bool get isValid => deviceUuid.isNotEmpty && deviceToken.isNotEmpty;
}

/// Menandai apakah aplikasi sedang terkunci dalam Mode Kiosk (AI Dish Recognition).
final isKioskModeProvider = StateProvider<bool>((ref) => false);

/// Menyimpan kredensial perangkat Kiosk dan info outlet hasil validasi `/kiosk/ping`.
final kioskConfigProvider = StateProvider<KioskDeviceConfig?>((ref) => null);

/// Layanan manajemen setup, pemulihan sesi, dan keluar dari Mode Kiosk.
final kioskSetupServiceProvider = Provider<KioskSetupService>((ref) {
  return KioskSetupService(ref);
});

class KioskSetupService {
  final Ref _ref;

  KioskSetupService(this._ref);

  /// Menguji kredensial perangkat ke `GET /api/v1/kiosk/ping` dan menyimpannya
  /// ke secure storage bila valid.
  Future<(KioskDeviceConfig?, AppFailure?)> validateAndSaveKiosk({
    required String deviceUuid,
    required String deviceToken,
  }) async {
    final uuid = deviceUuid.trim();
    final token = deviceToken.trim();
    if (uuid.isEmpty || token.isEmpty) {
      return (
        null,
        const ValidationFailure(
          'Device UUID dan Device Token wajib diisi.',
        ),
      );
    }

    try {
      final dio = _ref.read(dioProvider);
      final response = await dio.get(
        AppConstants.kioskPingEndpoint,
        options: Options(
          headers: {
            'X-Device-UUID': uuid,
            'X-Device-Token': token,
          },
        ),
      );

      final raw = response.data;
      if (raw is! Map<String, dynamic>) {
        return (
          null,
          const ServerFailure('Format respons /kiosk/ping tidak valid.'),
        );
      }

      if (raw['success'] == false) {
        final msg = raw['message'] as String?;
        return (
          null,
          ValidationFailure(
            msg != null && msg.isNotEmpty
                ? msg
                : 'Validasi perangkat kiosk gagal.',
          ),
        );
      }

      final data = raw['data'] is Map<String, dynamic>
          ? raw['data'] as Map<String, dynamic>
          : raw;
      final outletObj = data['outlet'] is Map<String, dynamic>
          ? data['outlet'] as Map<String, dynamic>
          : null;

      final outletId = (data['outlet_id'] as num?)?.toInt() ??
          (outletObj?['id'] as num?)?.toInt();
      final outletName = (data['outlet_name'] as String?)?.trim() ??
          (outletObj?['name'] as String?)?.trim() ??
          (data['name'] as String?)?.trim();

      final config = KioskDeviceConfig(
        deviceUuid: uuid,
        deviceToken: token,
        outletId: outletId,
        outletName: outletName,
      );

      final storage = _ref.read(secureStorageProvider);
      try {
        await storage.write(key: AppConstants.kioskDeviceUuidKey, value: uuid);
        await storage.write(
          key: AppConstants.kioskDeviceTokenKey,
          value: token,
        );
        if (outletId != null) {
          await storage.write(
            key: AppConstants.kioskOutletIdKey,
            value: outletId.toString(),
          );
        }
        if (outletName != null && outletName.isNotEmpty) {
          await storage.write(
            key: AppConstants.kioskOutletNameKey,
            value: outletName,
          );
        }
      } catch (_) {}

      _applyKioskSession(config);
      return (config, null);
    } on DioException catch (e) {
      return (null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (null, UnknownFailure(e.toString()));
    }
  }

  /// Memulihkan konfigurasi Kiosk dari secure storage saat aplikasi dibuka ulang.
  Future<bool> restoreKioskSession() async {
    try {
      final storage = _ref.read(secureStorageProvider);
      final uuid = await storage
          .read(key: AppConstants.kioskDeviceUuidKey)
          .timeout(const Duration(milliseconds: 200));
      final token = await storage
          .read(key: AppConstants.kioskDeviceTokenKey)
          .timeout(const Duration(milliseconds: 200));
      if (uuid == null ||
          uuid.trim().isEmpty ||
          token == null ||
          token.trim().isEmpty) {
        return false;
      }

      final outletIdStr = await storage
          .read(key: AppConstants.kioskOutletIdKey)
          .timeout(const Duration(milliseconds: 200));
      final outletName = await storage
          .read(key: AppConstants.kioskOutletNameKey)
          .timeout(const Duration(milliseconds: 200));
      final config = KioskDeviceConfig(
        deviceUuid: uuid.trim(),
        deviceToken: token.trim(),
        outletId: int.tryParse(outletIdStr ?? ''),
        outletName: outletName?.trim(),
      );
      _applyKioskSession(config);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Menghapus kredensial perangkat Kiosk dan keluar ke halaman Login/Setup.
  Future<void> exitKioskMode() async {
    try {
      final storage = _ref.read(secureStorageProvider);
      await storage.delete(key: AppConstants.kioskDeviceUuidKey);
      await storage.delete(key: AppConstants.kioskDeviceTokenKey);
      await storage.delete(key: AppConstants.kioskOutletIdKey);
      await storage.delete(key: AppConstants.kioskOutletNameKey);
    } catch (_) {}
    _ref.read(kioskConfigProvider.notifier).state = null;
    _ref.read(isKioskModeProvider.notifier).state = false;
  }

  void _applyKioskSession(KioskDeviceConfig config) {
    _ref.read(kioskConfigProvider.notifier).state = config;
    _ref.read(isKioskModeProvider.notifier).state = true;
    _ref.read(isAuthenticatedSessionProvider.notifier).state = false;
    if (config.outletName != null && config.outletName!.isNotEmpty) {
      _ref.read(selectedOutletProvider.notifier).state = Outlet(
        id: config.outletId ?? 1,
        tenantId: 1,
        code: 'KIOSK',
        name: config.outletName!,
        address: '',
        phone: '',
        timezone: 'Asia/Jakarta',
        status: 'ACTIVE',
      );
    }
  }
}
