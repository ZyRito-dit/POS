import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';

/// Format piksel mentah frame kamera yang dipindahkan lintas isolate.
enum CameraFramePixelFormat { bgra8888, yuv420, nv21 }

/// Snapshot immutable byte frame kamera agar aman diproses di background isolate.
class CameraFramePayload {
  final int width;
  final int height;
  final CameraFramePixelFormat format;
  final List<Uint8List> planes;
  final List<int> bytesPerRow;
  final List<int> bytesPerPixel;
  final int maxDimension;

  const CameraFramePayload({
    required this.width,
    required this.height,
    required this.format,
    required this.planes,
    required this.bytesPerRow,
    required this.bytesPerPixel,
    this.maxDimension = 480,
  });

  static CameraFramePayload? fromCameraImage(
    CameraImage image, {
    int maxDimension = 480,
  }) {
    if (image.width <= 0 || image.height <= 0 || image.planes.isEmpty) {
      return null;
    }

    final CameraFramePixelFormat? format;
    switch (image.format.group) {
      case ImageFormatGroup.bgra8888:
        format = CameraFramePixelFormat.bgra8888;
      case ImageFormatGroup.yuv420:
        format = CameraFramePixelFormat.yuv420;
      case ImageFormatGroup.nv21:
        format = CameraFramePixelFormat.nv21;
      case ImageFormatGroup.jpeg:
      case ImageFormatGroup.unknown:
        format = null;
    }
    if (format == null) return null;

    return CameraFramePayload(
      width: image.width,
      height: image.height,
      format: format,
      planes: [for (final p in image.planes) Uint8List.fromList(p.bytes)],
      bytesPerRow: [for (final p in image.planes) p.bytesPerRow],
      bytesPerPixel: [for (final p in image.planes) p.bytesPerPixel ?? 1],
      maxDimension: maxDimension,
    );
  }
}

/// Mengonversi frame stream kamera (`BGRA8888`, `YUV420`, `NV21`) menjadi PNG
/// terkompresi ringan di background isolate untuk pemindaian real-time.
class CameraFrameEncoder {
  CameraFrameEncoder._();

  static final List<int> _crcTable = _buildCrc32Table();

  static Future<Uint8List?> encodeCameraImageToPng(
    CameraImage image, {
    int maxDimension = 480,
  }) async {
    final payload = CameraFramePayload.fromCameraImage(
      image,
      maxDimension: maxDimension,
    );
    if (payload == null) return null;
    return Isolate.run(() => encodePayloadToPngSync(payload));
  }

  static Uint8List? encodePayloadToPngSync(CameraFramePayload payload) {
    if (payload.width <= 0 || payload.height <= 0 || payload.planes.isEmpty) {
      return null;
    }

    final longest = math.max(payload.width, payload.height);
    final stride = math.max(1, (longest / payload.maxDimension).ceil());
    final outW = math.max(1, payload.width ~/ stride);
    final outH = math.max(1, payload.height ~/ stride);

    // Format scanline PNG colorType=2 (RGB): 1 byte filter (0) + outW * 3 byte RGB per baris.
    final rowByteLen = 1 + outW * 3;
    final scanlines = Uint8List(outH * rowByteLen);

    final ok = switch (payload.format) {
      CameraFramePixelFormat.bgra8888 => _writeBgraRows(
          payload,
          scanlines,
          outW,
          outH,
          stride,
          rowByteLen,
        ),
      CameraFramePixelFormat.yuv420 => _writeYuv420Rows(
          payload,
          scanlines,
          outW,
          outH,
          stride,
          rowByteLen,
        ),
      CameraFramePixelFormat.nv21 => _writeNv21Rows(
          payload,
          scanlines,
          outW,
          outH,
          stride,
          rowByteLen,
        ),
    };
    if (!ok) return null;

    final compressed = zlib.encode(scanlines);
    return _wrapPngContainer(outW, outH, compressed);
  }

  static bool _writeBgraRows(
    CameraFramePayload p,
    Uint8List out,
    int outW,
    int outH,
    int stride,
    int rowByteLen,
  ) {
    final bytes = p.planes[0];
    final rowStride = p.bytesPerRow[0];
    final pxStride = math.max(4, p.bytesPerPixel[0]);

    for (var dy = 0; dy < outH; dy++) {
      final sy = dy * stride;
      final outRowStart = dy * rowByteLen;
      out[outRowStart] = 0; // PNG filter: None
      final srcRowBase = sy * rowStride;

      for (var dx = 0; dx < outW; dx++) {
        final srcIdx = srcRowBase + (dx * stride) * pxStride;
        if (srcIdx + 2 >= bytes.length) return false;
        final dstIdx = outRowStart + 1 + dx * 3;
        out[dstIdx] = bytes[srcIdx + 2]; // R
        out[dstIdx + 1] = bytes[srcIdx + 1]; // G
        out[dstIdx + 2] = bytes[srcIdx]; // B
      }
    }
    return true;
  }

  static bool _writeYuv420Rows(
    CameraFramePayload p,
    Uint8List out,
    int outW,
    int outH,
    int stride,
    int rowByteLen,
  ) {
    if (p.planes.length < 3) {
      return p.planes.length == 2
          ? _writeSemiPlanarNv21(
              yPlane: p.planes[0],
              vuPlane: p.planes[1],
              yRowStride: p.bytesPerRow[0],
              yPxStride: math.max(1, p.bytesPerPixel[0]),
              vuRowStride: p.bytesPerRow[1],
              vuPxStride: math.max(2, p.bytesPerPixel[1]),
              isNv12: true,
              out: out,
              outW: outW,
              outH: outH,
              stride: stride,
              rowByteLen: rowByteLen,
            )
          : false;
    }

    final yPlane = p.planes[0];
    final uPlane = p.planes[1];
    final vPlane = p.planes[2];
    final yRow = p.bytesPerRow[0];
    final uRow = p.bytesPerRow[1];
    final vRow = p.bytesPerRow[2];
    final yPx = math.max(1, p.bytesPerPixel[0]);
    final uPx = math.max(1, p.bytesPerPixel[1]);
    final vPx = math.max(1, p.bytesPerPixel[2]);

    for (var dy = 0; dy < outH; dy++) {
      final sy = dy * stride;
      final uvY = sy >> 1;
      final outRowStart = dy * rowByteLen;
      out[outRowStart] = 0;

      for (var dx = 0; dx < outW; dx++) {
        final sx = dx * stride;
        final uvX = sx >> 1;
        final yIdx = sy * yRow + sx * yPx;
        final uIdx = uvY * uRow + uvX * uPx;
        final vIdx = uvY * vRow + uvX * vPx;
        if (yIdx >= yPlane.length ||
            uIdx >= uPlane.length ||
            vIdx >= vPlane.length) {
          return false;
        }
        _writeYuvPixel(
          out,
          outRowStart + 1 + dx * 3,
          yPlane[yIdx],
          uPlane[uIdx],
          vPlane[vIdx],
        );
      }
    }
    return true;
  }

  static bool _writeNv21Rows(
    CameraFramePayload p,
    Uint8List out,
    int outW,
    int outH,
    int stride,
    int rowByteLen,
  ) {
    if (p.planes.length >= 2) {
      return _writeSemiPlanarNv21(
        yPlane: p.planes[0],
        vuPlane: p.planes[1],
        yRowStride: p.bytesPerRow[0],
        yPxStride: math.max(1, p.bytesPerPixel[0]),
        vuRowStride: p.bytesPerRow[1],
        vuPxStride: math.max(2, p.bytesPerPixel[1]),
        isNv12: false,
        out: out,
        outW: outW,
        outH: outH,
        stride: stride,
        rowByteLen: rowByteLen,
      );
    }

    final combined = p.planes[0];
    final yRow = p.bytesPerRow[0];
    final ySize = yRow * p.height;
    if (ySize >= combined.length) return false;

    for (var dy = 0; dy < outH; dy++) {
      final sy = dy * stride;
      final uvY = sy >> 1;
      final outRowStart = dy * rowByteLen;
      out[outRowStart] = 0;

      for (var dx = 0; dx < outW; dx++) {
        final sx = dx * stride;
        final uvX = (sx >> 1) * 2;
        final yIdx = sy * yRow + sx;
        final vuIdx = ySize + uvY * yRow + uvX;
        if (yIdx >= combined.length || vuIdx + 1 >= combined.length) {
          return false;
        }
        _writeYuvPixel(
          out,
          outRowStart + 1 + dx * 3,
          combined[yIdx],
          combined[vuIdx + 1],
          combined[vuIdx],
        );
      }
    }
    return true;
  }

  static bool _writeSemiPlanarNv21({
    required Uint8List yPlane,
    required Uint8List vuPlane,
    required int yRowStride,
    required int yPxStride,
    required int vuRowStride,
    required int vuPxStride,
    required bool isNv12,
    required Uint8List out,
    required int outW,
    required int outH,
    required int stride,
    required int rowByteLen,
  }) {
    for (var dy = 0; dy < outH; dy++) {
      final sy = dy * stride;
      final uvY = sy >> 1;
      final outRowStart = dy * rowByteLen;
      out[outRowStart] = 0;

      for (var dx = 0; dx < outW; dx++) {
        final sx = dx * stride;
        final yIdx = sy * yRowStride + sx * yPxStride;
        final vuIdx = uvY * vuRowStride + (sx >> 1) * vuPxStride;
        if (yIdx >= yPlane.length || vuIdx + 1 >= vuPlane.length) {
          return false;
        }
        final uVal = isNv12 ? vuPlane[vuIdx] : vuPlane[vuIdx + 1];
        final vVal = isNv12 ? vuPlane[vuIdx + 1] : vuPlane[vuIdx];
        _writeYuvPixel(
          out,
          outRowStart + 1 + dx * 3,
          yPlane[yIdx],
          uVal,
          vVal,
        );
      }
    }
    return true;
  }

  @pragma('vm:prefer-inline')
  static void _writeYuvPixel(Uint8List out, int dstIdx, int y, int u, int v) {
    final uShift = u - 128;
    final vShift = v - 128;
    out[dstIdx] = (y + ((1436 * vShift) >> 10)).clamp(0, 255);
    out[dstIdx + 1] =
        (y - ((352 * uShift + 731 * vShift) >> 10)).clamp(0, 255);
    out[dstIdx + 2] = (y + ((1815 * uShift) >> 10)).clamp(0, 255);
  }

  static Uint8List _wrapPngContainer(
    int width,
    int height,
    List<int> compressedIdat,
  ) {
    final ihdr = ByteData(13)
      ..setUint32(0, width)
      ..setUint32(4, height)
      ..setUint8(8, 8) // bit depth
      ..setUint8(9, 2) // color type 2 (truecolor RGB)
      ..setUint8(10, 0) // compression
      ..setUint8(11, 0) // filter
      ..setUint8(12, 0); // interlace

    final builder = BytesBuilder(copy: false)
      ..add(const [137, 80, 78, 71, 13, 10, 26, 10]);
    _writeChunk(builder, 'IHDR', ihdr.buffer.asUint8List());
    _writeChunk(builder, 'IDAT', compressedIdat);
    _writeChunk(builder, 'IEND', const []);
    return builder.takeBytes();
  }

  static void _writeChunk(BytesBuilder out, String type, List<int> data) {
    final header = ByteData(4)..setUint32(0, data.length);
    final typeBytes = type.codeUnits;
    out
      ..add(header.buffer.asUint8List())
      ..add(typeBytes)
      ..add(data);
    final crc = _crc32(typeBytes, data);
    final crcData = ByteData(4)..setUint32(0, crc);
    out.add(crcData.buffer.asUint8List());
  }

  static int _crc32(List<int> typeBytes, List<int> data) {
    var crc = 0xFFFFFFFF;
    for (final b in typeBytes) {
      crc = _crcTable[(crc ^ b) & 0xFF] ^ (crc >>> 8);
    }
    for (final b in data) {
      crc = _crcTable[(crc ^ b) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  static List<int> _buildCrc32Table() {
    return List<int>.generate(256, (n) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      return c & 0xFFFFFFFF;
    }, growable: false);
  }
}
