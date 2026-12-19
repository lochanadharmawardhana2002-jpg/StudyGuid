import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class AuthService {
  AuthService({FirebaseAuth? firebaseAuth})
    : _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance;

  final FirebaseAuth _firebaseAuth;

  User? get currentUser => _firebaseAuth.currentUser;

  Stream<User?> get authStateChanges => _firebaseAuth.authStateChanges();

  Future<void> signIn(String email, String password) => _runAuthRequest(
    'sign-in',
    () => _firebaseAuth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    ),
  );

  Future<void> signUp(String email, String password) => _runAuthRequest(
    'sign-up',
    () => _firebaseAuth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    ),
  );

  Future<void> signOut() => _firebaseAuth.signOut();

  Future<void> _runAuthRequest(
    String operation,
    Future<UserCredential> Function() request,
  ) async {
    try {
      await request();
    } on FirebaseAuthException catch (error, stackTrace) {
      debugPrint('[StudyGridAuth] FirebaseAuthException ($operation)');
      debugPrint('[StudyGridAuth] code=${error.code}');
      debugPrint('[StudyGridAuth] message=${error.message ?? '(none)'}');
      debugPrint('[StudyGridAuth] plugin=${error.plugin}');
      debugPrint('[StudyGridAuth] exception=$error');
      debugPrintStack(
        label: '[StudyGridAuth] stack trace',
        stackTrace: stackTrace,
      );
      Error.throwWithStackTrace(error, stackTrace);
    }
  }
}

String friendlyAuthErrorMessage(FirebaseAuthException error) {
  switch (_effectiveAuthCode(error)) {
    case 'configuration-not-found':
      return 'Firebase Authentication is not configured for this project. '
          'Enable Authentication and the Email/Password provider in the '
          'Firebase console.';
    case 'operation-not-allowed':
      return 'Email and password sign-in is disabled for this project. '
          'Enable the Email/Password provider in Firebase Console → '
          'Authentication → Sign-in method.';
    case 'email-already-in-use':
      return 'An account already uses this email. Sign in or use another '
          'email address.';
    case 'invalid-email':
      return 'Enter a valid email address.';
    case 'weak-password':
      return 'Choose a stronger password (at least 6 characters).';
    case 'user-not-found':
    case 'wrong-password':
    case 'invalid-credential':
      return 'The email or password is incorrect. Check your details or reset '
          'your password.';
    case 'user-disabled':
      return 'This account has been disabled. Contact the app administrator.';
    case 'too-many-requests':
      return 'Too many authentication attempts. Wait a little while, then try '
          'again.';
    case 'network-request-failed':
      return 'Could not connect to Firebase. Check your internet connection '
          'and try again. Your local study data is still available.';
    case 'app-not-authorized':
    case 'invalid-api-key':
    case 'project-not-found':
    case 'api-key-not-valid':
      return 'Firebase rejected this app configuration. Verify the Android '
          'app registration and Firebase options.';
    case 'account-exists-with-different-credential':
      return 'An account with this email uses a different sign-in method. '
          'Use that method to sign in.';
    case 'requires-recent-login':
      return 'Sign in again before retrying this account operation.';
    default:
      return 'Authentication failed (Firebase code: ${error.code}). '
          'Check the VS Code Debug Console for details.';
  }
}

String _effectiveAuthCode(FirebaseAuthException error) {
  if (error.code != 'unknown') return error.code;

  final nativeCode = RegExp(
    r'\[\s*([A-Z][A-Z0-9_]*)',
  ).firstMatch(error.message ?? '')?.group(1);
  const nativeCodeMap = {
    'CONFIGURATION_NOT_FOUND': 'configuration-not-found',
    'OPERATION_NOT_ALLOWED': 'operation-not-allowed',
    'EMAIL_EXISTS': 'email-already-in-use',
    'INVALID_EMAIL': 'invalid-email',
    'WEAK_PASSWORD': 'weak-password',
    'EMAIL_NOT_FOUND': 'user-not-found',
    'INVALID_PASSWORD': 'wrong-password',
    'INVALID_LOGIN_CREDENTIALS': 'invalid-credential',
    'TOO_MANY_ATTEMPTS_TRY_LATER': 'too-many-requests',
    'USER_DISABLED': 'user-disabled',
    'NETWORK_REQUEST_FAILED': 'network-request-failed',
    'API_KEY_INVALID': 'invalid-api-key',
    'PROJECT_NOT_FOUND': 'project-not-found',
  };
  return nativeCodeMap[nativeCode] ?? error.code;
}
