import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/core/network/ai_failure.dart';

void main() {
  test(
    'classifies Worker and upstream failures without retaining raw bodies',
    () {
      for (final (status, code, kind) in [
        (401, 'unauthorized', AiFailureKind.authentication),
        (403, 'unauthorized', AiFailureKind.authentication),
        (502, 'upstream_authentication_failed', AiFailureKind.authentication),
        (429, 'rate_limited', AiFailureKind.quota),
        (503, 'upstream_quota_exceeded', AiFailureKind.quota),
        (504, 'upstream_timeout', AiFailureKind.timeout),
        (502, 'upstream_response_invalid', AiFailureKind.invalidResponse),
        (502, 'upstream_metadata_invalid', AiFailureKind.invalidMetadata),
        (503, 'service_not_configured', AiFailureKind.server),
        (502, 'upstream_request_failed', AiFailureKind.server),
      ]) {
        final failure = AiHttpException.fromResponse(
          status,
          '{"error":"$code"}',
        );
        expect(failure.kind, kind);
        expect(failure.statusCode, status);
        expect(failure.workerCode, code);
      }
      final malformed = AiHttpException.fromResponse(503, '<secret>');
      expect(malformed.kind, AiFailureKind.server);
      expect(malformed.workerCode, isNull);
    },
  );
}
