import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../app/config/app_config.dart';

class CloudinaryUploadResult {
  final String secureUrl;
  final String publicId;
  final int bytes;
  final String format;

  const CloudinaryUploadResult({
    required this.secureUrl,
    required this.publicId,
    required this.bytes,
    required this.format,
  });
}

class CloudinaryUploadException implements Exception {
  final String message;
  final int? statusCode;

  const CloudinaryUploadException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class CloudinarySignedParams {
  final String signature;
  final String timestamp;
  final String apiKey;
  final String cloudName;
  final String? folder;
  final String? publicId;

  const CloudinarySignedParams({
    required this.signature,
    required this.timestamp,
    required this.apiKey,
    required this.cloudName,
    this.folder,
    this.publicId,
  });
}

typedef CloudinarySignCallback = Future<CloudinarySignedParams> Function({
  required String folder,
  String? publicId,
});

/// Cross-platform Cloudinary upload and CDN image URL delivery service.
/// Works seamlessly on Android, iOS, and Flutter Web without `dart:io`.
class CloudinaryService {
  static final CloudinaryService _instance = CloudinaryService._internal();
  factory CloudinaryService() => _instance;
  CloudinaryService._internal();

  String get cloudName => AppConfig.cloudinaryCloudName;

  /// Computes a Cloudinary Upload API v1_1 SHA-1 signature for server/unit verification.
  static String computeSignature({
    required Map<String, String> params,
    required String apiSecret,
  }) {
    final entries = params.entries
        .where((e) => e.value.isNotEmpty)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final serialized = entries.map((e) => '${e.key}=${e.value}').join('&');
    final digest = sha1.convert(utf8.encode('$serialized$apiSecret'));
    return digest.toString();
  }

  /// Uploads raw image bytes (`jpg`, `png`, `webp`) via HTTPS multipart POST.
  Future<CloudinaryUploadResult> uploadImage(
    Uint8List bytes, {
    required String folder,
    String? fileName,
    String fileExtension = 'jpg',
    String? uploadPreset,
    CloudinarySignCallback? signUpload,
    http.Client Function()? httpClientFactory,
  }) async {
    if (bytes.isEmpty) {
      throw const CloudinaryUploadException('Selected image file is empty.');
    }

    final cleanExt = fileExtension.toLowerCase().replaceAll('.', '');
    final safeExt = switch (cleanExt) {
      'png' => 'png',
      'webp' => 'webp',
      _ => 'jpg',
    };
    final effectiveFileName =
        fileName ?? 'roadix_${DateTime.now().millisecondsSinceEpoch}.$safeExt';

    String targetCloud = cloudName;
    final fields = <String, String>{};

    if (signUpload != null) {
      final signed = await signUpload(folder: folder);
      if (signed.signature.trim().isEmpty ||
          signed.apiKey.trim().isEmpty ||
          signed.timestamp.trim().isEmpty) {
        throw const CloudinaryUploadException(
          'Cloudinary signature payload is incomplete.',
        );
      }
      targetCloud = signed.cloudName.trim().isNotEmpty
          ? signed.cloudName.trim()
          : targetCloud;
      fields['api_key'] = signed.apiKey.trim();
      fields['timestamp'] = signed.timestamp.trim();
      fields['signature'] = signed.signature.trim();
      fields['folder'] = (signed.folder ?? folder).trim();
      if (signed.publicId != null && signed.publicId!.trim().isNotEmpty) {
        fields['public_id'] = signed.publicId!.trim();
      }
    } else {
      final effectivePreset =
          (uploadPreset ?? AppConfig.cloudinaryUploadPreset).trim();
      if (effectivePreset.isNotEmpty) {
        fields['upload_preset'] = effectivePreset;
        fields['folder'] = folder;
      } else {
        final signed = await _requestEdgeSignature(folder: folder);
        targetCloud = signed.cloudName.trim().isNotEmpty
            ? signed.cloudName.trim()
            : targetCloud;
        fields['api_key'] = signed.apiKey.trim();
        fields['timestamp'] = signed.timestamp.trim();
        fields['signature'] = signed.signature.trim();
        fields['folder'] = (signed.folder ?? folder).trim();
        if (signed.publicId != null && signed.publicId!.trim().isNotEmpty) {
          fields['public_id'] = signed.publicId!.trim();
        }
      }
    }

    if (targetCloud.isEmpty) {
      throw const CloudinaryUploadException(
        'CLOUDINARY_CLOUD_NAME is not configured.',
      );
    }

    final uri =
        Uri.parse('https://api.cloudinary.com/v1_1/$targetCloud/image/upload');
    final request = http.MultipartRequest('POST', uri)..fields.addAll(fields);
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: effectiveFileName,
      ),
    );

    final client = (httpClientFactory ?? http.Client.new)();
    try {
      final streamed = await client.send(request).timeout(const Duration(seconds: 25));
      final respBody = await streamed.stream.bytesToString();
      Map<String, dynamic>? decoded;
      try {
        final raw = jsonDecode(respBody);
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {}

      if (streamed.statusCode >= 200 && streamed.statusCode < 300) {
        final secureUrl = decoded?['secure_url']?.toString().trim() ?? '';
        if (secureUrl.isEmpty) {
          throw const CloudinaryUploadException(
            'Cloudinary upload succeeded without returning secure_url.',
          );
        }
        return CloudinaryUploadResult(
          secureUrl: secureUrl,
          publicId: decoded?['public_id']?.toString() ?? '',
          bytes: (decoded?['bytes'] as num?)?.toInt() ?? bytes.length,
          format: decoded?['format']?.toString() ?? safeExt,
        );
      }

      final errorObj = decoded?['error'];
      final errorMsg = (errorObj is Map ? errorObj['message']?.toString() : null) ??
          'Cloudinary upload failed (HTTP ${streamed.statusCode}).';
      throw CloudinaryUploadException(
        errorMsg,
        statusCode: streamed.statusCode,
      );
    } on CloudinaryUploadException {
      rethrow;
    } catch (e) {
      throw CloudinaryUploadException(
        'Could not reach Cloudinary upload service: $e',
      );
    } finally {
      client.close();
    }
  }

  Future<CloudinarySignedParams> _requestEdgeSignature({
    required String folder,
  }) async {
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentSession == null) {
        throw const CloudinaryUploadException(
          'Cloudinary upload requires sign-in or CLOUDINARY_UPLOAD_PRESET configuration.',
        );
      }
      final resp = await client.functions.invoke(
        'cloudinary-sign',
        body: {'folder': folder},
      );
      final data = resp.data;
      if (resp.status >= 200 && resp.status < 300 && data is Map) {
        final signature = data['signature']?.toString() ?? '';
        final timestamp = data['timestamp']?.toString() ?? '';
        final apiKey = data['api_key']?.toString() ?? AppConfig.cloudinaryApiKey;
        final cloud = data['cloud_name']?.toString() ?? cloudName;
        if (signature.isEmpty || timestamp.isEmpty || apiKey.isEmpty) {
          throw const CloudinaryUploadException(
            'Cloudinary signing function returned incomplete credentials.',
          );
        }
        return CloudinarySignedParams(
          signature: signature,
          timestamp: timestamp,
          apiKey: apiKey,
          cloudName: cloud,
          folder: data['folder']?.toString() ?? folder,
        );
      }
      final err = (data is Map ? data['error']?.toString() : null) ??
          'Cloudinary signing unavailable (HTTP ${resp.status}).';
      throw CloudinaryUploadException(err, statusCode: resp.status);
    } on CloudinaryUploadException {
      rethrow;
    } catch (e) {
      throw CloudinaryUploadException(
        'Cloudinary upload failed: signing Edge Function unavailable ($e).',
      );
    }
  }

  String getImageUrl(
    String publicIdOrPath, {
    int? width,
    int? height,
    String crop = 'fill',
    String format = 'auto',
    String quality = 'auto',
  }) {
    final cName = cloudName;
    if (cName.isEmpty || publicIdOrPath.isEmpty) return '';

    final transforms = <String>[
      if (format.isNotEmpty) 'f_$format',
      if (quality.isNotEmpty) 'q_$quality',
      if (width != null && width > 0) 'w_$width',
      if (height != null && height > 0) 'h_$height',
      if (crop.isNotEmpty && (width != null || height != null)) 'c_$crop',
    ];

    final transformSegment =
        transforms.isNotEmpty ? '${transforms.join(',')}/' : '';
    final cleanPath = publicIdOrPath.startsWith('/')
        ? publicIdOrPath.substring(1)
        : publicIdOrPath;

    return 'https://res.cloudinary.com/$cName/image/upload/$transformSegment$cleanPath';
  }

  String getBrandLogoUrl(String brand, {int size = 128}) {
    final normalized = _normalizeBrandKey(brand);
    return getImageUrl('roadix/brands/${normalized}_logo.png',
        width: size, height: size, crop: 'fit');
  }

  String getVehicleImageUrl(String vehicleType, {int size = 256}) {
    final normalized = _normalizeVehicleKey(vehicleType);
    return getImageUrl('roadix/vehicles/$normalized.png',
        width: size, height: size, crop: 'fit');
  }

  String getServiceCategoryImageUrl(String category, {int size = 256}) {
    final normalized = _normalizeCategoryKey(category);
    return getImageUrl('roadix/services/$normalized.png',
        width: size, height: size, crop: 'fit');
  }

  static String getLocalAssetFallback(String identifier) {
    final key = identifier.toLowerCase().trim();
    if (key.contains('google')) return 'assets/images/google_logo.png';
    if (key.contains('bkash')) return 'assets/images/bkash_logo.png';
    if (key.contains('nagad')) return 'assets/images/nagad_logo.png';
    if (key.contains('upay')) return 'assets/images/upay_logo.png';
    if (key.contains('rocket') || key.contains('dbbl')) {
      return 'assets/images/rocket_logo.png';
    }
    if (key.contains('nexuspay') || key.contains('nexus')) {
      return 'assets/images/nexuspay_logo.png';
    }
    if (key.contains('ucash')) return 'assets/images/ucash_logo.png';
    if (key.contains('sedan') || key.contains('car')) {
      return 'assets/images/sedan.png';
    }
    if (key.contains('suv')) return 'assets/images/suv.png';
    if (key.contains('motorcycle') || key.contains('bike')) {
      return 'assets/images/motorcycle.png';
    }
    if (key.contains('commercial') ||
        key.contains('truck') ||
        key.contains('microbus')) {
      return 'assets/images/commercial.png';
    }
    return 'assets/images/logo.png';
  }

  static String _normalizeBrandKey(String brand) {
    final lower = brand.toLowerCase().trim();
    if (lower.contains('google')) return 'google';
    if (lower.contains('bkash')) return 'bkash';
    if (lower.contains('nagad')) return 'nagad';
    if (lower.contains('rocket') || lower.contains('dbbl')) return 'rocket';
    if (lower.contains('upay')) return 'upay';
    if (lower.contains('nexuspay') || lower.contains('nexus')) return 'nexuspay';
    if (lower.contains('ucash')) return 'ucash';
    return lower;
  }

  static String _normalizeVehicleKey(String vehicleType) {
    final lower = vehicleType.toLowerCase();
    if (lower.contains('suv')) return 'suv';
    if (lower.contains('motorcycle') || lower.contains('bike')) {
      return 'motorcycle';
    }
    if (lower.contains('commercial') || lower.contains('microbus')) {
      return 'commercial';
    }
    return 'sedan';
  }

  static String _normalizeCategoryKey(String category) {
    final lower = category.toLowerCase();
    if (lower.contains('tire') || lower.contains('wheel')) return 'flat_tire';
    if (lower.contains('battery') || lower.contains('jumpstart')) {
      return 'battery';
    }
    if (lower.contains('engine') || lower.contains('overheat')) return 'engine';
    if (lower.contains('fuel')) return 'fuel';
    if (lower.contains('tow')) return 'towing';
    return 'general';
  }
}
