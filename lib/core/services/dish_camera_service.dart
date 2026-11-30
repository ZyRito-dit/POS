import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Status siklus hidup kamera perangkat untuk fitur AI Dish Recognition.
enum DishCameraStatus {
  initializing,
  ready,
  permissionDenied,
  unavailable,
  error,
}

/// Kontrak driver kamera agar inisialisasi hardware dapat diganti pada unit test.
abstract class DishCameraDriver {
  Future<List<CameraDescription>> listCameras();
  CameraController createController(CameraDescription description);
}

/// Implementasi nyata [DishCameraDriver] menggunakan plugin resmi `camera`.
class RealDishCameraDriver implements DishCameraDriver {
  const RealDishCameraDriver();

  @override
  Future<List<CameraDescription>> listCameras() => availableCameras();

  @override
  CameraController createController(CameraDescription description) {
    final streamFormat = kIsWeb
        ? null
        : (defaultTargetPlatform == TargetPlatform.iOS ||
                defaultTargetPlatform == TargetPlatform.macOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.yuv420);
    return CameraController(
      description,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: streamFormat,
    );
  }
}

final dishCameraDriverProvider = Provider<DishCameraDriver>((ref) {
  return const RealDishCameraDriver();
});

/// Snapshot state sesi kamera aktif pada halaman AI Dish Recognition.
class DishCameraState {
  final DishCameraStatus status;
  final CameraController? controller;
  final String? errorMessage;

  const DishCameraState({
    required this.status,
    this.controller,
    this.errorMessage,
  });

  const DishCameraState.initializing()
      : status = DishCameraStatus.initializing,
        controller = null,
        errorMessage = null;
}

/// Helper manajemen siklus hidup [CameraController] yang aman dari crash
/// izin ditolak, rotasi/backgrounding, maupun lingkungan tanpa sensor kamera.
class DishCameraSession {
  final DishCameraDriver driver;
  CameraController? _controller;
  bool _disposed = false;
  bool _initializing = false;

  DishCameraSession({required this.driver});

  Future<DishCameraState> initialize() async {
    if (_disposed || _initializing) {
      return DishCameraState(
        status: _controller?.value.isInitialized == true
            ? DishCameraStatus.ready
            : DishCameraStatus.initializing,
        controller: _controller,
      );
    }

    _initializing = true;
    CameraController? pendingController;
    try {
      await _disposeCurrentController();

      // Desktop Windows/Linux tanpa plugin kamera langsung masuk fallback rapi.
      if (!kIsWeb &&
          defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS &&
          defaultTargetPlatform != TargetPlatform.macOS) {
        return const DishCameraState(
          status: DishCameraStatus.unavailable,
          errorMessage:
              'Kamera bawaan hanya aktif pada perangkat HP, Tablet, atau iPad.',
        );
      }

      final cameras = await driver.listCameras().timeout(
            const Duration(seconds: 6),
          );
      if (_disposed) {
        return const DishCameraState(status: DishCameraStatus.unavailable);
      }

      if (cameras.isEmpty) {
        return const DishCameraState(
          status: DishCameraStatus.unavailable,
          errorMessage: 'Kamera tidak ditemukan pada perangkat ini.',
        );
      }

      // Prioritaskan kamera belakang untuk memotret hidangan di kasir.
      final selectedCamera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      pendingController = driver.createController(selectedCamera);
      await pendingController.initialize().timeout(
            const Duration(seconds: 8),
          );

      if (_disposed) {
        await pendingController.dispose();
        pendingController = null;
        return const DishCameraState(status: DishCameraStatus.unavailable);
      }

      // Matikan auto-flash bawaan camera plugin agar tidak memicu kilat LED saat capture.
      await _ensureFlashOff(pendingController);

      _controller = pendingController;
      pendingController = null;
      return DishCameraState(
        status: DishCameraStatus.ready,
        controller: _controller,
      );
    } on CameraException catch (e) {
      await _safeDisposeController(pendingController);
      final code = e.code.toLowerCase();
      if (code.contains('accessdenied') || code.contains('restricted')) {
        return const DishCameraState(
          status: DishCameraStatus.permissionDenied,
          errorMessage:
              'Izin akses kamera ditolak. Aktifkan izin kamera pada pengaturan perangkat.',
        );
      }
      return DishCameraState(
        status: DishCameraStatus.error,
        errorMessage: e.description?.isNotEmpty == true
            ? e.description
            : 'Kamera gagal diinisialisasi.',
      );
    } on MissingPluginException {
      await _safeDisposeController(pendingController);
      return const DishCameraState(
        status: DishCameraStatus.unavailable,
        errorMessage: 'Kamera perangkat tidak tersedia di lingkungan ini.',
      );
    } on PlatformException catch (e) {
      await _safeDisposeController(pendingController);
      final code = e.code.toLowerCase();
      if (code.contains('channel-error') || code.contains('missing')) {
        return const DishCameraState(
          status: DishCameraStatus.unavailable,
          errorMessage: 'Kamera perangkat tidak tersedia di lingkungan ini.',
        );
      }
      if (code.contains('access') ||
          code.contains('permission') ||
          code.contains('denied')) {
        return const DishCameraState(
          status: DishCameraStatus.permissionDenied,
          errorMessage:
              'Izin akses kamera ditolak. Aktifkan izin kamera pada pengaturan perangkat.',
        );
      }
      return DishCameraState(
        status: DishCameraStatus.error,
        errorMessage: e.message?.isNotEmpty == true
            ? e.message
            : 'Kamera gagal diinisialisasi.',
      );
    } on UnimplementedError {
      await _safeDisposeController(pendingController);
      return const DishCameraState(
        status: DishCameraStatus.unavailable,
        errorMessage: 'Kamera perangkat belum didukung di platform ini.',
      );
    } on TimeoutException {
      await _safeDisposeController(pendingController);
      return const DishCameraState(
        status: DishCameraStatus.error,
        errorMessage:
            'Inisialisasi kamera melebihi batas waktu. Tutup aplikasi lain yang memakai kamera lalu coba lagi.',
      );
    } catch (_) {
      await _safeDisposeController(pendingController);
      return const DishCameraState(
        status: DishCameraStatus.error,
        errorMessage: 'Gagal membuka kamera perangkat.',
      );
    } finally {
      _initializing = false;
    }
  }

  /// Memulai stream frame kamera real-time untuk deteksi otomatis AI tanpa suara shutter.
  Future<bool> startImageStream(void Function(CameraImage image) onFrame) async {
    final controller = _controller;
    if (_disposed ||
        controller == null ||
        !controller.value.isInitialized) {
      return false;
    }
    if (controller.value.isStreamingImages) {
      return true;
    }
    try {
      if (!controller.supportsImageStreaming()) {
        return false;
      }
      await controller.startImageStream(onFrame);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Menghentikan stream frame real-time kamera secara aman.
  Future<void> stopImageStream() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        !controller.value.isStreamingImages) {
      return;
    }
    try {
      await controller.stopImageStream();
    } catch (_) {}
  }

  /// Mengambil gambar dari kamera nyata; mengembalikan `null` jika belum siap.
  Future<XFile?> takePicture() async {
    final controller = _controller;
    if (_disposed ||
        controller == null ||
        !controller.value.isInitialized ||
        controller.value.isTakingPicture) {
      return null;
    }
    try {
      await _ensureFlashOff(controller);
      if (controller.value.isStreamingImages) {
        await stopImageStream();
      }
      return await controller.takePicture();
    } on CameraException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Mengunci mode flash ke [FlashMode.off] bila didukung perangkat agar tombol
  /// "Ambil Gambar" tidak menyalakan kilat otomatis.
  Future<void> _ensureFlashOff(CameraController controller) async {
    try {
      if (controller.value.flashMode != FlashMode.off) {
        await controller.setFlashMode(FlashMode.off);
      }
    } catch (_) {
      // Sebagian perangkat/tablet tidak memiliki modul flash fisik.
    }
  }

  Future<void> pauseOrDisposeForBackground() async {
    await stopImageStream();
    await _disposeCurrentController();
  }

  Future<void> _disposeCurrentController() async {
    final old = _controller;
    _controller = null;
    await _safeDisposeController(old);
  }

  Future<void> _safeDisposeController(CameraController? controller) async {
    if (controller == null) return;
    try {
      if (controller.value.isInitialized && controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {}
    try {
      await controller.dispose();
    } catch (_) {}
  }

  Future<void> dispose() async {
    _disposed = true;
    await _disposeCurrentController();
  }
}
