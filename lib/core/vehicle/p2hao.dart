/// 锂电 2 号通信协议 A2.1（车泰斗）
///
/// 帧：地址(1) + 帧长(1) + 命令号(1) + 数据区(N) + 校验和(1)
/// * 帧长字段 = 整帧字节数
/// * 校验和 = 帧内除校验和自身外所有字节的 XOR
/// * 多字节先高后低（大端）
/// * 地址 0x01 = 仪表 → 控制器；0x02 = 控制器 → 仪表
library;

import 'vehicle_common.dart';

class P2Hao extends VehicleParser {
  @override
  String get id => 'p2hao';

  @override
  String get name => '锂电 2 号协议 A2.1';

  @override
  String get hint => '地址 0x01/0x02 · XOR 校验 · 20/14 字节';

  static const int addrMeter = 0x01;
  static const int addrCtrl = 0x02;

  int? _frameLen(List<int> b) {
    if (b.length < 5) return null;
    final len = b[1];
    if (len < 5 || len > b.length) return null;
    return len;
  }

  bool _xorOk(List<int> b, int len) {
    var x = 0;
    for (var i = 0; i < len - 1; i++) {
      x ^= b[i] & 0xFF;
    }
    return x == (b[len - 1] & 0xFF);
  }

  @override
  int score(List<int> b) {
    final len = _frameLen(b);
    if (len == null) return 0;
    if (b[2] != 0x01) return 0;
    final addr = b[0];
    if (addr != addrMeter && addr != addrCtrl) return 0;
    if (!_xorOk(b, len)) return 0;
    if (addr == addrMeter && len == 20) return 96;
    if (addr == addrCtrl && len == 14) return 96;
    return 58; // 长度非标准但结构与校验通过
  }

  @override
  VehicleParseResult parse(List<int> b) {
    final len = _frameLen(b);
    if (len == null) return VehicleParseResult.empty(id, name);
    final addr = b[0];
    if (addr == addrMeter || (addr != addrCtrl && len >= 20)) {
      return _parseMeter(b, len);
    }
    return _parseCtrl(b, len);
  }

  /// 仪表 → 控制器（20 字节）
  VehicleParseResult _parseMeter(List<int> b, int len) {
    if (len < 20) {
      return VehicleParseResult.fail(id, name, '仪表帧应为 20 字节，实际 $len');
    }
    final drive = b[3];
    final assist = b[4];
    final ctrl = b[5];
    final wheelRaw = (b[7] << 8) | b[8];
    final set2 = b[18];

    final f = <VehicleField>[
      VehicleField('驱动方式', _driveName(drive), note: 'raw $drive'),
      VehicleField('助力档位模式', _assistName(assist), note: 'raw $assist'),
      VehicleField('控制器工作', Bits.onOff(ctrl, 7, on: '工作', off: '停止')),
      VehicleField('启动方式', Bits.onOff(ctrl, 6, on: '非零启动', off: '零启动')),
      VehicleField('灯光', Bits.onOff(ctrl, 5, on: '开', off: '关')),
      VehicleField('通讯状态', Bits.onOff(ctrl, 4, on: '故障', off: '正常')),
      VehicleField('限速状态', Bits.onOff(ctrl, 2, on: '超速', off: '未超')),
      VehicleField('巡航状态', Bits.onOff(ctrl, 1, on: '巡航中', off: '非巡航')),
      VehicleField('测速磁钢数', '${b[6]}',
          unit: '个', note: b[6] <= 6 ? '≤6 为外测速' : '>6 为内测速'),
      VehicleField(
          '轮径', wheelRaw == 0 ? '未设置' : (wheelRaw / 10).toStringAsFixed(1),
          unit: 'inch'),
      VehicleField('助力灵敏度', '${b[9]}', unit: '脉冲'),
      VehicleField('助力启动强度', '${b[10]}', note: '0 最弱 / 5 最强'),
      VehicleField('内测速磁钢数', '${b[11]}', unit: '个'),
      VehicleField('限速值', '${b[12]}', unit: 'km/h'),
      VehicleField('控制器限流', '${b[13]}', unit: 'A'),
      VehicleField(
          '控制器欠压',
          ((b[14] << 8) | b[15]) == 0
              ? '未设置'
              : (((b[14] << 8) | b[15]) / 10).toStringAsFixed(1),
          unit: 'V'),
      VehicleField('转把 PWM', (((b[16] << 8) | b[17]) / 10).toStringAsFixed(1),
          unit: '%'),
      VehicleField('倒车', Bits.onOff(set2, 7, on: '是', off: '否')),
      VehicleField('自动巡航', Bits.onOff(set2, 6, on: '开', off: '关')),
      VehicleField('助力磁钢盘', _magnetDisc(Bits.val(set2, 0x0F)),
          note: 'raw 低 4 位 ${Bits.val(set2, 0x0F)}'),
    ];

    return VehicleParseResult(
      protocolId: id,
      protocolName: name,
      ok: true,
      fields: f,
      consumed: len,
      notes: <String>['方向：仪表 → 控制器'],
    );
  }

  /// 控制器 → 仪表（14 字节）
  VehicleParseResult _parseCtrl(List<int> b, int len) {
    if (len < 14) {
      return VehicleParseResult.fail(id, name, '控制器帧应为 14 字节，实际 $len');
    }
    final s1 = b[3];
    final s2 = b[4];
    final curRaw = (b[5] << 8) | b[6];
    final neg = (curRaw & 0x8000) != 0;
    final unit01 = (curRaw & 0x4000) != 0;
    final mag = curRaw & 0x3FFF;
    final amps = mag * (unit01 ? 0.1 : 1.0) * (neg ? -1 : 1);
    final speedMs = (b[8] << 8) | b[9];

    final faults = <String>[];
    if (Bits.bit(s1, 7)) faults.add('6km 巡航');
    if (Bits.bit(s1, 6)) faults.add('霍尔故障');
    if (Bits.bit(s1, 5)) faults.add('转把故障');
    if (Bits.bit(s1, 4)) faults.add('控制器故障');
    if (Bits.bit(s1, 3)) faults.add('欠压保护');
    if (Bits.bit(s1, 0)) faults.add('电机缺相');
    if (Bits.bit(s2, 6)) faults.add('助力传感器故障');
    if (Bits.bit(s2, 4)) faults.add('通讯故障');

    final f = <VehicleField>[
      VehicleField('运行电流', amps.toStringAsFixed(unit01 ? 1 : 0),
          unit: 'A', note: unit01 ? '0.1A 精度' : '1A 精度'),
      VehicleField('电流比例', '${b[7]}', unit: '%'),
      VehicleField('轮转一圈', speedMs == 0 ? '静止' : '$speedMs',
          unit: 'ms', note: speedMs > 30000 ? '超出 30s 上限，按 30000 计' : null),
      VehicleField('电池容量', '${b[10]}', unit: '%'),
      VehicleField('剩余里程', '${(b[11] << 8) | b[12]}', unit: 'km'),
      const VehicleField('电压基准', '未提供', note: '2 号协议控制器帧不含电压'),
      VehicleField('巡航', Bits.onOff(s1, 2, on: '巡航中', off: '非巡航')),
      VehicleField('充电', Bits.onOff(s2, 3, on: '充电中', off: '未充电')),
      VehicleField('断电刹把', Bits.onOff(s2, 5, on: '触发', off: '未触发')),
      VehicleField('车身水平', Bits.onOff(s2, 7, on: '水平', off: '非水平')),
      VehicleField('故障', faults.isEmpty ? '无' : faults.join('、')),
    ];

    return VehicleParseResult(
      protocolId: id,
      protocolName: name,
      ok: true,
      fields: f,
      consumed: len,
      notes: <String>[
        '方向：控制器 → 仪表',
        if (faults.isNotEmpty) '存在 ${faults.length} 项故障/状态位',
      ],
    );
  }

  String _driveName(int v) {
    switch (v) {
      case 0:
        return '助力驱动';
      case 1:
        return '电驱动';
      case 2:
        return '助力+电驱共存';
      default:
        return '未定义($v)';
    }
  }

  String _assistName(int v) {
    switch (v) {
      case 0:
        return '3 档助力';
      case 1:
        return '5 档助力';
      case 2:
        return '9 档助力';
      default:
        return '未定义($v)';
    }
  }

  String _magnetDisc(int v) {
    switch (v) {
      case 5:
        return '5 颗磁钢';
      case 8:
        return '8 颗磁钢';
      case 12:
        return '12 颗磁钢';
      default:
        return v == 0 ? '未设置' : '$v 颗';
    }
  }
}
