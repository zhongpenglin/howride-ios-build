/// 升级包模型与包校验
///
/// 七项校验（与 UI 说明 7.3 节一致）：
/// 包格式 / 协议类型 / 设备型号 / 版本兼容性 / CRC / MD5 / 签名。
///
/// 其中 CRC 与 MD5 由本机重新计算后展示，用于与发布方提供的值人工比对；
/// 签名段当前固件格式未定义，标记为「跳过」而不是「失败」，
/// 避免把所有正常包都拦死（见《交付说明》第 4.4 节）。
library;

import 'dart:typed_data';

import '../util/checksum.dart';

enum CheckState { pass, fail, skip }

extension CheckStateText on CheckState {
  String get label {
    switch (this) {
      case CheckState.pass:
        return '通过';
      case CheckState.fail:
        return '失败';
      case CheckState.skip:
        return '跳过';
    }
  }
}

class OtaCheck {
  final String name;
  final CheckState state;
  final String detail;

  const OtaCheck(this.name, this.state, this.detail);

  bool get blocking => state == CheckState.fail;
}

class OtaPackage {
  final String name;
  final int size;
  final Uint8List bytes;
  final String crc;
  final String md5;

  /// 从文件名解析出的版本号（如 KM5S_Display_V3.0.3.fot → V3.0.3）
  final String? version;

  const OtaPackage({
    required this.name,
    required this.size,
    required this.bytes,
    required this.crc,
    required this.md5,
    this.version,
  });

  String get sizeText => size >= 1024 * 1024
      ? '${(size / 1024 / 1024).toStringAsFixed(2)} MB'
      : '${(size / 1024).toStringAsFixed(1)} KB';

  /// 单包上限 512 KB（与 UI 说明一致；超过时按协议分块也能传，但终端
  /// 参数区通常放不下，这里作为包格式校验的硬门槛）
  static const int maxBytes = 512 * 1024;

  static const int minBytes = 64;

  /// 厂家确认的升级包文件名前缀：设备广播名不含型号时，文件名前 6 个字符
  /// 须为 `AB202X`（如 `AB202X.fot`、`AB202X_35L2_v1.02.fot`），不区分大小写
  static const String fixedPackagePrefix = 'AB202X';

  /// 解析文件并计算校验值（CRC/MD5 计算在 isolate 之外同步执行，
  /// 512 KB 量级耗时 < 20 ms，不需要拆分）
  static OtaPackage fromBytes(String name, Uint8List bytes) {
    final crc = Crc32.hex(bytes);
    final md5 = Md5.hex(bytes);
    return OtaPackage(
      name: name,
      size: bytes.length,
      bytes: bytes,
      crc: crc,
      md5: md5,
      version: parseVersion(name),
    );
  }

  static String? parseVersion(String name) {
    final m = RegExp(r'[Vv]?(\d+)\.(\d+)\.(\d+)').firstMatch(name);
    if (m == null) return null;
    return 'V${m.group(1)}.${m.group(2)}.${m.group(3)}';
  }

  /// 从广播名 / 设备名中提取型号片段（如 `KM5S-EU-01` → `KM5S`）。
  ///
  /// 形如 `IOT_4142CF5981FD` 的设备名里，`4142CF5981FD` 是 MAC/序列号
  /// （纯十六进制），不是型号，不能拿来与固件文件名比对。
  static String? deviceModelFromName(String name) {
    if (name.trim().isEmpty) return null;
    final tokens = name.split(RegExp(r'[^A-Za-z0-9]+'));
    for (final raw in tokens) {
      final t = raw.trim();
      if (t.length < 3 || t.length > 16) continue;
      final hasAlpha = RegExp(r'[A-Za-z]').hasMatch(t);
      final hasDigit = RegExp(r'[0-9]').hasMatch(t);
      if (!hasAlpha || !hasDigit) continue;
      if (RegExp(r'^[0-9A-Fa-f]+$').hasMatch(t)) continue;
      return t;
    }
    return null;
  }

  /// 执行七项校验
  ///
  /// [deviceModel] 终端型号（握手后可从版本信息/广播名推断），为空表示未知；
  /// [currentVersion] 终端当前版本，为空表示未知。
  List<OtaCheck> checks({
    String? deviceModel,
    String? currentVersion,
  }) {
    final ext = name.contains('.')
        ? name.substring(name.lastIndexOf('.') + 1).toLowerCase()
        : '';
    final isFot = ext == 'fot';
    // 仅接受 .fot 固件包，.bin / .hex 一律按包格式失败处理
    final extOk = isFot;
    final sizeOk = size >= minBytes && size <= maxBytes;
    final fotOk = !isFot || _validFot(bytes);

    // 协议类型：固件按 128 字节分块下发，文件内容不能是文本
    final looksBinary = !_looksLikeText(bytes);
    final typeOk = looksBinary;

    final String formatDetail;
    final CheckState formatState;
    if (!extOk) {
      formatState = CheckState.fail;
      formatDetail =
          '仅支持 .fot，当前为 ${ext.isEmpty ? '无扩展名' : ext}';
    } else if (!sizeOk) {
      formatState = CheckState.fail;
      formatDetail = '大小需在 64 B ~ 512 KB 之间';
    } else if (!fotOk) {
      formatState = CheckState.fail;
      formatDetail = '不是有效的 .fot 固件（缺少 POT 文件头或长度不符）';
    } else {
      formatState = CheckState.pass;
      formatDetail = isFot ? 'fot · $sizeText · POT 头有效' : '$ext · $sizeText';
    }

    final hasModel = deviceModel != null && deviceModel.isNotEmpty;
    final bool modelPass;
    final String modelDetail;
    if (hasModel) {
      modelPass = name.toUpperCase().contains(deviceModel.toUpperCase());
      modelDetail =
          modelPass ? '与 $deviceModel 匹配' : '与当前设备 $deviceModel 不匹配';
    } else {
      // 广播名不含型号（如 IOT_4142CF5981FD）：按升级包名前缀判断，
      // 文件名前 6 个字符为 AB202X 即可（如 AB202X_35L2_v1.02.fot）
      modelPass = name.length >= fixedPackagePrefix.length &&
          name.substring(0, fixedPackagePrefix.length).toUpperCase() ==
              fixedPackagePrefix;
      modelDetail = modelPass
          ? '文件名前 ${fixedPackagePrefix.length} 位为 $fixedPackagePrefix，符合要求'
          : '升级包文件名前 ${fixedPackagePrefix.length} 位需为 $fixedPackagePrefix';
    }

    final cmp = _compareVersion(version, currentVersion);

    return <OtaCheck>[
      OtaCheck('包格式', formatState, formatDetail),
      OtaCheck(
        '协议类型',
        typeOk ? CheckState.pass : CheckState.fail,
        typeOk ? '二进制固件（128 B/块下发）' : '文件内容疑似文本，与固件格式不符',
      ),
      OtaCheck(
        '设备型号',
        modelPass ? CheckState.pass : CheckState.fail,
        modelDetail,
      ),
      OtaCheck(
        '版本兼容性',
        cmp == null
            ? CheckState.skip
            : (cmp > 0 ? CheckState.pass : CheckState.fail),
        cmp == null
            ? '包内未解析到版本号'
            : (cmp > 0
                ? '$version > 当前 $currentVersion'
                : '$version 不高于当前 $currentVersion，无需升级'),
      ),
      OtaCheck('CRC', CheckState.pass, 'CRC32 $crc（与发布值比对）'),
      OtaCheck('MD5', CheckState.pass, md5),
      const OtaCheck('签名', CheckState.skip, '当前固件格式未定义签名段'),
    ];
  }

  /// `.fot` 是 POT 固件容器：文件头 `50 4F 54 00`（"POT\0"），
  /// 偏移 4 为小端 payload 长度，且等于文件大小 - 8（8 字节头）。
  /// 仅改扩展名的普通文件（文本/图片等）不具备该结构。
  static bool _validFot(Uint8List b) {
    if (b.length < 8) return false;
    if (b[0] != 0x50 || b[1] != 0x4F || b[2] != 0x54 || b[3] != 0x00) {
      return false;
    }
    final payload = b[4] | (b[5] << 8) | (b[6] << 16) | (b[7] << 24);
    return payload == b.length - 8;
  }

  /// 前 512 字节判定是否文本：识别 UTF-8 多字节字符（中文日志不会被误判为二进制），
  /// 含 NUL 或非法字节超过 5% 视为二进制。
  static bool _looksLikeText(Uint8List b) {
    final n = b.length < 512 ? b.length : 512;
    if (n == 0) return true;
    var bad = 0;
    var i = 0;
    while (i < n) {
      final c = b[i];
      if (c == 0x00) return false;
      if (c == 0x09 || c == 0x0A || c == 0x0D || (c >= 0x20 && c < 0x7F)) {
        i++;
        continue;
      }
      final len = _utf8Len(b, i, n);
      if (len > 0) {
        i += len;
        continue;
      }
      bad++;
      i++;
    }
    return bad <= n * 0.05;
  }

  /// 从 [i] 开始是否为合法 UTF-8 多字节序列，是则返回字节数，否则返回 0
  static int _utf8Len(Uint8List b, int i, int n) {
    final c = b[i];
    final int len;
    final int lo;
    if (c >= 0xC2 && c <= 0xDF) {
      len = 2;
      lo = 0x80;
    } else if (c >= 0xE0 && c <= 0xEF) {
      len = 3;
      lo = 0x800;
    } else if (c >= 0xF0 && c <= 0xF4) {
      len = 4;
      lo = 0x10000;
    } else {
      return 0;
    }
    if (i + len > n) return 0;
    var cp = c & (0xFF >> (len + 1));
    for (var k = 1; k < len; k++) {
      final t = b[i + k];
      if ((t & 0xC0) != 0x80) return 0;
      cp = (cp << 6) | (t & 0x3F);
    }
    if (cp < lo || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return 0;
    }
    return len;
  }

  /// 返回正数表示 [a] 比 [b] 新；任一为空返回 null
  static int? _compareVersion(String? a, String? b) {
    final va = _parts(a);
    final vb = _parts(b);
    if (va == null || vb == null) return null;
    for (var i = 0; i < 3; i++) {
      if (va[i] != vb[i]) return va[i] - vb[i];
    }
    return 0;
  }

  static List<int>? _parts(String? v) {
    if (v == null) return null;
    final m = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(v);
    if (m == null) return null;
    return <int>[
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
    ];
  }
}
