import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Developer-only password recovery.
///
/// The recovery code itself is NOT stored anywhere in the app - only this salted,
/// 60,000-round SHA-256 hash of it, which cannot be turned back into the code.
/// Whoever knows the code can reset the login password from the login screen
/// ("Forgot password?"). Keep the code private.
class Recovery {
  static const _salt = '2cc178d336afedf80be2116585575689';
  static const _hash = '7756a4f4cb281e150f647cfc3121e8b9187defa304e19c6ba84a420f928e3eee';
  static const _rounds = 60000;

  static String _normalize(String s) =>
      s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static String _digest(String code) {
    final saltBytes = utf8.encode(_salt);
    List<int> h = utf8.encode('$_salt:$code');
    for (var i = 0; i < _rounds; i++) {
      h = sha256.convert([...h, ...saltBytes]).bytes;
    }
    return h.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// True when [input] is the correct recovery code (dashes/case ignored).
  static bool verify(String input) {
    final code = _normalize(input);
    if (code.length != 24) return false;
    final a = _digest(code);
    // constant-time style comparison
    var diff = a.length ^ _hash.length;
    for (var i = 0; i < a.length && i < _hash.length; i++) {
      diff |= a.codeUnitAt(i) ^ _hash.codeUnitAt(i);
    }
    return diff == 0;
  }
}
