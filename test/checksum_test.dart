/// 校验算法单测：用公开标准向量验证自实现的 CRC32 / MD5
///
/// 这两个算法用于升级包完整性校验，算错会导致「明明包没问题却拒绝升级」，
/// 因此必须有独立于业务的可信基准。
library;

import 'dart:convert';

import 'package:bike_app/core/util/checksum.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CRC32 (IEEE 802.3)', () {
    test('标准向量 "123456789" = 0xCBF43926', () {
      final bytes = utf8.encode('123456789');
      expect(Crc32.compute(bytes), 0xCBF43926);
      expect(Crc32.hex(bytes), 'CBF43926');
    });

    test('空数据返回 0', () {
      expect(Crc32.compute(const <int>[]), 0);
      expect(Crc32.hex(const <int>[]), '00000000');
    });

    test('全 0 字节可复算，且与逐字节累加无关', () {
      final a = Crc32.compute(const <int>[0x00, 0x00, 0x00, 0x00]);
      final b = Crc32.compute(const <int>[0x00, 0x00, 0x00, 0x00]);
      expect(a, b);
      expect(a, isNot(0));
    });

    test('单字节差异必须改变结果（避免表未生效）', () {
      final a = Crc32.compute(const <int>[0x01, 0x02, 0x03]);
      final b = Crc32.compute(const <int>[0x01, 0x02, 0x04]);
      expect(a, isNot(b));
    });
  });

  group('MD5 (RFC 1321)', () {
    test('空串 = d41d8cd98f00b204e9800998ecf8427e', () {
      expect(Md5.hex(const <int>[]), 'd41d8cd98f00b204e9800998ecf8427e');
    });

    test('"abc" = 900150983cd24fb0d6963f7d28e17f72', () {
      expect(Md5.hex(utf8.encode('abc')), '900150983cd24fb0d6963f7d28e17f72');
    });

    test('"message digest" = f96b697d7cb7938d525a2f31aaf161d0', () {
      expect(Md5.hex(utf8.encode('message digest')),
          'f96b697d7cb7938d525a2f31aaf161d0');
    });

    test('字母表 = c3fcd3d76192e4007dfb496cca67e13b', () {
      expect(
        Md5.hex(utf8.encode('abcdefghijklmnopqrstuvwxyz')),
        'c3fcd3d76192e4007dfb496cca67e13b',
      );
    });

    test('超过 55 字节（跨 64 字节分块）仍正确', () {
      // RFC 1321 测试集：80 位数字串
      const s = '1234567890123456789012345678901234567890'
          '1234567890123456789012345678901234567890';
      expect(Md5.hex(utf8.encode(s)), '57edf4a22be3c955ac49da2e2107b67a');
    });
  });
}
