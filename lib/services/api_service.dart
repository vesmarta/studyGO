import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'firestore_refs.dart';
import 'legacy_ai_backend.dart';

/// Auth + profile service backed by Firebase Auth and Firestore.
class ApiService {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  // ── Auth ──────────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> register({
    required String name,
    required String phone,
    required String email,
    required String password,
  }) async {
    if (!RegExp(r'^[2459]\d{7}$').hasMatch(phone)) {
      return {'success': false, 'message': 'Invalid phone number format'};
    }
    if (!RegExp(
      r'^(?=.*[A-Z])(?=.*[a-z])(?=.*[-*?@]).{8,}$',
    ).hasMatch(password)) {
      return {
        'success': false,
        'message': 'Password does not meet requirements',
      };
    }
    try {
      final cred = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      final user = cred.user!;
      await user.updateDisplayName(name);

      await FirestoreRefs.db.collection('users').doc(user.uid).set({
        'name': name,
        'email': email,
        'phone': phone,
        'avatar': null,
        'created_at': DateTime.now(),
      });

      // Best-effort: a failed send must not fail the registration itself.
      var verificationSent = true;
      try {
        await user.sendEmailVerification();
      } catch (_) {
        verificationSent = false;
      }

      await LegacyAiBackend.syncSession(
        name: name,
        email: email,
        password: password,
        phone: phone,
      );

      return {
        'success': true,
        'uid': user.uid,
        'emailVerified': false,
        'verificationEmailSent': verificationSent,
      };
    } on FirebaseAuthException catch (e) {
      return {'success': false, 'message': _authMessage(e)};
    } catch (_) {
      return {'success': false, 'message': 'Something went wrong'};
    }
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    try {
      final cred = await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      final user = cred.user!;
      await _ensureUserDoc(user);

      // Load the authoritative emailVerified flag (token may be stale).
      var verified = user.emailVerified;
      try {
        await user.reload();
        verified = _auth.currentUser?.emailVerified ?? verified;
      } catch (_) {}

      await LegacyAiBackend.syncSession(
        name: user.displayName ?? '',
        email: email,
        password: password,
      );

      return {'success': true, 'uid': user.uid, 'emailVerified': verified};
    } on FirebaseAuthException catch (e) {
      return {'success': false, 'message': _authMessage(e)};
    } on SocketException {
      return {'success': false, 'message': 'No internet connection'};
    } catch (_) {
      return {'success': false, 'message': 'Something went wrong'};
    }
  }

  Future<Map<String, dynamic>> logout() async {
    await _auth.signOut();
    await LegacyAiBackend.clearSession();
    return {'success': true};
  }

  /// Sends Firebase's password-reset email. Always reports success so the
  /// screen does not leak whether an account exists.
  Future<Map<String, dynamic>> sendPasswordReset(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email);
      return {'success': true};
    } on FirebaseAuthException catch (e) {
      if (e.code == 'invalid-email') {
        return {'success': false, 'message': 'Invalid email address'};
      }
      return {'success': false, 'message': _authMessage(e)};
    } catch (_) {
      return {'success': false, 'message': 'Network error'};
    }
  }

  // ── Email verification ────────────────────────────────────────────────────

  String? get currentEmail => _auth.currentUser?.email;

  /// Re-sends the Firebase verification link to the signed-in user.
  Future<Map<String, dynamic>> sendVerificationEmail() async {
    final user = _auth.currentUser;
    if (user == null) {
      return {'success': false, 'message': 'Not authenticated'};
    }
    try {
      await user.sendEmailVerification();
      return {'success': true};
    } on FirebaseAuthException catch (e) {
      if (e.code == 'too-many-requests') {
        return {
          'success': false,
          'message': 'Too many requests. Wait a minute, then try again.',
        };
      }
      return {'success': false, 'message': _authMessage(e)};
    } catch (_) {
      return {
        'success': false,
        'message': 'Could not send the verification email. Check your connection.',
      };
    }
  }

  /// Reloads the Firebase user and reports whether the email is verified.
  Future<Map<String, dynamic>> checkEmailVerified() async {
    final user = _auth.currentUser;
    if (user == null) {
      return {'success': false, 'message': 'Not authenticated'};
    }
    try {
      await user.reload();
      final verified = _auth.currentUser?.emailVerified ?? false;
      if (verified) {
        // Refresh the ID token so Firestore rules see email_verified == true
        // immediately instead of waiting for the cached token to expire.
        try {
          await user.getIdToken(true);
        } catch (_) {}
      }
      return {'success': true, 'verified': verified};
    } catch (_) {
      return {
        'success': false,
        'message': 'Could not check verification. Check your connection.',
      };
    }
  }

  // ── Profile ───────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> getProfile() async {
    final user = _auth.currentUser;
    if (user == null) {
      return {'success': false, 'message': 'Not authenticated'};
    }
    try {
      await _ensureUserDoc(user);
      final snap = await FirestoreRefs.userDoc.get();
      final data = snap.data() ?? {};
      return {
        'success': true,
        'name': data['name'] ?? user.displayName ?? '',
        'email': data['email'] ?? user.email ?? '',
        'phone': data['phone'] ?? '',
        'avatar': data['avatar'],
      };
    } catch (_) {
      return {'success': false, 'message': 'Network error'};
    }
  }

  Future<Map<String, dynamic>> updateProfile({
    required String name,
    required String email,
    String? phone,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      return {'success': false, 'message': 'Not authenticated'};
    }
    try {
      final emailChanged = email != user.email;
      if (emailChanged) {
        // Firebase requires the new address to be verified before switching.
        await user.verifyBeforeUpdateEmail(email);
      }
      await user.updateDisplayName(name);
      await FirestoreRefs.userDoc.update({
        'name': name,
        if (!emailChanged) 'email': email,
        'phone': phone,
      });
      return {
        'success': true,
        if (emailChanged)
          'message': 'Check $email to confirm the address change',
      };
    } on FirebaseAuthException catch (e) {
      return {'success': false, 'message': _authMessage(e)};
    } catch (_) {
      return {'success': false, 'message': 'Network error'};
    }
  }

  Future<Map<String, dynamic>> uploadAvatar({
    required String filePath,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      return {'success': false, 'message': 'Not authenticated'};
    }
    try {
      final ext = filePath.contains('.')
          ? filePath.split('.').last.toLowerCase()
          : 'jpg';
      final mime = ext == 'png' ? 'image/png' : 'image/jpeg';
      final bytes = await File(filePath).readAsBytes();
      final dataUrl = 'data:$mime;base64,${base64Encode(bytes)}';
      if (dataUrl.length > 700000) {
        return {'success': false, 'message': 'Image is too large'};
      }
      await FirestoreRefs.userDoc.update({'avatar': dataUrl});
      return {'success': true, 'avatar': dataUrl};
    } catch (_) {
      return {'success': false, 'message': 'Network error'};
    }
  }

  Future<Map<String, dynamic>> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final user = _auth.currentUser;
    if (user == null || user.email == null) {
      return {'success': false, 'message': 'Not authenticated'};
    }
    try {
      final credential = EmailAuthProvider.credential(
        email: user.email!,
        password: currentPassword,
      );
      await user.reauthenticateWithCredential(credential);
      await user.updatePassword(newPassword);
      return {'success': true};
    } on FirebaseAuthException catch (e) {
      return {'success': false, 'message': _authMessage(e)};
    } catch (_) {
      return {'success': false, 'message': 'Network error'};
    }
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  /// Best-effort: Firestore rules deny this for unverified users, which must
  /// not break login.
  Future<void> _ensureUserDoc(User user) async {
    try {
      final snap = await FirestoreRefs.userDoc.get();
      if (snap.exists) return;
      await FirestoreRefs.db.collection('users').doc(user.uid).set({
        'name': user.displayName ?? '',
        'email': user.email ?? '',
        'phone': null,
        'avatar': null,
        'created_at': DateTime.now(),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  String _authMessage(FirebaseAuthException e) {
    return switch (e.code) {
      'email-already-in-use' => 'This email is already registered',
      'invalid-email' => 'Invalid email address',
      'weak-password' => 'Password is too weak',
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' => 'Invalid email or password',
      'too-many-requests' => 'Too many attempts, try again later',
      'network-request-failed' => 'No internet connection',
      'requires-recent-login' => 'Please log in again to continue',
      _ => e.message ?? 'Authentication failed',
    };
  }
}
