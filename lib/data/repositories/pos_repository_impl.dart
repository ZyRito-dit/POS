import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pos_apps_umkm/core/constants/app_constants.dart';
import 'package:pos_apps_umkm/core/errors/app_failure.dart';
import 'package:pos_apps_umkm/core/errors/error_mapper.dart';
import 'package:pos_apps_umkm/core/network/dio_provider.dart';
import 'package:pos_apps_umkm/data/models/checkout_dto.dart';
import 'package:pos_apps_umkm/data/models/notification_dto.dart';
import 'package:pos_apps_umkm/data/models/pos_catalog_dto.dart';
import 'package:pos_apps_umkm/domain/entities/pos_entities.dart';
import 'package:pos_apps_umkm/domain/repositories/pos_repository.dart';
import 'package:pos_apps_umkm/presentation/providers/kiosk_provider.dart';

/// Implementasi konkret [PosRepository] yang berkomunikasi langsung dengan
/// API backend Kato POS (`/api/v1/pos/*` dan `/api/v1/kiosk/*`).
class PosRepositoryImpl implements PosRepository {
  final Dio _dio;
  final bool Function() _isKioskMode;

  const PosRepositoryImpl(
    this._dio, {
    bool Function()? isKioskMode,
  }) : _isKioskMode = isKioskMode ?? _defaultNonKiosk;

  static bool _defaultNonKiosk() => false;

  @override
  Future<(List<PosProduct>?, AppFailure?)> getCatalog({
    int? categoryId,
    String? search,
    int? outletId,
    int page = 1,
    int perPage = 50,
  }) async {
    final queryParams = <String, dynamic>{
      'page': page,
      'per_page': perPage,
    };
    if (categoryId != null && categoryId > 0) {
      queryParams['category_id'] = categoryId;
    }
    if (search != null && search.trim().isNotEmpty) {
      queryParams['search'] = search.trim();
    }
    if (outletId != null && outletId > 0) {
      queryParams['outlet_id'] = outletId;
    }

    try {
      // 1. Coba endpoint utama POS Catalog
      Response response;
      try {
        response = await _dio.get(
          AppConstants.posCatalogEndpoint,
          queryParameters: queryParams,
        );
      } on DioException catch (e) {
        // Jika endpoint pos/catalog 404, fallback ke endpoint /products
        if (e.response?.statusCode == 404) {
          response = await _dio.get(
            AppConstants.productsEndpoint,
            queryParameters: queryParams,
          );
        } else {
          rethrow;
        }
      }

      final raw = response.data;
      if (raw is Map<String, dynamic> && raw['data'] is List) {
        final list = (raw['data'] as List)
            .whereType<Map<String, dynamic>>()
            .map((item) => PosCatalogItemDto.fromJson(item).toEntity())
            .toList();
        return (list, null);
      }

      return (const <PosProduct>[], null);
    } on DioException catch (e) {
      return (null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (null, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<(List<ProductCategory>?, AppFailure?)> getCategories({
    int? outletId,
  }) async {
    final queryParams = <String, dynamic>{
      'per_page': 50,
    };
    if (outletId != null && outletId > 0) {
      queryParams['outlet_id'] = outletId;
    }

    try {
      final response = await _dio.get(
        AppConstants.categoriesEndpoint,
        queryParameters: queryParams,
      );

      final raw = response.data;
      if (raw is Map<String, dynamic> && raw['data'] is List) {
        final list = (raw['data'] as List)
            .whereType<Map<String, dynamic>>()
            .map((item) => CategoryDto.fromJson(item).toEntity())
            .toList();
        return (list, null);
      }

      return (const <ProductCategory>[], null);
    } on DioException catch (e) {
      return (null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (null, UnknownFailure(e.toString()));
    }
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
    final key = idempotencyKey ??
        'chk_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(999999)}';

    final isKiosk = _isKioskMode();
    final dto = CheckoutRequestDto(
      saleId: saleId,
      outletId: outletId,
      paymentMethod: isKiosk ? 'QRIS' : paymentMethod,
      cashReceived: isKiosk ? null : cashReceived,
      receiptFormat: receiptFormat,
      items: items
          .map((item) => CheckoutItemRequestDto(
                productId: item.product.id,
                quantity: item.qty,
              ))
          .toList(),
    );

    try {
      final response = await _dio.post(
        isKiosk
            ? AppConstants.kioskCheckoutEndpoint
            : AppConstants.posCheckoutEndpoint,
        data: dto.toJson(includeOutletId: !isKiosk),
        options: Options(
          headers: {'Idempotency-Key': key},
        ),
      );

      final raw = response.data;
      if (raw is Map<String, dynamic> && raw['data'] is Map<String, dynamic>) {
        final resultDto = CheckoutResponseDto.fromJson(
          raw['data'] as Map<String, dynamic>,
        );
        return (resultDto.toEntity(), null);
      }

      return (
        null,
        const UnknownFailure('Format data checkout tidak valid dari server')
      );
    } on DioException catch (e) {
      return (null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (null, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<(QrisPaymentInfo?, AppFailure?)> initiateQris({
    required int saleId,
    String? idempotencyKey,
  }) async {
    final key = idempotencyKey ??
        'qris_${saleId}_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(999999)}';

    try {
      final endpoint = _isKioskMode()
          ? AppConstants.kioskInitiateQrisEndpoint(saleId)
          : AppConstants.initiateQrisEndpoint(saleId);
      final response = await _dio.post(
        endpoint,
        data: {'idempotency_key': key},
        options: Options(
          headers: {'Idempotency-Key': key},
        ),
      );

      final raw = response.data;
      if (raw is Map<String, dynamic> && raw['data'] is Map<String, dynamic>) {
        final qrisDto = InitiateQrisResponseDto.fromJson(
          raw['data'] as Map<String, dynamic>,
        );
        return (qrisDto.toEntity(), null);
      }

      return (
        null,
        const UnknownFailure('Gagal menghasilkan payload QRIS dari server')
      );
    } on DioException catch (e) {
      return (null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (null, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<(QrisPaymentInfo?, AppFailure?)> checkPaymentStatus({
    required int paymentId,
  }) async {
    try {
      final endpoint = _isKioskMode()
          ? AppConstants.kioskPaymentStatusEndpoint(paymentId)
          : AppConstants.paymentStatusEndpoint(paymentId);
      final response = await _dio.get(endpoint);

      final raw = response.data;
      if (raw is Map<String, dynamic> && raw['data'] is Map<String, dynamic>) {
        final qrisDto = InitiateQrisResponseDto.fromJson(
          raw['data'] as Map<String, dynamic>,
        );
        return (qrisDto.toEntity(), null);
      }

      return (
        null,
        const UnknownFailure('Status pembayaran tidak ditemukan')
      );
    } on DioException catch (e) {
      return (null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (null, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<(bool, String?, AppFailure?)> verifyPayment({
    required int paymentId,
  }) async {
    try {
      final endpoint = _isKioskMode()
          ? AppConstants.kioskVerifyPaymentEndpoint(paymentId)
          : AppConstants.verifyPaymentEndpoint(paymentId);
      final response = await _dio.post(endpoint);

      final raw = response.data;
      if (raw is Map<String, dynamic> && raw['data'] is Map<String, dynamic>) {
        final data = raw['data'] as Map<String, dynamic>;
        final status = (data['status'] as String? ?? '').toUpperCase();
        final message =
            data['message'] as String? ?? 'Verifikasi status berhasil';
        return (status == 'PAID', message, null);
      }

      return (
        false,
        null,
        const UnknownFailure('Format respon verifikasi tidak dikenali')
      );
    } on DioException catch (e) {
      return (false, null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (false, null, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<(bool, String?, AppFailure?)> simulateQrisPayment({
    required int paymentId,
  }) async {
    try {
      final response = await _dio.post(
        AppConstants.simulatePayEndpoint(paymentId),
      );

      final raw = response.data;
      final message = raw is Map<String, dynamic>
          ? (raw['message'] as String? ?? 'Simulasi pembayaran berhasil')
          : 'Simulasi pembayaran berhasil';
      return (true, message, null);
    } on DioException catch (e) {
      return (false, null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (false, null, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<(List<SaleRecord>?, AppFailure?)> getSales({
    int? outletId,
    String? startDate,
    String? endDate,
    String? status,
    int page = 1,
    int perPage = 50,
  }) async {
    final queryParams = <String, dynamic>{
      'page': page,
      'per_page': perPage,
    };
    if (outletId != null && outletId > 0) {
      queryParams['outlet_id'] = outletId;
    }
    if (startDate != null && startDate.isNotEmpty) {
      queryParams['start_date'] = startDate;
    }
    if (endDate != null && endDate.isNotEmpty) {
      queryParams['end_date'] = endDate;
    }
    if (status != null &&
        status.isNotEmpty &&
        status.toUpperCase() != 'SEMUA' &&
        status.toUpperCase() != 'SEMUA STATUS') {
      queryParams['status'] = status.toUpperCase();
    }

    try {
      final response = await _dio.get(
        AppConstants.salesEndpoint,
        queryParameters: queryParams,
      );

      final raw = response.data;
      if (raw is Map<String, dynamic> && raw['data'] is List) {
        final list = (raw['data'] as List)
            .whereType<Map<String, dynamic>>()
            .map((item) {
          final dto = CheckoutResponseDto.fromJson(item);
          final pm = dto.paymentMethod.toUpperCase().contains('QRIS')
              ? PaymentMethod.qris
              : PaymentMethod.cash;
          return SaleRecord(
            id: dto.saleId,
            invoiceNumber: dto.transactionNo,
            terminalCode: dto.outletName,
            cashierName: dto.cashierName,
            createdAt: dto.createdAt,
            paymentMethod: pm,
            status: (dto.status.toUpperCase() == 'COMPLETED' ||
                    dto.paymentStatus.toUpperCase() == 'PAID')
                ? TransactionStatus.completed
                : (dto.status.toUpperCase() == 'CANCELLED'
                    ? TransactionStatus.cancelled
                    : TransactionStatus.pending),
            items: dto.items.map((e) => e.toEntity()).toList(),
            totalAmount: dto.totalAmount,
            amountPaid: dto.paidAmount,
            changeAmount: dto.changeAmount,
          );
        }).toList();
        return (list, null);
      }

      return (const <SaleRecord>[], null);
    } on DioException catch (e) {
      return (null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (null, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<(PosConnectivity?, AppFailure?)> pingPos() async {
    try {
      final endpoint = _isKioskMode()
          ? AppConstants.kioskPingEndpoint
          : AppConstants.posPingEndpoint;
      final response = await _dio.get(endpoint);
      final raw = response.data;
      if (raw is Map<String, dynamic> && raw['data'] is Map<String, dynamic>) {
        final connectivity = PosConnectivity.fromJson(
          raw['data'] as Map<String, dynamic>,
        );
        return (connectivity, null);
      }
      return (
        null,
        const UnknownFailure('Format data status konektivitas POS tidak valid')
      );
    } on DioException catch (e) {
      return (null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (null, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<(bool, String?, AppFailure?)> cancelSale({
    required int saleId,
    String? reason,
  }) async {
    try {
      final data = <String, dynamic>{};
      if (reason != null && reason.trim().isNotEmpty) {
        data['reason'] = reason.trim();
      }

      final endpoint = _isKioskMode()
          ? AppConstants.kioskCancelSaleEndpoint(saleId)
          : AppConstants.cancelSaleEndpoint(saleId);
      final response = await _dio.post(
        endpoint,
        data: data,
      );

      final raw = response.data;
      final message = raw is Map<String, dynamic>
          ? (raw['message'] as String? ?? 'Transaksi berhasil dibatalkan')
          : 'Transaksi berhasil dibatalkan';

      return (true, message, null);
    } on DioException catch (e) {
      return (false, null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (false, null, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<((List<SystemNotification>, int)?, AppFailure?)> getNotifications({
    bool? isRead,
    int page = 1,
    int perPage = 20,
  }) async {
    try {
      final queryParams = <String, dynamic>{
        'page': page,
        'per_page': perPage,
      };
      if (isRead != null) {
        queryParams['is_read'] = isRead;
      }

      final response = await _dio.get(
        AppConstants.notificationsEndpoint,
        queryParameters: queryParams,
      );

      final raw = response.data;
      if (raw is Map<String, dynamic>) {
        final dto = NotificationListResponseDto.fromJson(raw);
        final entities = dto.items.map((i) => i.toEntity()).toList();
        return ((entities, dto.unreadCount), null);
      }
      return ((<SystemNotification>[], 0), null);
    } on DioException catch (e) {
      return (null, mapDioExceptionToFailure(e));
    } catch (e) {
      return (null, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<(bool, AppFailure?)> markNotificationAsRead({
    required int id,
  }) async {
    try {
      await _dio.patch(AppConstants.markNotificationReadEndpoint(id));
      return (true, null);
    } on DioException catch (e) {
      return (false, mapDioExceptionToFailure(e));
    } catch (e) {
      return (false, UnknownFailure(e.toString()));
    }
  }

  @override
  Future<(bool, AppFailure?)> markAllNotificationsAsRead() async {
    try {
      await _dio.patch(AppConstants.markAllNotificationsReadEndpoint);
      return (true, null);
    } on DioException catch (e) {
      return (false, mapDioExceptionToFailure(e));
    } catch (e) {
      return (false, UnknownFailure(e.toString()));
    }
  }
}

/// Provider lazy singleton untuk [PosRepository].
final posRepositoryProvider = Provider<PosRepository>((ref) {
  final dio = ref.watch(dioProvider);
  return PosRepositoryImpl(
    dio,
    isKioskMode: () => ref.read(isKioskModeProvider),
  );
});
