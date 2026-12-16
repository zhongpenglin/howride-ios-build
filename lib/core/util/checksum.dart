/// 校验算法：CRC32（IEEE 802.3）与 MD5
///
/// 升级包校验需要 CRC/MD5，但工程有意不引入第三方包（见 pubspec 说明），
/// 因此这里自带实现，并由 test/checksum_test.dart 用标准向量校验正确性：
///   MD5("")    = d41d8cd98f00b204e9800998ecf8427e
///   MD5("abc") = 900150983cd24fb0d6963f7d28e17f72
///   CRC32("123456789") = CBF43926
library;

import 'dart:math' as math;

class Crc32 {
  Crc32._();

  static final List<int> _table = _buildTable();

  static List<int> _buildTable() {
    final t = List<int>.filled(256, 0);
    for (var i = 0; i < 256; i++) {
      var c = i;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) == 1 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
      }
      t[i] = c & 0xFFFFFFFF;
    }
    return t;
  }

  /// 返回 32 位无符号值
  static int compute(List<int> data, [int crc = 0]) {
    var c = (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
    for (final b in data) {
      c = (_table[(c ^ b) & 0xFF] ^ (c >> 8)) & 0xFFFFFFFF;
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  static String hex(List<int> data) =>
      compute(data).toRadixString(16).toUpperCase().padLeft(8, '0');
}

class Md5 {
  Md5._();

  /// 每轮左移位数
  static const List<int> _s = <int>[
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, //
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, //
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, //
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, //
  ];

  static final List<int> _k = _buildK();

  /// K[i] = floor(|sin(i+1)| × 2^32)
  static List<int> _buildK() {
    final k = List<int>.filled(64, 0);
    for (var i = 0; i < 64; i++) {
      k[i] = (math.sin(i + 1.0).abs() * 4294967296.0).floor() & 0xFFFFFFFF;
    }
    return k;
  }

  /// 计算 MD5，返回 32 位小写十六进制串
  static String hex(List<int> data) {
    final msg = List<int>.from(data);
    final bitLen = data.length * 8;

    // 补位：0x80 + 0x00… 直到 length % 64 == 56，再补 64 位小端长度
    msg.add(0x80);
    while (msg.length % 64 != 56) {
      msg.add(0);
    }
    for (var i = 0; i < 8; i++) {
      msg.add((bitLen >> (8 * i)) & 0xFF);
    }

    var a0 = 0x67452301;
    var b0 = 0xEFCDAB89;
    var c0 = 0x98BADCFE;
    var d0 = 0x10325476;

    final m = List<int>.filled(16, 0);
    for (var off = 0; off < msg.length; off += 64) {
      for (var i = 0; i < 16; i++) {
        final j = off + i * 4;
        m[i] = (msg[j] & 0xFF) |
            ((msg[j + 1] & 0xFF) << 8) |
            ((msg[j + 2] & 0xFF) << 16) |
            ((msg[j + 3] & 0xFF) << 24);
      }

      var a = a0;
      var b = b0;
      var c = c0;
      var d = d0;

      for (var i = 0; i < 64; i++) {
        int f;
        int g;
        if (i < 16) {
          f = (b & c) | ((~b & 0xFFFFFFFF) & d);
          g = i;
        } else if (i < 32) {
          f = (d & b) | ((~d & 0xFFFFFFFF) & c);
          g = (5 * i + 1) % 16;
        } else if (i < 48) {
          f = b ^ c ^ d;
          g = (3 * i + 5) % 16;
        } else {
          f = c ^ (b | (~d & 0xFFFFFFFF));
          g = (7 * i) % 16;
        }
        final tmp = d;
        d = c;
        c = b;
        final sum = (a + f + _k[i] + m[g]) & 0xFFFFFFFF;
        b = (b + _rotl(sum, _s[i])) & 0xFFFFFFFF;
        a = tmp;
      }

      a0 = (a0 + a) & 0xFFFFFFFF;
      b0 = (b0 + b) & 0xFFFFFFFF;
      c0 = (c0 + c) & 0xFFFFFFFF;
      d0 = (d0 + d) & 0xFFFFFFFF;
    }

    final out = StringBuffer();
    for (final v in <int>[a0, b0, c0, d0]) {
      for (var i = 0; i < 4; i++) {
        out.write(((v >> (8 * i)) & 0xFF).toRadixString(16).padLeft(2, '0'));
      }
    }
    return out.toString();
  }

  static int _rotl(int x, int n) => ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF;
}
