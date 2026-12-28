import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/plugin_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _plain =
    '6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51';
const _iv = '000102030405060708090a0b0c0d0e0f';
const _counter = 'f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff';
const _gcmIv = 'cafebabefacedbaddecaf888';
const _gcmKey = 'feffe9928665731c6d6a8f9467308308';
const _aad = '3ad77bb40d7a3660a89ecaf32466ef97f5d3d585';
const _gcmPlain =
    'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
    '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39';
const _hex = {
  'inputEncoding': 'hex',
  'outputEncoding': 'hex',
  'keyEncoding': 'hex'
};

void main() {
  test('SHA512 and RFC 4231', () {
    expect(pluginCrypto('crypto.sha512', {'text': 'abc'}),
        'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f');
    expect(
        pluginCrypto('crypto.hmacSha512', {
          'key': String.fromCharCodes(List.filled(20, 11)),
          'text': 'Hi There'
        }),
        '87aa7cdea5ef619d4ff0b4241a1d6cb02379f4e2ce4ec2787ad0b30545e17cdedaa833b7d6b8a702038b274eaea3f4e4be9d914eeb61f1702e696c203a126854');
  });
  test('ephemeral RSA keys round trip with Node', () async {
    final proc = await Process.start('node', [
      '-e',
      r'''
 const c=require('node:crypto');
 const {privateKey,publicKey}=c.generateKeyPairSync('rsa',{modulusLength:1024});
 for(const type of ['pkcs1','spki']) console.log(publicKey.export({type,format:'der'}).toString('base64'));
 let i=0;
 require('node:readline').createInterface({input:process.stdin}).on('line',line=>{
 const bytes=c.privateDecrypt({key:privateKey,padding:i?c.constants.RSA_PKCS1_OAEP_PADDING:c.constants.RSA_NO_PADDING,oaepHash:'sha256'},Buffer.from(line,'base64'));
 if(!i++ && (bytes[0]!==0||bytes[1]!==2||bytes.indexOf(0,2)!==124))process.exit(1);
 console.log(bytes.subarray(-3).toString());
 });
 '''
    ]);
    final lines =
        proc.stdout.transform(utf8.decoder).transform(const LineSplitter());
    var index = 0;
    await for (final line in lines) {
      if (index < 2) {
        final opts = {
          'publicKeyBase64': line,
          'padding': index == 0 ? 'pkcs1' : 'oaep-sha256',
          'plaintext': 'abc'
        };
        expect(
            () => pluginCrypto('crypto.rsaEncrypt',
                {...opts, 'plaintext': 'x' * (index == 0 ? 118 : 63)}),
            throwsFormatException);
        proc.stdin.writeln(pluginCrypto('crypto.rsaEncrypt', opts));
        if (index == 1) await proc.stdin.close();
      } else {
        expect(line, 'abc');
      }
      index++;
    }
    expect(await proc.exitCode, 0);
    expect(index, 4);
    final oversized = base64Encode([
      0x30,
      0x82,
      2,
      10,
      2,
      0x82,
      2,
      1,
      1,
      ...List.filled(512, 255),
      2,
      3,
      1,
      0,
      1
    ]);
    for (final key in ['AA==', 'A' * 1000, oversized]) {
      expect(
          () => pluginCrypto('crypto.rsaEncrypt',
              {'publicKeyBase64': key, 'padding': 'pkcs1', 'plaintext': 'abc'}),
          throwsFormatException);
    }
  });
  // FIPS 197 Appendix C, SP 800-38A Appendix F (first two blocks).
  for (final (key, ecb, cbc, ctr) in const [
    (
      '2b7e151628aed2a6abf7158809cf4f3c',
      '3ad77bb40d7a3660a89ecaf32466ef97f5d3d58503b9699de785895a96fdbaaf',
      '7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b2',
      '874d6191b620e3261bef6864990db6ce9806f66b7970fdff8617187bb9fffdff'
    ),
    (
      '8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b',
      'bd334f1d6e45f25ff712a214571fa5cc974104846d0ad3ad7734ecb3ecee4eef',
      '4f021db243bc633d7178183a9fa071e8b4d9ada9ad7dedf4e5e738763f69145a',
      '1abc932417521ca24f2b0459fe7e6e0b090339ec0aa6faefd5ccc2c6f4ce8e94'
    ),
    (
      '603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4',
      'f3eed1bdb5d2a03c064b5a7e3db181f8591ccb10d410ed26dc5ba74a31362870',
      'f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d',
      '601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c5'
    )
  ]) {
    for (final (mode, iv, ciphertext) in [
      ('ECB', null, ecb),
      ('CBC', _iv, cbc),
      ('CTR', _counter, ctr)
    ]) {
      test('SP 800-38A AES-${key.length * 4} $mode', () {
        final options = {
          ..._hex,
          'cipher': mode,
          'key': key,
          'padding': 'none',
          if (iv != null) ...{'iv': iv, 'ivEncoding': 'hex'}
        };
        expect(
            pluginCrypto(
                'crypto.aesEncrypt', {...options, 'plaintext': _plain}),
            ciphertext);
        expect(
            pluginCrypto(
                'crypto.aesDecrypt', {...options, 'ciphertext': ciphertext}),
            _plain);
      });
    }
  }

  test('FIPS 197 AES-128', () {
    expect(
        pluginCrypto('crypto.aesEncrypt', const {
          ..._hex,
          'cipher': 'ECB',
          'padding': 'none',
          'key': _iv,
          'plaintext': '00112233445566778899aabbccddeeff'
        }),
        '69c4e0d86a7b0430d8cdb78070b4c55a');
  });

  // NIST SP 800-38D examples #5, 160-bit AAD and 480-bit plaintext.
  for (final (key, ciphertext, tag) in const [
    (
      _gcmKey,
      '42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e'
          '21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091',
      'f07c2528eea2fca1211f905e1b6a881b'
    ),
    (
      '${_gcmKey}feffe9928665731c',
      '3980ca0b3c00e841eb06fac4872a2757859e1ceaa6efd984628593b40ca1e19c'
          '7d773d00c144c525ac619d18c84a3f4718e2448b2fe324d9ccda2710',
      '93ea28c659e269902a80acd208e7fc80'
    ),
    (
      '$_gcmKey$_gcmKey',
      '522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa'
          '8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662',
      'e097195f4532da895fb917a5a55c6aa0'
    )
  ]) {
    test('SP 800-38D AES-${key.length * 4} GCM authenticates tag and AAD', () {
      final options = {
        ..._hex,
        'cipher': 'GCM',
        'iv': _gcmIv,
        'ivEncoding': 'hex',
        'key': key,
        'aad': _aad
      };
      expect(
          pluginCrypto(
              'crypto.aesEncrypt', {...options, 'plaintext': _gcmPlain}),
          '$ciphertext$tag');
      expect(
          pluginCrypto('crypto.aesDecrypt',
              {...options, 'ciphertext': '$ciphertext$tag'}),
          _gcmPlain);
      final detached = {...options, 'ciphertext': ciphertext, 'tag': tag};
      expect(pluginCrypto('crypto.aesDecrypt', detached), _gcmPlain);
      for (final change in [
        {'tag': '${tag.substring(0, 30)}01'},
        {'aad': '00'},
        {'tag': tag.substring(2)},
        {'key': '00' * (key.length ~/ 2)},
        {'ciphertext': '00'}
      ]) {
        expect(
            () => pluginCrypto('crypto.aesDecrypt', {...detached, ...change}),
            throwsFormatException);
      }
    });
  }

  test('RFC 6070 and RFC 7914 PBKDF2, repeated PRF and multi-block output', () {
    expect(
        pluginCrypto('crypto.pbkdf2', {
          'hash': 'sha1',
          'password': 'password',
          'salt': '73616c74',
          'saltEncoding': 'hex',
          'iterations': 4096,
          'keyLength': 20
        }),
        '4b007901b765489abead49d926f721d065a429c1');
    expect(
        pluginCrypto('crypto.pbkdf2', {
          'password': 'passwd',
          'salt': 'c2FsdA==',
          'saltEncoding': 'base64',
          'iterations': 1,
          'keyLength': 64
        }),
        '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc'
        '49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783');
  });

  test('mccms IV prefix, koi derived key and mmlook nested Base64 fixtures',
      () {
    final packet = base64Decode('MDEyMzQ1Njc4OWFiY2RlZh7pkkwOEHoTwrWzZe7a/5M=');
    expect(
        pluginCrypto('crypto.aesDecrypt', {
          'cipher': 'CBC',
          'key': 'example-key-1234',
          'iv': base64Encode(packet.sublist(0, 16)),
          'ivEncoding': 'base64',
          'ciphertext': base64Encode(packet.sublist(16))
        }),
        '[1,2]');
    final key = pluginCrypto('crypto.pbkdf2', {
      'password': 'fixture',
      'salt': 'salt',
      'iterations': 1000,
      'keyLength': 32
    });
    expect(
        pluginCrypto('crypto.aesDecrypt', {
          'cipher': 'CBC',
          'key': key,
          'keyEncoding': 'hex',
          'iv': '0123456789abcdef',
          'ciphertext': 'cu32vdqFa0pMAcQAOc4gAQ=='
        }),
        '<p>ok</p>');
    final text =
        pluginCrypto('crypto.xorBytes', {'key': 'key', 'data': 'CCI/BT8hJlg='});
    expect(utf8.decode(base64Decode(text)), 'pages');
    expect(
        pluginCrypto('crypto.xorBytes', {
          'key': '6b6579',
          'keyEncoding': 'hex',
          'data': 'cGFnZXM=',
          'dataEncoding': 'utf8',
          'outputEncoding': 'base64'
        }),
        'CCI/BT8hJlg=');
  });

  const limit = 2 * 1024 * 1024;
  final rejected = throwsA(isA<FormatException>()
      .having((e) => e.source, 'source', isNull)
      .having((e) => e.message, 'message', 'Invalid crypto input'));

  test('binary and UTF-8 byte limits, invalid encodings and source redaction',
      () {
    final large = 'a' * (limit + 1);
    final encoded = base64Encode(Uint8List(limit + 1));
    expect(
        pluginCrypto('crypto.hexDecode', {'hex': '61' * limit}).length, limit);
    for (final (method, options) in [
      ('sha1', {'text': '中' * (limit ~/ 3 + 1)}),
      ('hmacSha1', {'text': 'a', 'key': large}),
      ('hmacSha1', {'text': large, 'key': 'a'}),
      ('hexEncode', {'text': large}),
      for (final hex in ['1', '-1', '0g', 'ff', '00' * (limit + 1)])
        ('hexDecode', {'hex': hex}),
      ('xorBytes', {'key': 'a', 'data': encoded}),
      ('xorBytes', {'key': '', 'data': 'YQ=='}),
      ('xorBytes', {'key': 'a', 'data': '%41A=='}),
      ('xorBytes', {'key': 'a', 'data': '', 'outputEncoding': 'raw'}),
      ('gunzip', {'data': encoded}),
      ('gunzip', {'data': 'YQ==', 'rawDeflate': 1}),
      (
        'aesEncrypt',
        {'cipher': 'ECB', 'key': 'example-key-1234', 'plaintext': large}
      ),
      (
        'aesDecrypt',
        {'cipher': 'ECB', 'key': 'example-key-1234', 'ciphertext': encoded}
      ),
    ]) {
      expect(() => pluginCrypto('crypto.$method', options), rejected,
          reason: method);
    }
  });

  test('PBKDF2 rejects invalid numeric ranges, types, salt and hash', () {
    const valid = {
      'password': 'fixture',
      'salt': 'salt',
      'iterations': 1,
      'keyLength': 32
    };
    for (final invalid in [
      for (final n in [0, -1, 200001, 1.2, '3']) {'iterations': n},
      for (final n in [0, -1, 65, 3.5]) {'keyLength': n},
      {'salt': '中' * 342},
      {'hash': 'md5'}
    ]) {
      expect(() => pluginCrypto('crypto.pbkdf2', {...valid, ...invalid}),
          rejected);
    }
  });

  test('AES rejects invalid lengths, modes, padding, encodings and missing IVs',
      () {
    const valid = {
      'cipher': 'CBC',
      'key': 'example-key-1234',
      'iv': '0123456789abcdef',
      'ciphertext': 'HumSTA4QehPCtbNl7tr/kw=='
    };
    for (final invalid in [
      {'key': 'short'}, {'key': 'x' * 33}, {'keyEncoding': 'hex'},
      {'iv': '0123'},
      {'cipher': 'ECB'}, {'cipher': 'GCM'}, {'cipher': 'other'},
      {'padding': 'bad'},
      {'ciphertext': 'AA=='}, {'ciphertext': ''}, {'inputEncoding': 'utf8'},
      {'ciphertext': 'secret!'},
      {'iv': '1123456789abcdff'}, // mismatched PKCS#7 bytes
      {'cipher': 'CTR', 'padding': 'pkcs7'}, {'tag': 'unexpected'},
      {'outputEncoding': 'binary'}
    ]) {
      expect(() => pluginCrypto('crypto.aesDecrypt', {...valid, ...invalid}),
          rejected);
    }
    for (final cipher in ['CTR', 'GCM', 'CBC', 'ECB']) {
      expect(
          () => pluginCrypto('crypto.aesEncrypt', {
                'cipher': cipher,
                'key': 'example-key-1234',
                'plaintext': 'a',
                'padding': 'none'
              }),
          rejected);
    }
  });

  for (final raw in [false, true]) {
    test(
        'rawDeflate=$raw enforces the inclusive 4 MiB limit during decompression',
        () {
      String inflate(int length) => pluginCrypto('crypto.gunzip', {
            'data': base64Encode(
                ZLibEncoder(gzip: !raw, raw: raw).convert(Uint8List(length))),
            'rawDeflate': raw,
          });
      expect(inflate(2 * limit).length, 2 * limit);
      expect(() => inflate(2 * limit + 1), rejected);
      final compressed =
          ZLibEncoder(gzip: !raw, raw: raw).convert([97, 98, 99]);
      expect(
          () => pluginCrypto('crypto.gunzip', {
                'data':
                    base64Encode(compressed.sublist(0, compressed.length - 1)),
                'rawDeflate': raw
              }),
          rejected);
      expect(
          () => pluginCrypto(
              'crypto.gunzip', {'data': '////', 'rawDeflate': raw}),
          rejected);
    });
  }
}
