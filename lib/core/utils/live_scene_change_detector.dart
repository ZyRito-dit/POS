import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';

/// Status kesiapan fase deteksi perubahan kamera (Pola Scene-Change + Settle).
enum SceneTriggerPhase {
  idle,
  settling,
}

/// Snapshot grid kecerahan ringan (`12x9` titik pada ROI tengah) yang sudah
/// dinormalisasi terhadap rata-rata pencahayaan untuk menoleransi flicker cahaya.
class SceneLumaSignature {
  static const int cols = 12;
  static const int rows = 9;
  static const int blockCols = 4;
  static const int blockRows = 3;

  final Float64List zeroMeanValues;

  const SceneLumaSignature._(this.zeroMeanValues);

  /// Mengonversi byte mentah grayscale `[0..255]` (`width * height`) menjadi signature.
  factory SceneLumaSignature.fromGrayscaleBytes({
    required Uint8List bytes,
    required int width,
    required int height,
    required int bytesPerRow,
    int bytesPerPixel = 1,
    int lumaChannelOffset = 0,
  }) {
    final samples = Float64List(cols * rows);
    var sum = 0.0;
    var count = 0;

    for (var r = 0; r < rows; r++) {
      // Fokus ke 80% area tengah untuk mengurangi gangguan tepi meja.
      final fracY = 0.10 + (0.80 * r / (rows - 1));
      final sy = (fracY * (height - 1)).round().clamp(0, height - 1);
      final rowBase = sy * bytesPerRow;

      for (var c = 0; c < cols; c++) {
        final fracX = 0.10 + (0.80 * c / (cols - 1));
        final sx = (fracX * (width - 1)).round().clamp(0, width - 1);
        final idx = rowBase + sx * bytesPerPixel + lumaChannelOffset;
        final rawVal = idx >= 0 && idx < bytes.length ? bytes[idx].toDouble() : 0.0;
        samples[count] = rawVal;
        sum += rawVal;
        count++;
      }
    }

    final mean = count > 0 ? (sum / count) : 0.0;
    for (var i = 0; i < samples.length; i++) {
      samples[i] -= mean;
    }
    return SceneLumaSignature._(samples);
  }

  /// Mengekstrak signature langsung dari [CameraImage] (`YUV420`, `NV21`, atau `BGRA8888`)
  /// dalam hitungan mikrodetik di thread yang sama tanpa encoding PNG/JPEG.
  static SceneLumaSignature? fromCameraImage(CameraImage image) {
    if (image.width < 4 || image.height < 4 || image.planes.isEmpty) {
      return null;
    }

    final plane = image.planes.first;
    final formatGroup = image.format.group;
    final bytesPerPixel = formatGroup == ImageFormatGroup.bgra8888
        ? math.max(4, plane.bytesPerPixel ?? 4)
        : math.max(1, plane.bytesPerPixel ?? 1);
    final channelOffset = formatGroup == ImageFormatGroup.bgra8888 ? 1 : 0;

    if (plane.bytes.isEmpty || plane.bytesPerRow <= 0) {
      return null;
    }

    return SceneLumaSignature.fromGrayscaleBytes(
      bytes: plane.bytes,
      width: image.width,
      height: image.height,
      bytesPerRow: plane.bytesPerRow,
      bytesPerPixel: bytesPerPixel,
      lumaChannelOffset: channelOffset,
    );
  }

  /// Menghitung rata-rata selisih global dan selisih blok lokal puncak (`4x3`).
  ({double globalMad, double maxBlockMad}) compareTo(SceneLumaSignature other) {
    var totalDiff = 0.0;
    const cellCols = cols ~/ blockCols; // 3
    const cellRows = rows ~/ blockRows; // 3
    final blockSums = Float64List(blockCols * blockRows);

    for (var r = 0; r < rows; r++) {
      final br = math.min(blockRows - 1, r ~/ cellRows);
      for (var c = 0; c < cols; c++) {
        final bc = math.min(blockCols - 1, c ~/ cellCols);
        final i = r * cols + c;
        final d = (zeroMeanValues[i] - other.zeroMeanValues[i]).abs();
        totalDiff += d;
        blockSums[br * blockCols + bc] += d;
      }
    }

    const samplePerBlock = cellCols * cellRows;
    var peakBlockMad = 0.0;
    for (final s in blockSums) {
      final mad = s / samplePerBlock;
      if (mad > peakBlockMad) peakBlockMad = mad;
    }

    return (
      globalMad: totalDiff / zeroMeanValues.length,
      maxBlockMad: peakBlockMad,
    );
  }
}

/// Evaluasi satu frame masuk oleh [LiveSceneChangeDetector].
class SceneTriggerDecision {
  final SceneTriggerPhase phase;
  final bool shouldScan;

  const SceneTriggerDecision({
    required this.phase,
    required this.shouldScan,
  });
}

/// Detektor perubahan lokal + stabilitas frame (Pola Event-Driven):
/// hanya memicu pemindaian backend ketika terjadi perubahan signifikan
/// (hidangan ditaruh, ditambah, atau diangkat) dan tangan sudah berhenti
/// selama [settleDuration], lalu diam selama adegan stabil.
class LiveSceneChangeDetector {
  final Duration settleDuration;
  final Duration minScanInterval;
  final Duration failureRetryInterval;
  final double motionGlobalThreshold;
  final double motionBlockThreshold;
  final double changeGlobalThreshold;
  final double changeBlockThreshold;

  SceneLumaSignature? _baseline;
  SceneLumaSignature? _lastFrame;
  DateTime? _lastMotionAt;
  DateTime? _lastScanStartedAt;
  DateTime? _lastFailureAt;
  bool _pendingInitialScan = true;
  SceneTriggerPhase _phase = SceneTriggerPhase.idle;

  LiveSceneChangeDetector({
    this.settleDuration = const Duration(milliseconds: 450),
    this.minScanInterval = const Duration(milliseconds: 1200),
    this.failureRetryInterval = const Duration(milliseconds: 3000),
    this.motionGlobalThreshold = 5.5,
    this.motionBlockThreshold = 12.0,
    this.changeGlobalThreshold = 7.0,
    this.changeBlockThreshold = 15.0,
  });

  SceneTriggerPhase get phase => _phase;
  bool get hasBaseline => _baseline != null;

  void reset() {
    _baseline = null;
    _lastFrame = null;
    _lastMotionAt = null;
    _lastScanStartedAt = null;
    _lastFailureAt = null;
    _pendingInitialScan = true;
    _phase = SceneTriggerPhase.idle;
  }

  /// Dipanggil saat HTTP `/api/v1/pos/recognize` sukses mengembalikan hasil;
  /// mengunci [scannedSignature] sebagai baseline stabil berikutnya.
  void markScanSucceeded(SceneLumaSignature scannedSignature) {
    _baseline = scannedSignature;
    _lastFailureAt = null;
    _pendingInitialScan = false;
    _phase = SceneTriggerPhase.idle;
  }

  /// Dipanggil bila request live gagal (offline/timeout) agar frame dapat dicoba ulang.
  void markScanFailed(DateTime now) {
    _lastFailureAt = now;
  }

  /// Mengevaluasi [signature] frame saat ini terhadap baseline & stabilitas gerak.
  SceneTriggerDecision evaluate(
    SceneLumaSignature signature, {
    required DateTime now,
    bool isScanInFlight = false,
  }) {
    if (isScanInFlight) {
      _lastFrame = signature;
      return SceneTriggerDecision(phase: _phase, shouldScan: false);
    }

    // 1. Jika baru mulai tanpa baseline, stabilkan sebentar sebelum tembakan awal.
    if (_baseline == null) {
      if (_lastFrame == null) {
        _lastFrame = signature;
        _lastMotionAt = now;
        if (settleDuration == Duration.zero) {
          _lastScanStartedAt = now;
          return const SceneTriggerDecision(
            phase: SceneTriggerPhase.idle,
            shouldScan: true,
          );
        }
        _phase = SceneTriggerPhase.settling;
        return const SceneTriggerDecision(
          phase: SceneTriggerPhase.settling,
          shouldScan: false,
        );
      }

      final frameDiff = signature.compareTo(_lastFrame!);
      _lastFrame = signature;
      if (_exceedsMotion(frameDiff)) {
        _lastMotionAt = now;
        _phase = SceneTriggerPhase.settling;
        return const SceneTriggerDecision(
          phase: SceneTriggerPhase.settling,
          shouldScan: false,
        );
      }

      final settledEnough =
          now.difference(_lastMotionAt ?? now) >= settleDuration;
      if (_pendingInitialScan && settledEnough && _canScanNow(now)) {
        _lastScanStartedAt = now;
        _phase = SceneTriggerPhase.idle;
        return const SceneTriggerDecision(
          phase: SceneTriggerPhase.idle,
          shouldScan: true,
        );
      }

      return SceneTriggerDecision(phase: _phase, shouldScan: false);
    }

    // 2. Bandingkan gerak frame-ke-frame & selisih terhadap baseline terkunci.
    final prev = _lastFrame;
    _lastFrame = signature;

    final diffVsBaseline = signature.compareTo(_baseline!);
    final changedFromBaseline = _exceedsSceneChange(diffVsBaseline);

    if (_phase == SceneTriggerPhase.idle) {
      final shouldRetryAfterError =
          _lastFailureAt != null &&
          now.difference(_lastFailureAt!) >= failureRetryInterval;

      if (changedFromBaseline || shouldRetryAfterError) {
        if (settleDuration == Duration.zero && _canScanNow(now)) {
          _lastScanStartedAt = now;
          return const SceneTriggerDecision(
            phase: SceneTriggerPhase.idle,
            shouldScan: true,
          );
        }
        _lastMotionAt = now;
        _phase = SceneTriggerPhase.settling;
        return const SceneTriggerDecision(
          phase: SceneTriggerPhase.settling,
          shouldScan: false,
        );
      }
      return const SceneTriggerDecision(
        phase: SceneTriggerPhase.idle,
        shouldScan: false,
      );
    }

    // 3. Fase settling: tunggu tangan berhenti bergerak selama [settleDuration].
    if (prev != null && _exceedsMotion(signature.compareTo(prev))) {
      _lastMotionAt = now;
      return const SceneTriggerDecision(
        phase: SceneTriggerPhase.settling,
        shouldScan: false,
      );
    }

    if (now.difference(_lastMotionAt ?? now) < settleDuration) {
      return const SceneTriggerDecision(
        phase: SceneTriggerPhase.settling,
        shouldScan: false,
      );
    }

    // Tangan sudah keluar & gambar stabil: cek apakah adegan benar-benar berubah vs baseline.
    final stillChanged = _exceedsReturnChange(diffVsBaseline);
    final retryPending = _lastFailureAt != null;
    if (!stillChanged && !retryPending) {
      _phase = SceneTriggerPhase.idle;
      return const SceneTriggerDecision(
        phase: SceneTriggerPhase.idle,
        shouldScan: false,
      );
    }

    if (!_canScanNow(now)) {
      return const SceneTriggerDecision(
        phase: SceneTriggerPhase.settling,
        shouldScan: false,
      );
    }

    _lastScanStartedAt = now;
    _phase = SceneTriggerPhase.idle;
    return const SceneTriggerDecision(
      phase: SceneTriggerPhase.idle,
      shouldScan: true,
    );
  }

  bool _canScanNow(DateTime now) {
    final lastStarted = _lastScanStartedAt;
    if (lastStarted != null && now.difference(lastStarted) < minScanInterval) {
      return false;
    }
    final lastErr = _lastFailureAt;
    if (lastErr != null && now.difference(lastErr) < failureRetryInterval) {
      return false;
    }
    return true;
  }

  bool _exceedsMotion(({double globalMad, double maxBlockMad}) diff) =>
      diff.globalMad >= motionGlobalThreshold ||
      diff.maxBlockMad >= motionBlockThreshold;

  bool _exceedsSceneChange(({double globalMad, double maxBlockMad}) diff) =>
      diff.globalMad >= changeGlobalThreshold ||
      diff.maxBlockMad >= changeBlockThreshold;

  bool _exceedsReturnChange(({double globalMad, double maxBlockMad}) diff) =>
      diff.globalMad >= (changeGlobalThreshold * 0.75) ||
      diff.maxBlockMad >= (changeBlockThreshold * 0.75);
}
