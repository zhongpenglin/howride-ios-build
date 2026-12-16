/// 一线通通讯协议（BMS 单线脉宽协议，无锡团标参考版本）
///
/// App 收到的是 MCU 解码后的字节帧，因此这里只做字节层解析。
/// * 公有报文：ID 0x01，固定 20 字节，SUM = 前 19 字节之和的低 8 位
/// * 私有报文：ID 0x3A，len 在第 3 字节，校验位于 len+3
/// * 多字节采用小端（Intel LSB），先低字节
library;

import 'vehicle_common.dart';

const Map<int, String> _cellMaterials = <int, String>{
  0x00: '默认保留',
  0x01: '磷酸铁锂',
  0x02: '锰酸锂',
  0x03: '三元锂',
  0x04: '钴酸锂',
  0x05: '聚合锂',
  0x06: '钛酸锂',
  0x07: '铅酸',
  0x08: '镍氢',
  0x09: '钠',
};

const Map<int, String> _faultTable = <int, String>{
  0x00: '没有故障',
  0x01: 'DOC2P 放电过流二级保护',
  0x02: 'DOC1P 放电过流一级保护',
  0x03: 'CUTP 低温充电保护',
  0x04: 'COTP 充电高温保护',
  0x05: 'DOTP 放电高温保护',
  0x06: 'UVP 欠压保护',
  0x07: 'OVP 过压保护',
  0x08: 'COCP 充电过流保护',
  0x09: 'DUTP 放电低温保护',
  0x0A: 'CMOSP 充电 MOS 故障',
  0x0B: 'DMOSP 放电 MOS 故障',
};

String _faultName(int code) {
  if (code <= 0x0B) return _faultTable[code] ?? '未定义';
  if (code >= 0x10 && code <= 0x1F) return '异常报警码 ${Bits.hex(code)}';
  if (code >= 0x20 && code <= 0x2F) return '预警码 ${Bits.hex(code)}';
  return '未定义故障码 ${Bits.hex(code)}';
}

String _batteryState(int v) {
  switch (v) {
    case 0:
      return '电池单独放电';
    case 1:
      return '电池单独充电';
    case 2:
      return '电池单独回馈';
    default:
      return '未定义($v)';
  }
}

String _chargeState(int v) {
  switch (v) {
    case 0x00:
      return '默认保留';
    case 0x01:
      return '满充停止';
    case 0x02:
      return '非法充电';
    case 0x03:
      return '电池保护（待恢复）';
    case 0x04:
      return '正在充电';
    default:
      return v == 0xFF ? '无效' : '预留(${Bits.hex(v)})';
  }
}

/// 公有报文（ID 0x01，20 字节）
class PYxtPublic extends VehicleParser {
  @override
  String get id => 'yxt_pub';

  @override
  String get name => '一线通 · 公有报文';

  @override
  String get hint => 'ID 0x01 · 固定 20 字节 · 和校验';

  @override
  int score(List<int> b) {
    if (b.length < 20 || b[0] != 0x01) return 0;
    // 2 号协议也用 0x01 开头，其第 2 字节是帧长；这里让位
    if (b[1] == 20 || b[1] == 14) return 0;
    var sum = 0;
    for (var i = 0; i < 19; i++) {
      sum += b[i] & 0xFF;
    }
    if ((sum & 0xFF) != b[19]) return 0;
    return 90;
  }

  @override
  VehicleParseResult parse(List<int> b) {
    if (b.length < 20) return VehicleParseResult.empty(id, name);
    final ver = b[1];
    final ratedV = yxtU16(b, 5) * 0.1;
    final ratedAh = yxtU16(b, 7) * 0.1;
    final soc = (b[9] * 0.5).clamp(0, 100).toDouble();
    final curV = yxtU16(b, 10) * 0.1;
    final curA = yxtU16(b, 12) * 0.1 - 500;
    final cell = b[4];
    final faultCode = b[17];
    final workState = b[18];

    final f = <VehicleField>[
      VehicleField('协议版本',
          '${Bits.hex(ver)}（主 ${Bits.val(ver, 0xF0, 4)} / 次 ${Bits.val(ver, 0x0F)}）'),
      VehicleField('电池厂商代码', b[2] == 0xFF ? '无效' : '${b[2]}'),
      VehicleField('电池型号', b[3] == 0xFF ? '无效' : '${Bits.val(b[3], 0x0F)}'),
      VehicleField(
          '电芯材料',
          cell == 0xFF
              ? '无效'
              : (_cellMaterials[cell] ?? '未知(${Bits.hex(cell)})')),
      VehicleField(
          '额定电压', yxtU16(b, 5) == 0xFFFF ? '无效' : ratedV.toStringAsFixed(1),
          unit: 'V'),
      VehicleField(
          '额定容量', yxtU16(b, 7) == 0xFFFF ? '无效' : ratedAh.toStringAsFixed(1),
          unit: 'Ah'),
      VehicleField('剩余电量', b[9] == 0xFF ? '无效' : soc.toStringAsFixed(1),
          unit: '%'),
      VehicleField(
          '当前电压', yxtU16(b, 10) == 0xFFFF ? '无效' : curV.toStringAsFixed(1),
          unit: 'V'),
      VehicleField(
          '当前电流', yxtU16(b, 12) == 0xFFFF ? '无效' : curA.toStringAsFixed(1),
          unit: 'A', note: '偏移 -500'),
      VehicleField('最高温度', b[14] == 0xFF ? '无效' : '${b[14] - 40}', unit: '℃'),
      VehicleField('最低温度', b[15] == 0xFF ? '无效' : '${b[15] - 40}', unit: '℃'),
      VehicleField('MOS 温度', b[16] == 0xFF ? '无效' : '${b[16] - 40}', unit: '℃'),
      VehicleField('故障', _faultName(faultCode),
          note: '故障码 ${Bits.hex(faultCode)}'),
      VehicleField('工作状态', _batteryState(Bits.val(workState, 0x0F))),
    ];

    return VehicleParseResult(
      protocolId: id,
      protocolName: name,
      ok: true,
      fields: f,
      consumed: 20,
      notes: const <String>['公有报文，长度固定 20 字节'],
    );
  }
}

/// 私有报文（ID 0x3A，长度可变）
class PYxtPrivate extends VehicleParser {
  @override
  String get id => 'yxt_priv';

  @override
  String get name => '一线通 · 私有报文';

  @override
  String get hint => 'ID 0x3A · 长度可变 · 和校验';

  int? _dataLen(List<int> b) {
    if (b.length < 5) return null;
    final len = b[2];
    if (len < 8) return null;
    if (b.length < len + 4) return null;
    return len;
  }

  @override
  int score(List<int> b) {
    if (b.isEmpty || b[0] != 0x3A) return 0;
    // KM5S 也用 0x3A 开头，但其第 2 字节固定 0x1A
    if (b.length > 1 && b[1] == 0x1A) return 0;
    final len = _dataLen(b);
    if (len == null) return 0;
    var sum = 0;
    for (var i = 0; i < len + 3; i++) {
      sum += b[i] & 0xFF;
    }
    if ((sum & 0xFF) != b[len + 3]) return 0;
    return 92;
  }

  @override
  VehicleParseResult parse(List<int> b) {
    final len = _dataLen(b);
    if (len == null) return VehicleParseResult.empty(id, name);
    final ver = b[1];
    int at(int i) => (3 + i) < b.length ? b[3 + i] : 0xFF;

    final socRaw = at(0);
    final voltRaw = yxtU16(b, 4);
    final curRaw = yxtU16(b, 6);
    final fault = at(8);
    final work = at(9);
    final bms = at(10);
    final cycles = yxtU16(b, 14);
    final maxCell = yxtU16(b, 16);
    final minCell = yxtU16(b, 18);
    // at(i) 的 i 是「序号 - 3」，序号 20/21/22 对应 at(17)/at(18)/at(19)
    final maxPos = at(17);
    final minPos = at(18);
    final maxBack = at(19);
    final chgV = yxtU16(b, 23);
    final chgI = at(22);
    final chgState = at(23);
    final hasCharge = len >= 24;

    final requestTarget = Bits.val(work, 0xE0, 5);

    final f = <VehicleField>[
      VehicleField('协议版本',
          '${Bits.hex(ver)}（主 ${Bits.val(ver, 0xF0, 4)} / 次 ${Bits.val(ver, 0x0F)}）'),
      VehicleField('数据长度', '$len', unit: '字节'),
      VehicleField('SOC',
          socRaw == 0xFF ? '无效' : (socRaw * 0.5).clamp(0, 100).toString(),
          unit: '%'),
      VehicleField(
          '当前电压', voltRaw == 0xFFFF ? '无效' : (voltRaw * 0.1).toStringAsFixed(1),
          unit: 'V'),
      VehicleField('当前电流',
          curRaw == 0xFFFF ? '无效' : (curRaw * 0.1 - 500).toStringAsFixed(1),
          unit: 'A', note: '偏移 -500'),
      VehicleField('最高/最低温度',
          '${at(5) == 0xFF ? '-' : at(5) - 40} / ${at(6) == 0xFF ? '-' : at(6) - 40}',
          unit: '℃'),
      VehicleField('MOS 温度', at(7) == 0xFF ? '无效' : '${at(7) - 40}', unit: '℃'),
      VehicleField('故障', _faultName(fault), note: '故障码 ${Bits.hex(fault)}'),
      VehicleField('电池状态', _batteryState(Bits.val(work, 0x07))),
      VehicleField(
          '请求应答设备',
          const <int, String>{
                0: '不需要应答',
                1: '充电器应答',
                2: 'ECU 应答',
                3: 'TBOX 应答',
              }[requestTarget] ??
              '预留($requestTarget)'),
      VehicleField('充电允许', Bits.onOff(bms, 0, on: '允许', off: '禁止')),
      VehicleField('充电器连接', Bits.onOff(bms, 2, on: '已连接', off: '未连接')),
      VehicleField('整车合法', Bits.onOff(bms, 3, on: '不合法', off: '合法')),
      VehicleField('放电 MOS', Bits.onOff(bms, 6, on: '开', off: '关')),
      VehicleField('充电 MOS', Bits.onOff(bms, 7, on: '开', off: '关')),
      VehicleField('循环次数', cycles == 0xFFFF ? '无效' : '$cycles', unit: '次'),
      VehicleField('最高单体', maxCell == 0xFFFF ? '无效' : '$maxCell', unit: 'mV'),
      VehicleField('最低单体', minCell == 0xFFFF ? '无效' : '$minCell', unit: 'mV'),
      VehicleField(
          '单体压差',
          (maxCell == 0xFFFF || minCell == 0xFFFF || maxCell < minCell)
              ? '无效'
              : '${maxCell - minCell}',
          unit: 'mV'),
      VehicleField('最高/最低单体位置',
          '${maxPos == 0xFF ? '-' : maxPos} / ${minPos == 0xFF ? '-' : minPos}'),
      VehicleField(
          '最大允许回馈', maxBack == 0xFF ? '无效' : (maxBack * 0.1).toStringAsFixed(1),
          unit: 'A'),
      if (hasCharge) ...<VehicleField>[
        VehicleField(
            '请求充电电压', chgV == 0xFFFF ? '无效' : (chgV * 0.1).toStringAsFixed(1),
            unit: 'V'),
        VehicleField(
            '请求充电电流', chgI == 0xFF ? '无效' : (chgI * 0.1).toStringAsFixed(1),
            unit: 'A'),
        VehicleField('充电状态', _chargeState(chgState)),
      ],
    ];

    return VehicleParseResult(
      protocolId: id,
      protocolName: name,
      ok: true,
      fields: f,
      consumed: len + 4,
      notes: <String>[
        '私有报文，长度可变（本帧 ${len + 4} 字节）',
        if (!hasCharge) '本帧未携带充电请求段（len < 24）',
      ],
    );
  }
}

/// 小端 16 位读取（越界返回 0xFFFF 表示无效）
int yxtU16(List<int> b, int off) {
  if (off + 1 >= b.length) return 0xFFFF;
  return (b[off] & 0xFF) | ((b[off + 1] & 0xFF) << 8);
}
