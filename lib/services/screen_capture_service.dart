import 'dart:convert';

import 'package:flutter/services.dart';

/// Result of a MediaProjection capture or an OCR pass.
///
/// Image bytes are kept in memory only: they are never written to disk or to
/// the saved chat history.
class ScreenCaptureResult {
  final bool ok;
  final String? code;
  final String? imageBase64;
  final String mimeType;
  final int? width;
  final int? height;
  final int? screenWidth;
  final int? screenHeight;
  final List<Map<String, dynamic>> marks;
  final List<Map<String, dynamic>> lines;
  final String? note;

  const ScreenCaptureResult({
    required this.ok,
    this.code,
    this.imageBase64,
    this.mimeType = 'image/jpeg',
    this.width,
    this.height,
    this.screenWidth,
    this.screenHeight,
    this.marks = const [],
    this.lines = const [],
    this.note,
  });

  factory ScreenCaptureResult.fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) {
      return const ScreenCaptureResult(ok: false, code: 'capture_failed');
    }
    return ScreenCaptureResult(
      ok: map['ok'] == true,
      code: map['code']?.toString(),
      imageBase64: map['image']?.toString(),
      mimeType: map['mime']?.toString() ?? 'image/jpeg',
      width: (map['width'] as num?)?.toInt(),
      height: (map['height'] as num?)?.toInt(),
      screenWidth: (map['screenWidth'] as num?)?.toInt(),
      screenHeight: (map['screenHeight'] as num?)?.toInt(),
      marks:
          (map['marks'] as List?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          const [],
      lines:
          (map['lines'] as List?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          const [],
      note: map['note']?.toString(),
    );
  }

  String? get imageDataUrl =>
      imageBase64 == null ? null : 'data:$mimeType;base64,$imageBase64';

  /// User/LLM-facing error text. Never includes screen content.
  String get errorMessage {
    switch (code) {
      case 'permission_missing':
        return 'Chưa có quyền chụp màn hình. Hãy cấp quyền trong Settings → Screen capture (MediaProjection).';
      case 'capture_blocked':
        return 'Màn hình bị chặn chụp (FLAG_SECURE). Không thể xem nội dung này.';
      case 'capture_failed':
        return 'Không chụp được màn hình. Thử lại hoặc mở lại PrivateAgent.';
      case 'ocr_failed':
        return 'OCR thất bại. Thử lại với vùng nhỏ hơn.';
      case 'not_supported':
        return 'Bản build này không hỗ trợ chụp màn hình MediaProjection.';
      default:
        return 'Không lấy được nội dung màn hình.';
    }
  }

  /// Compact JSON list of `{text, bounds}` lines in real screen coordinates.
  String formatOcr() {
    if (lines.isEmpty) {
      return '[]${note == null ? '' : '\n$note'}';
    }
    final buffer = StringBuffer('[');
    buffer.write(lines.map(jsonEncode).join(','));
    buffer.write(']');
    buffer.write('\nTọa độ là tọa độ màn hình thật [left,top,right,bottom].');
    if (lines.length >= 150) {
      buffer.write('\n(Đã giới hạn 150 dòng, có thể còn chữ khác.)');
    }
    return buffer.toString();
  }
}

/// Dart bridge to the native MediaProjection capture and ML Kit OCR.
class ScreenCaptureService {
  static const MethodChannel _channel = MethodChannel(
    'com.privateagent/screen_capture',
  );

  Future<bool> hasPermission() async {
    try {
      return await _channel.invokeMethod<bool>('hasPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Shows Android's screen-capture consent dialog. Must be called while an
  /// activity is in the foreground.
  Future<bool> requestPermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> releasePermission() async {
    try {
      await _channel.invokeMethod('releasePermission');
    } catch (_) {
      // Nothing to release on unsupported builds.
    }
  }

  Future<ScreenCaptureResult> getImage({
    List<int>? region,
    bool withMarks = false,
  }) async {
    return _invokeCapture('getImage', {
      'region': region,
      'with_marks': withMarks,
    });
  }

  Future<ScreenCaptureResult> getOcr({List<int>? region}) async {
    return _invokeCapture('getOcr', {'region': region});
  }

  Future<ScreenCaptureResult> _invokeCapture(
    String method,
    Map<String, Object?> arguments,
  ) async {
    try {
      final raw = await _channel.invokeMethod<Map>(method, arguments);
      return ScreenCaptureResult.fromMap(raw);
    } on PlatformException catch (e) {
      return ScreenCaptureResult(ok: false, code: e.code);
    } on MissingPluginException {
      return const ScreenCaptureResult(ok: false, code: 'not_supported');
    }
  }
}
