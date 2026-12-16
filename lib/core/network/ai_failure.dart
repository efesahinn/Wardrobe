import 'dart:convert';

import 'package:flutter/foundation.dart';

enum AiFailureKind {
  authentication,
  quota,
  timeout,
  network,
  invalidResponse,
  invalidMetadata,
  server,
}

class AiHttpException implements Exception {
  const AiHttpException(this.kind, this.statusCode, this.workerCode);

  final AiFailureKind kind;
  final int statusCode;
  final String? workerCode;

  factory AiHttpException.fromResponse(int statusCode, String body) {
    String? code;
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map<String, dynamic> && parsed['error'] is String) {
        final candidate = parsed['error'] as String;
        if (RegExp(r'^[a-z_]{1,64}$').hasMatch(candidate)) code = candidate;
      }
    } on FormatException {
      // The status is still useful when a proxy returns a non-JSON body.
    }
    final kind = switch (code) {
      'unauthorized' ||
      'upstream_authentication_failed' => AiFailureKind.authentication,
      'rate_limited' || 'upstream_quota_exceeded' => AiFailureKind.quota,
      'upstream_timeout' => AiFailureKind.timeout,
      'upstream_response_invalid' => AiFailureKind.invalidResponse,
      'upstream_metadata_invalid' ||
      'invalid_stylist_request' ||
      'invalid_image' ||
      'image_signature_mismatch' ||
      'image_too_large' => AiFailureKind.invalidMetadata,
      _ when statusCode == 401 || statusCode == 403 =>
        AiFailureKind.authentication,
      _ when statusCode == 429 => AiFailureKind.quota,
      _ when statusCode == 504 => AiFailureKind.timeout,
      _ => AiFailureKind.server,
    };
    return AiHttpException(kind, statusCode, code);
  }
}

void logAiFailure(
  String feature,
  AiFailureKind kind, {
  int? statusCode,
  String? workerCode,
  int? elapsedMs,
}) {
  if (!kDebugMode) return;
  final safeCode =
      workerCode != null && RegExp(r'^[a-z_]{1,64}$').hasMatch(workerCode)
      ? workerCode
      : null;
  debugPrint(
    'ai_failure feature=$feature kind=${kind.name}'
    '${statusCode == null ? '' : ' status=$statusCode'}'
    '${safeCode == null ? '' : ' code=$safeCode'}'
    '${elapsedMs == null ? '' : ' elapsedMs=$elapsedMs'}',
  );
}

void logAiFallback(String feature, String reason, {int? elapsedMs}) {
  if (kDebugMode) {
    debugPrint(
      'ai_fallback feature=$feature reason=$reason'
      '${elapsedMs == null ? '' : ' elapsedMs=$elapsedMs'}',
    );
  }
}

void logAiCompletion(String feature, int elapsedMs) {
  if (kDebugMode) {
    debugPrint('ai_completed feature=$feature elapsedMs=$elapsedMs');
  }
}
