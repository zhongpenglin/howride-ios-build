/// KM5S 通讯协议 V1.0（天津金米特）
///
/// 帧：0x3A + 从机地址(0x1A) + 命令('S'/'R') + len + 数据(len) + SUM1 + SUM2 + 0x0D + 0x0A
/// * SUM = 地址 + 命令 + len + 数据（**不含**起始符 0x3A）
/// * SUM1 = SUM % 256，SUM2 = SUM / 256
library;

import 'vehicle_common.dart';

class PKm5s extends VehicleParser {
  @override
  String get id => 'km5s';

  @override
  String get name => 'KM5S 协议 V1.0';

  @override
  String get hint => '起始 0x3A · 地址 0x1A · 双字节和校验 · 0D 0A 结尾';

  static const int head = 0x3A;
  static const int slave = 0x1A;
  static const int cmdS = 0x53; // 'S' 系统参数设置
  static const int cmdR = 0x52; // 'R' 系统运行数据

  static const List<String> _wheelCodes = <String>[
    '16 inch',
    '18 inch',
    '20 inch',
    '22 inch',
    '24 inch',
    '26 inch',
    '700c',
    '28 inch',
  ];

  static const Map<int, String> _faults = <int, String>{
    0x21: '电流异常',
    0x22: '转把异常',
    0x23: '电机缺相',
    0x24: '电机霍尔异常',
    0x25: '刹车异常',
  };

  int? _len(List<int> b) {
    if (b.length < 8) return null;
    final len = b[3];
    if (len == 0 || len > 32) return null;
    if (b.length < len + 8) return null;
    if (b[len + 6] != 0x0D || b[len + 7] != 0x0A) return null;
    return len;
  }

  bool _sumOk(List<int> b, int len) {
    var sum = 0;
    for (var i = 1; i < 4 + len; i++) {
      sum += b[i] & 0xFF;
    }
    return (sum & 0xFF) == (b[len + 4] & 0xFF) &&
        ((sum >> 8) & 0xFF) == (b[len + 5] & 0xFF);
  }

  @override
  int score(List<int> b) {
    if (b.isEmpty || b[0] != head || b[1] != slave) return 0;
    final cc = b[2];
    if (cc != cmdS && cc != cmdR) return 0;
    final len = _len(b);
    if (len == null) return 0;
    if (!_sumOk(b, len)) return 0;
    return 97;
  }

  @override
  VehicleParseResult parse(List<int> b) {
    final len = _len(b);
    if (len == null) {
      return VehicleParseResult.empty(id, name);
    }
    final cc = b[2];
    final d = b.sublist(4, 4 + len);
    if (cc == cmdS) {
      if (len != 7) {
        return VehicleParseResult.fail(id, name, 'S 帧数据长度应为 7，实际 $len');
      }
      return _parseS(d, len);
    }
    if (len == 2) return _parseR(d, len);
    if (len == 5) return _parseReply(d, len);
    return VehicleParseResult.fail(id, name, '未定义的 R 帧长度 $len');
  }

  /// 'S' 系统参数设置（仪表 → 控制器）
  VehicleParseResult _parseS(List<int> d, int len) {
    final d1 = d[0];
    final d3 = d[2];
    final d4 = d[3];
    final d5 = d[4];
    final d7 = d[6];

    final voltSel = Bits.val(d5, 0xC0, 6);
    final voltText = const <int, String>{
          1: '24V',
          2: '36V',
          3: '48V'
        }[voltSel] ??
        '未定义($voltSel)';
    final uvNeg = Bits.bit(d4, 7);
    final uvDev = Bits.val(d4, 0x7F);
    final wheel = Bits.val(d7, 0x07);
    final limit = Bits.val(d7, 0xF8, 3) + 10;

    final f = <VehicleField>[
      VehicleField('助力方向', Bits.onOff(d1, 6, on: '反向', off: '正向')),
      VehicleField('助力起始磁钢', '${Bits.val(d1, 0x3F)}', unit: '个'),
      VehicleField('助力速度跟随', '${d[1]}'),
      VehicleField('转把随档位', Bits.onOff(d3, 7, on: '分档', off: '不分档')),
      VehicleField('转把 6km', Bits.onOff(d3, 6, on: '启用', off: '关闭')),
      VehicleField('缓启动', '${Bits.val(d3, 0x30, 4)}'),
      VehicleField('速度磁钢数', '${Bits.val(d3, 0x0F)}', unit: '个'),
      VehicleField(
          '系统欠压', '${uvNeg ? '-' : '+'}${(uvDev / 10).toStringAsFixed(1)}',
          unit: 'V', note: '基准 + 偏差'),
      VehicleField('系统电压', voltText),
      VehicleField('限流值', '${Bits.val(d5, 0x3F)}',
          unit: 'A', note: '正文标 0.5A/单位，但示例 0x8F 注明 15A，此处按示例取 1A/单位'),
      VehicleField('握手字节', '${d[5]}'),
      VehicleField('限速值', '$limit', unit: 'km/h'),
      VehicleField('轮径', _wheelCodes[wheel]),
    ];

    return VehicleParseResult(
      protocolId: id,
      protocolName: name,
      ok: true,
      fields: f,
      consumed: len + 8,
      notes: const <String>['方向：仪表 → 控制器（系统参数设置 S）'],
    );
  }

  /// 'R' 系统运行数据（仪表 → 控制器）
  VehicleParseResult _parseR(List<int> d, int len) {
    final d2 = d[1];
    final f = <VehicleField>[
      VehicleField('最大 PWM', '${d[0]}'),
      VehicleField('大灯', Bits.onOff(d2, 7, on: '开', off: '关')),
      VehicleField('电池容量', Bits.onOff(d2, 5, on: '偏低', off: '正常')),
      VehicleField('walk 功能', Bits.onOff(d2, 4, on: '启用', off: '关闭')),
      VehicleField('超速', Bits.onOff(d2, 0, on: '超速', off: '正常')),
    ];
    return VehicleParseResult(
      protocolId: id,
      protocolName: name,
      ok: true,
      fields: f,
      consumed: len + 8,
      notes: const <String>['方向：仪表 → 控制器（系统运行数据 R）'],
    );
  }

  /// 控制器回复（5 字节数据）
  VehicleParseResult _parseReply(List<int> d, int len) {
    final d1 = d[0];
    final amps = d[1] * 3;
    final ms = (d[2] << 8) | d[3];
    final d5 = d[4];
    final fault = _faults[d5];

    final f = <VehicleField>[
      VehicleField('欠压', Bits.onOff(d1, 7, on: '欠压', off: '正常')),
      VehicleField('运行电流', '$amps', unit: 'A', note: '原始值 ×3'),
      VehicleField('轮转一圈', ms == 0 ? '静止' : '$ms',
          unit: 'ms', note: ms > 3500 ? '超出 3500ms 上限' : null),
      VehicleField('握手字节/故障码', Bits.hex(d5)),
      VehicleField('故障', fault ?? (d5 == 0 ? '无' : '未定义故障码')),
    ];
    return VehicleParseResult(
      protocolId: id,
      protocolName: name,
      ok: true,
      fields: f,
      consumed: len + 8,
      notes: const <String>['方向：控制器 → 仪表（回复）'],
    );
  }
}
