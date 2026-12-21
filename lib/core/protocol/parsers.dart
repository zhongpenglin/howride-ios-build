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

/// 车辆设置整包上报（协议 V1.5 3.1.1.6，上行 CMD 0x06）
///
/// 数据域 Data0=SEQ（已由 [BikeFrame.body] 去掉），Data1..Data19 共 19 个字段。
/// 字段与 P 码的语义不完全一一对应，换算口径见 [toParamValues]。
class VehicleSettingsReport {
  /// Data1 电压类型：0:36V / 1:48V / 2:52V
  final int voltageType;

  /// Data2 欠压差值（所选电压 − 欠压值）
  final int underVoltDiff;

  /// Data3 磁盘类型：0:5磁 / 1:6磁 / 2:8磁 / 3:12磁
  final int diskType;

  /// Data4 轮径：5-50，精度 0.5（界面显示 = 该值 / 2）
  final int wheelRaw;

  /// Data5 磁钢数量（电机极对数的两倍）
  final int magnetCount;

  /// Data6 助力灵敏度：1-24
  final int assistSensitivity;

  /// Data7 通讯协议：0 锂电 2 号 / 1 5S
  final int commProtocol;

  /// Data8 启动模式：0 零启动 / 1 非零启动
  final int startMode;

  /// Data9 里程清零：0 关机不清零 / 1 关机清零
  final int odoClear;

  /// Data10 无操作自动休眠：0 OFF / 1-30 分钟
  final int sleepMinutes;

  /// Data11 亮度设置：0 AUTO / 1-3 数值（实机回传与写入的 P02 数值直通）
  final int brightness;

  /// Data12 标志位：BIT0 单位（0 KM/KM/H，1 MILE/MPH）、
  /// BIT1 定速巡航（0 ON，1 OFF）、BIT2 哨兵模式（1 ON，0 OFF）
  final int flags;

  /// Data13 限速值：1-100 KM/H
  final int speedLimit;

  /// Data14 驱动方式：0 纯助力 / 1 纯电驱动 / 2 助力+电驱动
  final int driveMode;

  /// Data15 助力档位模式：0:3 档 / 1:5 档
  final int gearMode;

  /// Data16 当前档位
  final int currentGear;

  /// Data17 氛围灯模式：0 关闭 / 1-9
  final int ambientMode;

  /// Data18 限流值：10-20 A
  final int currentLimit;

  /// Data19 预留
  final int reserved;

  const VehicleSettingsReport({
    required this.voltageType,
    required this.underVoltDiff,
    required this.diskType,
    required this.wheelRaw,
    required this.magnetCount,
    required this.assistSensitivity,
    required this.commProtocol,
    required this.startMode,
    required this.odoClear,
    required this.sleepMinutes,
    required this.brightness,
    required this.flags,
    required this.speedLimit,
    required this.driveMode,
    required this.gearMode,
    required this.currentGear,
    required this.ambientMode,
    required this.currentLimit,
    required this.reserved,
  });

  /// 电压类型编码 → 电压值（V）
  static const Map<int, int> voltageOptions = <int, int>{0: 36, 1: 48, 2: 52};

  /// 磁盘类型编码 → 磁钢数
  static const Map<int, int> diskOptions = <int, int>{0: 5, 1: 6, 2: 8, 3: 12};

  /// 助力档位模式编码 → 档位数
  static const Map<int, int> gearOptions = <int, int>{0: 3, 1: 5};

  int get voltageValue => voltageOptions[voltageType] ?? 48;

  /// 欠压值（V）= 所选电压 − Data2 欠压差值
  int get underVoltValue => voltageValue - underVoltDiff;

  /// 轮径（inch，界面显示值）
  double get wheelInch => wheelRaw / 2.0;

  bool get unitMile => (flags & 0x01) != 0;

  bool get cruiseOn => (flags & 0x02) == 0;

  bool get sentinelOn => (flags & 0x04) != 0;

  /// 换算为界面参数值（P 码编号 → 数值），供车辆设置页回填
  ///
  /// * P02 背光亮度：Data11 直通为 P02 档位（实机写入 P02=2 回传 Data11=2，
  ///   若再 +1 会导致界面点 2 后被回填成 3）；Data11=0（AUTO）按 1 兜底；
  /// * P04 轮径：Data4 精度 0.5，界面值 = Data4 / 2；
  /// * P08 定速巡航：Data12 BIT1 0=ON/1=OFF，取反后对应 P08 1=开启/0=关闭；
  /// * P21 电压类型：Data1 的 0/1/2 映射 36/48/52V；
  /// * P22 欠压值：所选电压 − Data2；
  /// * P23 磁盘类型：Data3 的 0/1/2/3 映射 5/6/8/12 磁；
  /// * P06 油门类型没有对应读取字段，不同步（保留界面原值）。
  Map<int, num> toParamValues() {
    final volt = voltageValue;
    return <int, num>{
      1: flags & 0x01, // P01 单位（Data12 BIT0）
      2: brightness < 1 ? 1 : (brightness > 4 ? 4 : brightness), // P02 亮度
      3: sleepMinutes, // P03 休眠时间
      4: wheelRaw / 2.0, // P04 轮径
      5: speedLimit, // P05 限速
      7: currentLimit, // P07 限流值
      8: (flags & 0x02) != 0 ? 0 : 1, // P08 定速巡航
      9: driveMode, // P09 运行模式
      10: gearOptions[gearMode] ?? 5, // P10 档位数量
      21: volt, // P21 电压类型
      22: volt - underVoltDiff, // P22 欠压值
      23: diskOptions[diskType] ?? 8, // P23 磁盘类型
      24: assistSensitivity, // P24 助力灵敏度
      25: magnetCount, // P25 磁钢数量
      27: commProtocol, // P27 通讯协议
      28: startMode, // P28 启动模式
      29: odoClear, // P29 里程清零（Data9）
    };
  }

  /// 供「工厂模式」帧详情展示
  Map<String, dynamic> toJson() => <String, dynamic>{
        'voltageType': voltageType,
        'voltage': voltageValue,
        'underVoltDiff': underVoltDiff,
        'underVolt': underVoltValue,
        'diskType': diskType,
        'diskMagnets': diskOptions[diskType] ?? diskType,
        'wheelRaw': wheelRaw,
        'wheelInch': wheelInch,
        'magnetCount': magnetCount,
        'assistSensitivity': assistSensitivity,
        'commProtocol': commProtocol,
        'startMode': startMode,
        'odoClear': odoClear,
        'sleepMinutes': sleepMinutes,
        'brightness': brightness,
        'flags': flags,
        'unitMile': unitMile,
        'cruiseOn': cruiseOn,
        'sentinelOn': sentinelOn,
        'speedLimit': speedLimit,
        'driveMode': driveMode,
        'gearMode': gearMode,
        'gearCount': gearOptions[gearMode] ?? 5,
        'currentGear': currentGear,
        'ambientMode': ambientMode,
        'currentLimit': currentLimit,
        'reserved': reserved,
      };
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

  /// 0x04 仪表绑定信息（协议 V1.5 3.1.1.4）
  ///
  /// Data1 = 绑定标志（0x55 已绑定，其他未绑定），Data2…Data7 = 蓝牙 MAC
  /// （高字节在前）。[BikeFrame.body] 已去掉 SEQ；为兼容不带绑定标志的
  /// 旧格式，body 只有 6 字节时直接取 6 字节作 MAC 并标记未绑定。
  static Map<String, dynamic>? mac(BikeFrame f) {
    final b = f.body;
    if (b.length < 6) return null;
    final hasFlag = b.length >= 7;
    final m = b.sublist(b.length - 6);
    return <String, dynamic>{
      'bytes': b,
      'bound': hasFlag && b[0] == 0x55,
      'flag': hasFlag ? b[0] : 0,
      'mac': m.map((e) => BikeProto.hex2(e)).join(':'),
    };
  }

  /// 0x05 故障码上报（协议 V1.5 3.1.1.5：SEQ + 类别 + 故障代码）
  ///
  /// [BikeFrame.body] 已去掉 SEQ，正常为 2 字节（类别/代码）；个别固件会在
  /// 一帧里连报多条（类别/代码成对出现），长度 >= 4 且为偶数时按对解析。
  static List<FaultRaw>? faultReport(BikeFrame f) {
    final d = f.body;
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

  /// 0x06 车辆设置整包（协议 V1.5 3.1.1.6：SEQ + Data1..Data19）
  ///
  /// 解析失败（数据不足 19 字节）返回 null，不构造伪设置。
  static VehicleSettingsReport? vehicleSettings(BikeFrame f) {
    final b = f.body;
    if (b.length < 19) return null;
    return VehicleSettingsReport(
      voltageType: b[0],
      underVoltDiff: b[1],
      diskType: b[2],
      wheelRaw: b[3],
      magnetCount: b[4],
      assistSensitivity: b[5],
      commProtocol: b[6],
      startMode: b[7],
      odoClear: b[8],
      sleepMinutes: b[9],
      brightness: b[10],
      flags: b[11],
      speedLimit: b[12],
      driveMode: b[13],
      gearMode: b[14],
      currentGear: b[15],
      ambientMode: b[16],
      currentLimit: b[17],
      reserved: b[18],
    );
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
        return <String, dynamic>{'raw': BikeProto.hex(f.body)};
      case BikeCmd.upSettings:
        return vehicleSettings(f)?.toJson();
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
      final r = vehicleSettings(f);
      if (r == null) return '$name · 数据不足（需 19 字节）';
      return '$name · ${r.voltageValue}V · 欠压${r.underVoltValue}V · '
          '轮径${r.wheelInch.toStringAsFixed(1)} · 限速${r.speedLimit}';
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
        return '$name · ${m['bound'] == true ? '已绑定' : '未绑定'} ${m['mac']}';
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
