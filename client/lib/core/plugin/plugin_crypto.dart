import 'dart:convert';
import 'dart:io';
import 'dart:math' show min, Random;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const _limit = 2 * 1024 * 1024;
const _invalid = FormatException('Invalid crypto input');

String pluginCrypto(String method, Map<String, dynamic> options) {
  try {
    switch (method) {
      case 'crypto.sha512':
        return sha512.convert(_bytes(options['text'])).toString();
      case 'crypto.hmacSha512':
        return Hmac(sha512, _bytes(options['key']))
            .convert(_bytes(options['text']))
            .toString();
      case 'crypto.rsaEncrypt':
        return _encode(
            rsaEncrypt(
                publicKeyBase64: options.option('publicKeyBase64', ''),
                padding: options.option('padding', ''),
                plaintext: _bytes(options['plaintext'],
                    options.option('inputEncoding'), 512)),
            options.option('outputEncoding', 'base64'));
      case 'crypto.sha1':
        return sha1.convert(_bytes(options['text'])).toString();
      case 'crypto.hmacSha1':
        return Hmac(sha1, _bytes(options['key']))
            .convert(_bytes(options['text']))
            .toString();
      case 'crypto.hexEncode':
        return _hex(_bytes(options['text']));
      case 'crypto.hexDecode':
        return utf8.decode(_bytes(options['hex'], 'hex'));
      case 'crypto.pbkdf2':
        return _pbkdf2(options);
      case 'crypto.aesEncrypt':
      case 'crypto.aesDecrypt':
        return _aes(options, encrypt: method == 'crypto.aesEncrypt');
      case 'crypto.xorBytes':
        final key = _bytes(options['key'], options.option('keyEncoding'));
        final data =
            _bytes(options['data'], options.option('dataEncoding', 'base64'));
        return _encode(
            xorRawBytes(data, key), options.option('outputEncoding'));
      case 'crypto.gunzip':
        return _gunzip(options);
      default:
        throw _invalid;
    }
  } on FormatException {
    // Decoder exceptions may carry the original input as their source.
    throw _invalid;
  }
}

extension on Map<String, dynamic> {
  String option(String name, [String fallback = 'utf8']) {
    if (!containsKey(name)) return fallback;
    final value = this[name];
    if (value is! String) throw _invalid;
    return value;
  }
}

Uint8List _bytes(Object? value, [String encoding = 'utf8', int max = _limit]) {
  if (value is! String) throw _invalid;
  switch (encoding) {
    case 'utf8':
      if (value.length > max) throw _invalid;
      final bytes = utf8.encode(value);
      if (bytes.length > max) throw _invalid;
      return bytes;
    case 'hex':
      if (value.length.isOdd || value.length > max * 2) throw _invalid;
      final bytes = Uint8List(value.length ~/ 2);
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = (_digit(value.codeUnitAt(2 * i)) << 4) |
            _digit(value.codeUnitAt(2 * i + 1));
      }
      return bytes;
    case 'base64':
      if (value.length > (max + 2) ~/ 3 * 4 ||
          value.contains(RegExp(r'[^A-Za-z0-9+/=]'))) {
        throw _invalid;
      }
      final bytes = base64Decode(value);
      if (bytes.length > max) throw _invalid;
      return bytes;
    default:
      throw _invalid;
  }
}

Uint8List cryptoFieldBytes(Map<String, dynamic> options, String name,
        [int max = _limit]) =>
    _bytes(options[name], options.option('${name}Encoding'), max);

/// The caller owns the mutable input buffer.
Uint8List xorRawBytes(Uint8List data, Uint8List key, {int? maxBytes}) {
  if (key.isEmpty) throw _invalid;
  final end = maxBytes == null ? data.length : min(data.length, maxBytes);
  for (var i = 0; i < end; i++) {
    data[i] ^= key[i % key.length];
  }
  return data;
}

int _digit(int code) {
  if (code >= 48 && code <= 57) return code - 48;
  final lower = code | 32;
  if (lower >= 97 && lower <= 102) return lower - 87;
  throw _invalid;
}

String _hex(List<int> data) {
  const digits = '0123456789abcdef';
  final output = Uint8List(data.length * 2);
  for (var i = 0; i < data.length; i++) {
    output[i * 2] = digits.codeUnitAt(data[i] >> 4);
    output[i * 2 + 1] = digits.codeUnitAt(data[i] & 15);
  }
  return String.fromCharCodes(output);
}

String _encode(Uint8List bytes, String encoding) => switch (encoding) {
      'utf8' => utf8.decode(bytes),
      'base64' => base64Encode(bytes),
      'hex' => _hex(bytes),
      _ => throw _invalid,
    };

String _pbkdf2(Map<String, dynamic> options) {
  final iterations = options['iterations'];
  final length = options['keyLength'];
  if (iterations is! int ||
      iterations < 1 ||
      iterations > 200000 ||
      length is! int ||
      length < 1 ||
      length > 64) {
    throw _invalid;
  }
  final hash = switch (options.option('hash', 'sha256')) {
    'sha1' => sha1,
    'sha256' => sha256,
    _ => throw _invalid,
  };
  final salt = _bytes(options['salt'], options.option('saltEncoding'), 1024);
  final mac = Hmac(hash, _bytes(options['password']));
  final output = Uint8List(length);
  final seed = Uint8List(salt.length + 4)..setAll(0, salt);
  var offset = 0;
  for (var block = 1; offset < length; block++) {
    ByteData.sublistView(seed).setUint32(salt.length, block);
    List<int> input = seed;
    for (var round = 0; round < iterations; round++) {
      input = mac.convert(input).bytes;
      for (var i = 0; i < input.length && offset + i < length; i++) {
        output[offset + i] ^= input[i];
      }
    }
    offset += input.length;
  }
  return _hex(output);
}

class _InflatedBytes implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > 2 * _limit) throw _invalid;
    bytes.add(data);
  }

  @override
  void close() {}
}

String _gunzip(Map<String, dynamic> options) {
  final raw = options.containsKey('rawDeflate') ? options['rawDeflate'] : false;
  final input = options.option('inputEncoding', 'base64');
  final output = options.option('outputEncoding');
  if (raw is! bool ||
      !const ['base64', 'hex'].contains(input) ||
      !const ['base64', 'utf8'].contains(output)) {
    throw _invalid;
  }
  final data = _bytes(options['data'], input);
  if (data.isEmpty ||
      (!raw && (data.length < 18 || data[0] != 31 || data[1] != 139))) {
    throw _invalid;
  }
  final sink = _InflatedBytes();
  // dart:io accepts truncated streams on close. Verify the next member
  // starts at a clean boundary before releasing the decoded bytes.
  final decoder =
      ZLibDecoder(raw: raw, gzip: true).startChunkedConversion(sink);
  decoder.add(data);
  final result = sink.bytes.takeBytes();
  final marker = ZLibEncoder(raw: raw, gzip: !raw).convert(const [1, 2, 3]);
  decoder.add(marker);
  decoder.close();
  if (sink.bytes.takeBytes() case [1, 2, 3]) return _encode(result, output);
  throw _invalid;
}

// FIPS 197, Table 4. Derive the inverse permutation from the same table.
final _sbox = _bytes(
    '637c777bf26b6fc53001672bfed7ab76'
        'ca82c97dfa5947f0add4a2af9ca472c0'
        'b7fd9326363ff7cc34a5e5f171d83115'
        '04c723c31896059a071280e2eb27b275'
        '09832c1a1b6e5aa0523bd6b329e32f84'
        '53d100ed20fcb15b6acbbe394a4c58cf'
        'd0efaafb434d338545f9027f503c9fa8'
        '51a3408f929d38f5bcb6da2110fff3d2'
        'cd0c13ec5f974417c4a77e3d645d1973'
        '60814fdc222a908846eeb814de5e0bdb'
        'e0323a0a4906245cc2d3ac629195e479'
        'e7c8376d8dd54ea96c56f4ea657aae08'
        'ba78252e1ca6b4c6e8dd741f4bbd8b8a'
        '703eb5664803f60e613557b986c11d9e'
        'e1f8981169d98e949b1e87e9ce5528df'
        '8ca1890dbfe6426841992d0fb054bb16',
    'hex');
final _inverse = List<int>.generate(256, _sbox.indexOf);

int _xtime(int x) => (x << 1) ^ ((x >> 7) * 0x11b);

Uint8List _expandKey(Uint8List key) {
  final size = key.length;
  if (size != 16 && size != 24 && size != 32) throw _invalid;
  final keys = Uint8List(16 * (size ~/ 4 + 7))..setAll(0, key);
  var rcon = 1;
  for (var i = size; i < keys.length; i += 4) {
    final rotate = i % size == 0;
    for (var j = 0; j < 4; j++) {
      var byte = keys[i - 4 + (rotate ? (j + 1) % 4 : j)];
      if (rotate || (size == 32 && i % size == 16)) byte = _sbox[byte];
      keys[i + j] = keys[i + j - size] ^ byte;
    }
    if (rotate) {
      keys[i] ^= rcon;
      rcon = _xtime(rcon);
    }
  }
  return keys;
}

void _mixColumns(Uint8List state, bool inverse) {
  for (var i = 0; i < 16; i += 4) {
    var a = state[i], b = state[i + 1], c = state[i + 2], d = state[i + 3];
    // InvMixColumns = MixColumns cubed. Apply its square first.
    if (inverse) {
      final even = _xtime(_xtime(a ^ c));
      final odd = _xtime(_xtime(b ^ d));
      a ^= even;
      c ^= even;
      b ^= odd;
      d ^= odd;
    }
    final sum = a ^ b ^ c ^ d;
    state[i] = a ^ sum ^ _xtime(a ^ b);
    state[i + 1] = b ^ sum ^ _xtime(b ^ c);
    state[i + 2] = c ^ sum ^ _xtime(c ^ d);
    state[i + 3] = d ^ sum ^ _xtime(d ^ a);
  }
}

Uint8List _block(Uint8List keys, Uint8List input, {bool inverse = false}) {
  final last = keys.length - 16;
  final box = inverse ? _inverse : _sbox;
  final step = inverse ? -16 : 16;
  var offset = inverse ? last : 0;
  var state = Uint8List(16);
  var next = Uint8List(16);
  for (var i = 0; i < 16; i++) {
    state[i] = input[i] ^ keys[offset + i];
  }
  while (offset != (inverse ? 0 : last)) {
    offset += step;
    // Column-major state: ShiftRows moves row r by r columns.
    for (var i = 0; i < 16; i++) {
      final shift = (i % 4) * (inverse ? -4 : 4);
      next[i] = box[state[(i + shift) & 15]];
    }
    if (!inverse && offset != last) _mixColumns(next, false);
    for (var i = 0; i < 16; i++) {
      next[i] ^= keys[offset + i];
    }
    if (inverse && offset != 0) _mixColumns(next, true);
    final previous = state;
    state = next;
    next = previous;
  }
  return state;
}

Uint8List _blocks(Uint8List keys, Uint8List data, Uint8List? iv,
    {required bool encrypt, required bool padded}) {
  if (padded && encrypt) {
    final count = 16 - data.length % 16;
    data = Uint8List(data.length + count)
      ..setAll(0, data)
      ..fillRange(data.length, data.length + count, count);
  }
  if (data.length % 16 != 0 || (padded && data.isEmpty)) throw _invalid;
  final result = Uint8List(data.length);
  for (var i = 0; i < data.length; i += 16) {
    final input = Uint8List.sublistView(data, i, i + 16);
    if (iv != null && encrypt) {
      for (var j = 0; j < 16; j++) {
        input[j] ^= iv[j];
      }
    }
    final output = _block(keys, input, inverse: !encrypt);
    if (iv != null) {
      if (!encrypt) {
        for (var j = 0; j < 16; j++) {
          output[j] ^= iv[j];
        }
      }
      iv = encrypt ? output : input;
    }
    result.setAll(i, output);
  }
  if (!padded || encrypt) return result;
  final count = result.last;
  var diff = 0;
  for (var i = 1; i <= 16; i++) {
    diff |= (result[result.length - i] ^ count) & ((i - count - 1) >> 8);
  }
  if (count < 1 || count > 16 || diff != 0) throw _invalid;
  return Uint8List.sublistView(result, 0, result.length - count);
}

void _ctr(Uint8List keys, Uint8List data, Uint8List counter) {
  for (var i = 0; i < data.length; i += 16) {
    final mask = _block(keys, counter);
    for (var j = 0; j < 16 && i + j < data.length; j++) {
      data[i + j] ^= mask[j];
    }
    for (var j = 15; j >= 0; j--) {
      counter[j]++;
      if (counter[j] != 0) break;
    }
  }
}

// SP 800-38D, Algorithms 1 and 2. Two 64-bit words per big-endian field element.
Uint8List _tag(
    Uint8List keys, Uint8List iv, Uint8List aad, Uint8List ciphertext) {
  final h = ByteData.sublistView(_block(keys, Uint8List(16)));
  var high = 0, low = 0;
  void absorb(Uint8List bytes) {
    final block = ByteData(16);
    for (var offset = 0; offset < bytes.length; offset += 16) {
      final count = min(16, bytes.length - offset);
      block.buffer.asUint8List()
        ..setRange(0, count, bytes, offset)
        ..fillRange(count, 16, 0);
      var x = high ^ block.getInt64(0);
      var y = low ^ block.getInt64(8);
      var vHigh = h.getInt64(0), vLow = h.getInt64(8);
      high = low = 0;
      for (var bit = 0; bit < 128; bit++) {
        final mask = x >> 63;
        high ^= vHigh & mask;
        low ^= vLow & mask;
        x = (x << 1) | (y >>> 63);
        y <<= 1;
        final reduction = -(vLow & 1) & 0xe100000000000000;
        vLow = (vLow >>> 1) | (vHigh << 63);
        vHigh = (vHigh >>> 1) ^ reduction;
      }
    }
  }

  absorb(aad);
  absorb(ciphertext);
  final lengths = ByteData(16)
    ..setUint64(0, aad.length * 8)
    ..setUint64(8, ciphertext.length * 8);
  absorb(lengths.buffer.asUint8List());
  final j0 = Uint8List(16)
    ..setAll(0, iv)
    ..[15] = 1;
  final tag = ByteData.sublistView(_block(keys, j0));
  tag.setInt64(0, high ^ tag.getInt64(0));
  tag.setInt64(8, low ^ tag.getInt64(8));
  return tag.buffer.asUint8List();
}

Uint8List _gcm(Uint8List keys, Uint8List iv, Uint8List data, Uint8List aad,
    {required bool encrypt, Uint8List? tag}) {
  if (!encrypt) {
    if (tag == null) {
      if (data.length < 16) throw _invalid;
      tag = Uint8List.sublistView(data, data.length - 16);
      data = Uint8List.sublistView(data, 0, data.length - 16);
    }
    if (tag.length != 16) throw _invalid;
    final expected = _tag(keys, iv, aad, data);
    var diff = 0;
    for (var i = 0; i < 16; i++) {
      diff |= tag[i] ^ expected[i];
    }
    if (diff != 0) throw _invalid;
  }
  _ctr(
      keys,
      data,
      Uint8List(16)
        ..setAll(0, iv)
        ..[15] = 2);
  if (!encrypt) return data;
  return Uint8List(data.length + 16)
    ..setAll(0, data)
    ..setAll(data.length, _tag(keys, iv, aad, data));
}

/// Decrypt a private image buffer with already validated parameters.
Uint8List decryptRawAes(Uint8List data, Map<String, dynamic> options) {
  final keys = _expandKey(cryptoFieldBytes(options, 'key', 32));
  final mode = options['cipher'];
  final prefix = options['prependedIvLength'] as int?;
  Uint8List? iv;
  if (prefix != null) {
    if (data.length <= prefix) throw _invalid;
    iv = data.sublist(0, prefix);
    data = Uint8List.sublistView(data, prefix);
  } else if (mode != 'ECB') {
    iv = cryptoFieldBytes(options, 'iv', 16);
  }
  switch (mode) {
    case 'CBC':
    case 'ECB':
      return _blocks(keys, data, iv,
          encrypt: false, padded: options['padding'] != 'none');
    case 'CTR':
      _ctr(keys, data, iv!);
      return data;
    case 'GCM':
      final aad = options.containsKey('aad')
          ? cryptoFieldBytes(options, 'aad')
          : Uint8List(0);
      return _gcm(keys, iv!, data, aad, encrypt: false);
    default:
      throw _invalid;
  }
}

/// Encrypts [plaintext] using raw AES-CBC (PKCS#7 padded by default).
/// Does not mutate [plaintext], [key], or [iv].
Uint8List aesCbcEncryptRawBytes(
  Uint8List plaintext, {
  required Uint8List key,
  required Uint8List iv,
  bool padded = true,
}) {
  if (iv.length != 16 || plaintext.length > _limit) throw _invalid;
  final keys = _expandKey(key);
  return _blocks(
    keys,
    Uint8List.fromList(plaintext),
    Uint8List.fromList(iv),
    encrypt: true,
    padded: padded,
  );
}

/// Decrypts [ciphertext] using raw AES-CBC (PKCS#7 padded by default).
/// Does not mutate [ciphertext], [key], or [iv].
Uint8List aesCbcDecryptRawBytes(
  Uint8List ciphertext, {
  required Uint8List key,
  required Uint8List iv,
  bool padded = true,
}) {
  if (iv.length != 16 || ciphertext.length > _limit + 16) throw _invalid;
  final keys = _expandKey(key);
  return _blocks(
    keys,
    Uint8List.fromList(ciphertext),
    Uint8List.fromList(iv),
    encrypt: false,
    padded: padded,
  );
}

/// Encrypts [plaintext] using raw AES-GCM (12-byte IV).
/// Returns `ciphertext || 16-byte tag`. Does not mutate inputs.
Uint8List aesGcmEncryptRawBytes(
  Uint8List plaintext, {
  required Uint8List key,
  required Uint8List iv,
  Uint8List? aad,
}) {
  if (iv.length != 12 ||
      plaintext.length > _limit ||
      (aad != null && aad.length > _limit)) {
    throw _invalid;
  }
  final keys = _expandKey(key);
  return _gcm(
    keys,
    Uint8List.fromList(iv),
    Uint8List.fromList(plaintext),
    aad == null ? Uint8List(0) : Uint8List.fromList(aad),
    encrypt: true,
  );
}

/// Decrypts [ciphertext] (with appended 16-byte tag, or detached [tag]) using
/// raw AES-GCM (12-byte IV). Does not mutate inputs.
Uint8List aesGcmDecryptRawBytes(
  Uint8List ciphertext, {
  required Uint8List key,
  required Uint8List iv,
  Uint8List? aad,
  Uint8List? tag,
}) {
  final maxLen = tag == null ? _limit + 16 : _limit;
  if (iv.length != 12 ||
      ciphertext.length > maxLen ||
      (aad != null && aad.length > _limit)) {
    throw _invalid;
  }
  final keys = _expandKey(key);
  return _gcm(
    keys,
    Uint8List.fromList(iv),
    Uint8List.fromList(ciphertext),
    aad == null ? Uint8List(0) : Uint8List.fromList(aad),
    encrypt: false,
    tag: tag == null ? null : Uint8List.fromList(tag),
  );
}

String _aes(Map<String, dynamic> options, {required bool encrypt}) {
  final mode = options['cipher'];
  final blocks = mode == 'CBC' || mode == 'ECB';
  final gcm = mode == 'GCM';
  if (!blocks && !gcm && mode != 'CTR') throw _invalid;
  final input = options.option('inputEncoding', encrypt ? 'utf8' : 'base64');
  final output = options.option('outputEncoding', encrypt ? 'base64' : 'utf8');
  final padding = options.option('padding', blocks ? 'pkcs7' : 'none');
  final detached = options.containsKey('tag');
  if (!const ['base64', 'hex'].contains(encrypt ? output : input) ||
      !const ['base64', 'hex', 'utf8'].contains(encrypt ? input : output) ||
      (padding != 'none' && !(blocks && padding == 'pkcs7')) ||
      (detached && (!gcm || encrypt)) ||
      (!gcm && options.containsKey('aad'))) {
    throw _invalid;
  }
  final keys =
      _expandKey(_bytes(options['key'], options.option('keyEncoding'), 32));
  Uint8List? iv;
  if (mode == 'ECB') {
    if (options.containsKey('iv') || options.containsKey('ivEncoding')) {
      throw _invalid;
    }
  } else {
    final size = gcm ? 12 : 16;
    iv = _bytes(options['iv'], options.option('ivEncoding'), size);
    if (iv.length != size) throw _invalid;
  }
  final appended = gcm && !encrypt && !detached;
  var data = _bytes(options[encrypt ? 'plaintext' : 'ciphertext'], input,
      appended ? _limit + 16 : _limit);
  if (blocks) {
    data =
        _blocks(keys, data, iv, encrypt: encrypt, padded: padding == 'pkcs7');
  } else if (gcm) {
    final aad = options.containsKey('aad')
        ? _bytes(options['aad'], input)
        : Uint8List(0);
    data = _gcm(keys, iv!, data, aad,
        encrypt: encrypt,
        tag: detached ? _bytes(options['tag'], input, 16) : null);
  } else {
    _ctr(keys, data, iv!);
  }
  return _encode(data, output);
}

class _Der {
  final Uint8List bytes;
  int offset = 0;
  _Der(this.bytes);

  int read() {
    if (offset >= bytes.length) throw _invalid;
    return bytes[offset++];
  }

  Uint8List field(int tag) {
    if (read() != tag) throw _invalid;
    var size = read();
    if (size >= 128) {
      if (size == 129) {
        size = read();
        if (size < 128) throw _invalid;
      } else if (size == 130) {
        size = read() * 256 + read();
        if (size < 256) throw _invalid;
      } else {
        throw _invalid;
      }
    }
    if (size > bytes.length - offset) throw _invalid;
    offset += size;
    return Uint8List.sublistView(bytes, offset - size, offset);
  }

  void finish() {
    if (offset != bytes.length) throw _invalid;
  }

  BigInt integer() {
    final data = field(2);
    if (data.isEmpty ||
        data.first >= 128 ||
        (data.first == 0 && (data.length == 1 || data[1] < 128))) {
      throw _invalid;
    }
    return BigInt.parse(_hex(data), radix: 16);
  }
}

_Der _sequence(Uint8List bytes) {
  final der = _Der(bytes);
  final contents = der.field(0x30);
  der.finish();
  if (contents.isEmpty) throw _invalid;
  return _Der(contents);
}

void _mask(Uint8List target, Uint8List seed) {
  for (var start = 0; start < target.length; start += 32) {
    final digest = sha256.convert([...seed, 0, 0, 0, start ~/ 32]).bytes;
    for (var i = 0; i < min(32, target.length - start); i++) {
      target[start + i] ^= digest[i];
    }
  }
}

Uint8List rsaEncrypt(
    {required String publicKeyBase64,
    required String padding,
    required List<int> plaintext}) {
  var key = _sequence(_bytes(publicKeyBase64, 'base64', 560));
  if (key.bytes.first == 0x30) {
    final algorithm = _hex(key.field(0x30));
    if (algorithm != '06092a864886f70d0101010500' &&
        algorithm != '06092a864886f70d010101') {
      throw _invalid;
    }
    final bits = key.field(3);
    key.finish();
    if (bits.isEmpty || bits.first != 0) throw _invalid;
    key = _sequence(Uint8List.sublistView(bits, 1));
  }
  final modulus = key.integer();
  final exponent = key.integer();
  key.finish();
  if (modulus.bitLength < 1024 ||
      modulus.bitLength > 4096 ||
      modulus.isEven ||
      exponent <= BigInt.one ||
      exponent.isEven ||
      exponent >= modulus) {
    throw _invalid;
  }
  final size = (modulus.bitLength + 7) ~/ 8;
  final overhead = switch (padding) {
    'pkcs1' => 11,
    'oaep-sha256' => 66,
    _ => throw _invalid
  };
  if (plaintext.length > size - overhead ||
      plaintext.any((b) => b < 0 || b > 255)) {
    throw _invalid;
  }
  final random = Random.secure();
  final block = Uint8List(size)..setAll(size - plaintext.length, plaintext);
  if (padding == 'pkcs1') {
    block[1] = 2;
    for (var i = 2; i < size - plaintext.length - 1; i++) {
      block[i] = 1 + random.nextInt(255);
    }
  } else {
    final seed = Uint8List.sublistView(block, 1, 33);
    final db = Uint8List.sublistView(block, 33);
    db.setAll(0, sha256.convert(const []).bytes);
    db[db.length - plaintext.length - 1] = 1;
    for (var i = 0; i < seed.length; i++) {
      seed[i] = random.nextInt(256);
    }
    _mask(db, seed);
    _mask(seed, db);
  }
  final encrypted =
      BigInt.parse(_hex(block), radix: 16).modPow(exponent, modulus);
  return _bytes(encrypted.toRadixString(16).padLeft(size * 2, '0'), 'hex');
}
