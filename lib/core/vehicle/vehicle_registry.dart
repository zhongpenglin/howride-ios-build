/// 车身协议注册表：自动识别 + 手动指定
library;

import 'p2hao.dart';
import 'pkm5s.dart';
import 'pyxt.dart';
import 'vehicle_common.dart';

class VehicleRegistry {
  VehicleRegistry._();

  /// 自动识别
  static const String auto = 'auto';

  static final List<VehicleParser> parsers = <VehicleParser>[
    P2Hao(),
    PKm5s(),
    PYxtPublic(),
    PYxtPrivate(),
  ];

  static VehicleParser? byId(String id) {
    for (final p in parsers) {
      if (p.id == id) return p;
    }
    return null;
  }

  static String nameOf(String id) =>
      id == auto ? '自动识别' : (byId(id)?.name ?? id);

  /// 各协议对本帧的置信度
  static Map<String, int> scores(List<int> bytes) {
    final m = <String, int>{};
    for (final p in parsers) {
      m[p.id] = p.score(bytes);
    }
    return m;
  }

  /// 按指定协议解析；[id] 为 [auto] 时自动选最高分
  static VehicleParseResult parse(String id, List<int> bytes) {
    if (bytes.isEmpty) {
      return VehicleParseResult.fail(id, nameOf(id), '空数据');
    }
    if (id != auto) {
      final p = byId(id);
      if (p == null) return VehicleParseResult.fail(id, id, '未知协议');
      final s = p.score(bytes);
      if (s == 0) {
        return VehicleParseResult.fail(
            p.id, p.name, '数据不符合 ${p.name} 帧结构（长度/地址/校验不匹配）');
      }
      return p.parse(bytes);
    }

    VehicleParser? best;
    var bestScore = 0;
    for (final p in parsers) {
      final s = p.score(bytes);
      if (s > bestScore) {
        bestScore = s;
        best = p;
      }
    }
    if (best == null) {
      return VehicleParseResult.fail(
        auto,
        '自动识别',
        '未匹配任何已知协议（${bytes.length} 字节，首字节 '
            '0x${bytes.first.toRadixString(16).toUpperCase().padLeft(2, '0')}）',
      );
    }
    final r = best.parse(bytes);
    if (!r.ok) return r;
    return VehicleParseResult(
      protocolId: r.protocolId,
      protocolName: r.protocolName,
      ok: true,
      fields: r.fields,
      consumed: r.consumed,
      notes: <String>[
        ...r.notes,
        '自动识别置信度 $bestScore%',
        if (r.consumed > 0 && bytes.length > r.consumed)
          '尾部还有 ${bytes.length - r.consumed} 字节未解析',
      ],
    );
  }
}
