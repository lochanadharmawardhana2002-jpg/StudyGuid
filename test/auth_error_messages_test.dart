import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studygrid/services/auth_service.dart';

void main() {
  group('friendlyAuthErrorMessage', () {
    test('explains Firebase setup and disabled provider errors', () {
      final configurationError = friendlyAuthErrorMessage(
        FirebaseAuthException(code: 'configuration-not-found'),
      );
      final providerError = friendlyAuthErrorMessage(
        FirebaseAuthException(code: 'operation-not-allowed'),
      );

      expect(configurationError, contains('Firebase console'));
      expect(configurationError, contains('Email/Password'));
      expect(providerError, contains('disabled'));
      expect(providerError, contains('Sign-in method'));
    });

    test('recognizes native CONFIGURATION_NOT_FOUND under unknown', () {
      final message = friendlyAuthErrorMessage(
        FirebaseAuthException(
          code: 'unknown',
          message: 'An internal error has occurred. [ CONFIGURATION_NOT_FOUND ]',
        ),
      );

      expect(message, contains('Firebase console'));
      expect(message, contains('Email/Password'));
    });

    test('gives actionable guidance for common authentication failures', () {
      const expectedText = {
        'email-already-in-use': 'Sign in',
        'invalid-email': 'valid email',
        'weak-password': 'stronger password',
        'invalid-credential': 'incorrect',
        'user-not-found': 'incorrect',
        'wrong-password': 'incorrect',
        'user-disabled': 'disabled',
        'too-many-requests': 'Wait',
        'network-request-failed': 'internet connection',
      };

      for (final entry in expectedText.entries) {
        final message = friendlyAuthErrorMessage(
          FirebaseAuthException(code: entry.key),
        );
        expect(message, contains(entry.value), reason: entry.key);
      }
    });

    test(
      'unknown errors expose the Firebase code but not raw backend text',
      () {
        final message = friendlyAuthErrorMessage(
          FirebaseAuthException(
            code: 'unrecognized-code',
            message: 'internal backend details',
          ),
        );

        expect(message, contains('unrecognized-code'));
        expect(message, isNot(contains('internal backend details')));
      },
    );
  });
}
