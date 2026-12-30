import 'package:cadence_client/core/platform/secret_box_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/secret_box');
  const bridge = SecretBoxBridge(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const clear = '密文测试🔑';
  const encrypted = 'AQIDBA==';
  final failed = throwsA(isA<StateError>()
      .having((e) => e.message, 'message', 'Secret storage failed'));

  test('default channel uses the native wire format and versions only storage',
      () async {
    const native = SecretBoxBridge();
    messenger.setMockMethodCallHandler(
        const MethodChannel('cadence/secret_box'), (call) async {
      switch (call.method) {
        case 'seal':
          expect(call.arguments, {'plaintext': clear});
          return encrypted;
        case 'unseal':
          expect(call.arguments, {'ciphertext': encrypted});
          return clear;
        default:
          fail('Unexpected method');
      }
    });
    final sealed = await native.seal(clear);
    expect(sealed, 'v1:$encrypted');
    expect(await native.unseal(sealed), clear);
  });

  test(
      'validates version, standard base64 and UTF-8 size before calling native',
      () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      return encrypted;
    });
    for (final value in [
      encrypted,
      'v2:$encrypted',
      'v1:',
      'v1:!bad',
      'v1:AA-_',
      'v1:AB==',
      'v1:YQ'
    ]) {
      await expectLater(bridge.unseal(value), failed);
    }
    final limit = '🔑' * 16384;
    await expectLater(bridge.seal('$limit!'), failed);
    expect(calls, 0);
    expect(await bridge.seal(limit), 'v1:$encrypted');
  });

  test('a missing handler reports unavailable on both operations', () async {
    messenger.setMockMethodCallHandler(
        channel, (call) async => throw MissingPluginException(clear));
    final unavailable = throwsA(isA<StateError>()
        .having((e) => e.message, 'message', 'Secret storage unavailable'));
    await expectLater(bridge.seal(clear), unavailable);
    await expectLater(bridge.unseal('v1:$encrypted'), unavailable);
  });

  test('platform errors never echo plaintext or ciphertext', () async {
    messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(
            code: clear, message: encrypted, details: call.arguments));
    for (final operation in [
      () => bridge.seal(clear),
      () => bridge.unseal('v1:$encrypted')
    ]) {
      await expectLater(
          operation(),
          throwsA(isA<StateError>()
              .having((e) => e.message, 'message', 'Secret storage failed')
              .having((e) => e.toString(), 'error',
                  isNot(anyOf(contains(clear), contains(encrypted))))));
    }
  });

  test('rejects invalid native response types, encoding and byte counts',
      () async {
    for (final value in [null, 42, clear, 'a' * 65537]) {
      messenger.setMockMethodCallHandler(channel, (call) async => value);
      await expectLater(bridge.seal(clear), failed);
      if (value != clear) {
        await expectLater(bridge.unseal('v1:$encrypted'), failed);
      }
    }
  });
}
