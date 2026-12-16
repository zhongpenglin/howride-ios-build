/// 上行帧解析器（MCU → APP）
library;

import 'dart:math' as math;

import 'commands.dart';
import 'frame.dart';

/// 故障码原始条目（类别 + 代码）
class FaultRaw {
  final int category;
  final int code;

  const FaultRaw(this.category, this.code);

  @override
  String toString() =>
      'cat=0x${category.toRadixString(16)} code=0x${code.toRadixString(16)}';
}

/// 车辆设置单条（P 码 + 参数值，协议 3.1.1.6）
class ParamReport {
  /// 参数编号（P01 → 1）
  final int index;

  /// 终端回传的参数值（单字节）
  final int value;

  const ParamReport(this.index, this.value);

  String get code => 'P${index.toString().padLeft(2, '0')}';

  @override
  String toString() => '$code=$value';
}

class BikeParsers {
  BikeParsers._();

  /// 0x01 仪表版本信息
  ///
  /// 协议标准是「Data1 = 长度，Data2… = 版本字符串」，但不同终端有几种写法。
  /// 版本号解析失败会连带判定握手失败（心跳都不启动），所以宁松勿严，按可能性
  /// 从高到低依次尝试：纯文本 → 长度前缀 + 文本 → BCD → 二进制分量 → HEX 兜底。
  static Map<String, dynamic>? version(BikeFrame f) {
    final b = f.body;
    if (b.isEmpty) {
      return const <String, dynamic>{
        'version': '',
        'format': 'empty',
        'raw': ''
      };
    }

    // ① 整段就是文本（无长度前缀）
    if (_isText(b) && _looksVersion(b)) {
      return <String, dynamic>{
        'version': BikeProto.decodeUtf8(b).trim(),
        'format': 'text',
        'raw': BikeProto.hex(b),
      };
    }

    // ② 长度前缀 + 文本（协议标准写法）
    if (b.length >= 2) {
      final n = b[0];
      final take = math.min(n, b.length - 1);
      if (n > 0 && take > 0) {
        final raw = b.sublist(1, 1 + take);
        if (_isText(raw) && _looksVersion(raw)) {
          return <String, dynamic>{
            'version': BikeProto.decodeUtf8(raw).trim(),
            'format': 'len+text',
            'declaredLen': n,
            'actualLen': take,
            'raw': BikeProto.hex(b),
          };
        }
      }
    }

    // ③ BCD 两字节：0x01 0x23 → 1.23
    if (b.length == 2 && _isBcd(b[0]) && _isBcd(b[1])) {
      final major = (b[0] >> 4) * 10 + (b[0] & 0x0F);
      final minor = (b[1] >> 4) * 10 + (b[1] & 0x0F);
      return <String, dynamic>{
        'version': '$major.${minor.toString().padLeft(2, '0')}',
        'format': 'bcd',
        'raw': BikeProto.hex(b),
      };
    }

    // ④ 二进制分量：0x01 0x02 0x03 → 1.2.3
    if (b.length <= 4 && b.every((e) => e < 0x64)) {
      return <String, dynamic>{
        'version': b.join('.'),
        'format': 'bytes',
        'raw': BikeProto.hex(b),
      };
    }

    // ⑤ HEX 兜底：至少让用户看到终端到底回了什么
    return <String, dynamic>{
      'version': 'HEX ${BikeProto.hex(b)}',
      'format': 'hex',
      'raw': BikeProto.hex(b),
    };
  }

  static bool _isText(List<int> b) {
    if (b.isEmpty) return false;
    for (final c in b) {
      if (c == 0x7F) return false;
      if (c < 0x20 && c != 0x09) return false;
    }
    return true;
  }

  static bool _looksVersion(List<int> b) {
    for (final c in b) {
      final digit = c >= 0x30 && c <= 0x39;
      final alpha = (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
      if (digit || alpha) return true;
    }
    return false;
  }

  static bool _isBcd(int v) => (v >> 4) <= 9 && (v & 0x0F) <= 9;

  /// 0x02 车身协议原始数据帧：Data1 = 长度，Data2… = 原始帧
  static Map<String, dynamic>? bodyFrame(BikeFrame f) {
    if (f.body.isEmpty) return null;
    final n = f.body[0];
    final take = math.min(n, f.body.length - 1);
    final raw = take <= 0 ? <int>[] : f.body.sublist(1, 1 + take);
    return <String, dynamic>{
      'bytes': raw,
      'declaredLen': n,
      'actualLen': take,
      'truncated': take < n,
    };
  }

  /// 0x03 日志信息：Data1 = 长度，Data2… = 文本
  static Map<String, dynamic>? logText(BikeFrame f) {
    if (f.body.isEmpty) return null;
    final n = f.body[0];
    final take = math.min(n, f.body.length - 1);
    final raw = take <= 0 ? <int>[] : f.body.sublist(1, 1 + take);
    return <String, dynamic>{
      'text': BikeProto.decodeUtf8(raw).trim(),
      'declaredLen': n,
      'actualLen': take,
      'truncated': take < n,
    };
  }

  /// 0x04 MAC 地址上报
  ///
  /// 文档写 Data1(最高位)…Data7(最低位) 共 7 字节，比标准 MAC 多一个字节，
  /// 这里取最低 6 字节作为 MAC，原始字节一并返回，便于诊断。
  static Map<String, dynamic>? mac(BikeFrame f) {
    final b = f.body;
    if (b.length < 6) return null;
    final m = b.length > 6 ? b.sublist(b.length - 6) : b;
    return <String, dynamic>{
      'bytes': b,
      'mac': m.map((e) => BikeProto.hex2(e)).join(':'),
    };
  }

  /// 0x05 故障码上报（无 SEQ：Data0 = 类别，Data1 = 代码）
  ///
  /// 个别固件会在一帧里连报多条（类别/代码成对出现），长度 >= 4 且为偶数时按对解析。
  static List<FaultRaw>? faultReport(BikeFrame f) {
    final d = f.data;
    if (d.length < 2) return null;
    if (d.length >= 4 && d.length.isEven) {
      final out = <FaultRaw>[];
      for (var i = 0; i + 1 < d.length; i += 2) {
        out.add(FaultRaw(d[i], d[i + 1]));
      }
      return out;
    }
    return <FaultRaw>[FaultRaw(d[0], d[1])];
  }

  /// 0x06 车辆设置信息（读取，无 SEQ：Data0 = P 码，Data1 = 参数值）
  ///
  /// 协议 3.1.1.6 的 Length 固定 5、数据域只有两个字节，因此终端是
  /// **一帧一项**地回设置。为兼容把多项塞进一帧的固件，长度 >= 4 且为偶数时
  /// 按「P 码 / 值」成对解析。
  static List<ParamReport>? settings(BikeFrame f) {
    final d = f.data;
    if (d.length < 2) return null;
    if (d.length >= 4 && d.length.isEven) {
      final out = <ParamReport>[];
      for (var i = 0; i + 1 < d.length; i += 2) {
        out.add(ParamReport(d[i], d[i + 1]));
      }
      return out;
    }
    return <ParamReport>[ParamReport(d[0], d[1])];
  }

  /// 0x07 车辆基础信息上报（协议 V1.5 3.1.1.7）
  ///
  /// 协议表格未列 SEQ，但实机帧数据域首字节为 SEQ（与其他上行帧共用递增
  /// 序号），其后 21 字节才是 Data0~Data20；[BikeFrame.body] 已去掉 SEQ。
  static Map<String, dynamic>? basicInfo(BikeFrame f) {
    final d = f.body;
    if (d.length < 21) return null;
    final mile = (d[4] & 0x01) != 0; // Data4 Bit0：0=KM(KM/H) 1=mile(MPH)
    final voltRaw = (d[2] << 8) | d[3];
    final odoRaw = (d[7] << 16) | (d[8] << 8) | d[9];
    return <String, dynamic>{
      'locked': d[0] == 1,
      'soc': d[1],
      'volt': voltRaw / 10.0,
      'mile': mile,
      'status': d[4],
      'speed': mile ? d[5] * 1.609344 : d[5].toDouble(),
      'gear': d[6],
      'odo': mile ? odoRaw * 1.609344 : odoRaw / 10.0,
      'trip': ((d[10] << 8) | d[11]) / 10.0,
      'range': ((d[12] << 8) | d[13]) / 10.0,
      'fault1': d[14],
      'alarm2': d[15],
      'powerOn': d[16] == 1,
      'avgSpeed': d[17],
      'maxSpeed': d[18],
      'rideMinutes': (d[19] << 8) | d[20],
    };
  }

  /// 0xE1 升级请求进入应答：Data1 应为 0x88
  static Map<String, dynamic>? otaAllow(BikeFrame f) => <String, dynamic>{
        'allowed': f.body.isNotEmpty && f.body[0] == 0x88,
        'raw': f.body.isEmpty ? 0 : f.body[0],
      };

  /// 0xE2 升级数据包请求：SEQ + Data1…Data4 = 块号（大端，从 0 开始）
  ///
  /// 返回的 `seq` 是 MCU 索块请求的 SEQ，APP 回 0xE3 数据块时须原样回显。
  static Map<String, dynamic>? otaBlockReq(BikeFrame f) {
    if (f.body.length < 4) return null;
    return <String, dynamic>{
      'seq': f.seq,
      'block': BikeProto.u32be(f.body, 0),
    };
  }

  /// 0xE3 升级结果状态：Data1 = 1/2/3
  static Map<String, dynamic>? otaResult(BikeFrame f) {
    if (f.body.isEmpty) return null;
    final code = f.body[0];
    return <String, dynamic>{
      'code': code,
      'text': OtaResultCode.textOf(code),
      'ok': code == OtaResultCode.ok,
    };
  }

  /// 按命令码分发解析，未定义命令返回 null
  static Map<String, dynamic>? parse(BikeFrame f) {
    if (f.toMcu) return null;
    switch (f.cmd) {
      case BikeCmd.upVersion:
        return version(f);
      case BikeCmd.upBodyFrame:
        return bodyFrame(f);
      case BikeCmd.upLog:
        return logText(f);
      case BikeCmd.upMac:
        return mac(f);
      case BikeCmd.upFault:
      case BikeCmd.upSettings:
        // 两者都无 SEQ、首字节即业务数据，由各自的专用方法处理，
        // 这里只报「已识别」，避免通用解析把 P 码当成 SEQ
        return <String, dynamic>{'raw': BikeProto.hex(f.data)};
      case BikeCmd.upBasic:
        return basicInfo(f);
      case BikeCmd.upOtaAllow:
        return otaAllow(f);
      case BikeCmd.upOtaBlock:
        return otaBlockReq(f);
      case BikeCmd.upOtaResult:
        return otaResult(f);
      default:
        return null;
    }
  }

  /// 协议列表中的一行摘要
  static String summarize(BikeFrame f) {
    final name = bikeCmdName(f.cmd, toMcu: f.toMcu);
    if (f.cmd == BikeCmd.upFault) {
      final items = faultReport(f);
      if (items == null) return '$name · 数据不足';
      return '$name · ${items.length} 条'
          '${items.isEmpty ? '' : '（${FaultCategory.nameOf(items.first.category)} '
              '0x${BikeProto.hex2(items.first.code)}）'}';
    }
    if (f.cmd == BikeCmd.upSettings) {
      final items = settings(f);
      if (items == null) return '$name · 数据不足';
      if (items.isEmpty) return '$name · 空';
      return items.length == 1
          ? '$name · ${items.first.code}=${items.first.value}'
          : '$name · ${items.length} 项';
    }
    final m = parse(f);
    if (m == null) {
      return f.data.isEmpty ? name : '$name · ${BikeProto.hex(f.data)}';
    }
    switch (f.cmd) {
      case BikeCmd.upVersion:
        final v = (m['version'] as String?) ?? '';
        return v.isEmpty ? '$name · 空版本' : '$name · $v';
      case BikeCmd.upBodyFrame:
        final n = m['actualLen'] as int;
        return '$name · $n 字节${(m['truncated'] as bool) ? '（已截断）' : ''}';
      case BikeCmd.upLog:
        final t = (m['text'] as String).replaceAll('\n', ' ').trim();
        return '$name · ${t.length > 40 ? '${t.substring(0, 40)}…' : t}';
      case BikeCmd.upMac:
        return '$name · ${m['mac']}';
      case BikeCmd.upBasic:
        final speed = (m['speed'] as num).toStringAsFixed(0);
        return '$name · 电量${m['soc']}% ${m['volt']}V ${speed}km/h';
      case BikeCmd.upOtaAllow:
        return (m['allowed'] as bool) ? '$name · 已允许' : '$name · 拒绝';
      case BikeCmd.upOtaBlock:
        return '$name · 第 ${m['block']} 块';
      case BikeCmd.upOtaResult:
        return '$name · ${m['text']}';
      default:
        return name;
    }
  }
}
