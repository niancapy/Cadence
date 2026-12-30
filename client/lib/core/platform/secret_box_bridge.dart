import 'dart:convert';

import 'package:flutter/services.dart';

final class SecretBoxBridge {
  const SecretBoxBridge({
    MethodChannel channel = const MethodChannel('cadence/secret_box'),
  }) : _channel = channel;

  final MethodChannel _channel;
  static const _version = 'v1:';

  Future<String> seal(String plaintext) async {
    _checkPlaintext(plaintext);
    final ciphertext = await _invoke('seal', {'plaintext': plaintext});
    _checkCiphertext(ciphertext);
    return '$_version$ciphertext';
  }

  Future<String> unseal(String sealed) async {
    if (!sealed.startsWith(_version)) throw StateError('Secret storage failed');
    final ciphertext = sealed.substring(_version.length);
    _checkCiphertext(ciphertext);
    final plaintext = await _invoke('unseal', {'ciphertext': ciphertext});
    _checkPlaintext(plaintext);
    return plaintext;
  }

  static void _checkPlaintext(String value) {
    if (value.length > 65536 || utf8.encode(value).length > 65536) {
      throw StateError('Secret storage failed');
    }
  }

  static void _checkCiphertext(String value) {
    try {
      if (value.isNotEmpty && base64Encode(base64Decode(value)) == value) {
        return;
      }
    } on FormatException {
      // The decoder's exception includes the input.
      throw StateError('Secret storage failed');
    }
    throw StateError('Secret storage failed');
  }

  Future<String> _invoke(String method, Map<String, String> arguments) async {
    try {
      final value = await _channel.invokeMethod<Object?>(method, arguments);
      if (value is String) return value;
    } on MissingPluginException {
      throw StateError('Secret storage unavailable');
    } on Exception {
      throw StateError('Secret storage failed');
    }
    throw StateError('Secret storage failed');
  }
}
