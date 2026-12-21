/// 车辆设置参数定义（协议 V1.5 3.2.1.5，共 18 项，6 组）
///
/// 参数编号与协议 P 码一致（P01…P29，中间缺 P11–P20、P26）；
/// 下发帧为 SEQ + P 码（Data1）+ 参数值（Data2，单字节），LEN=6。
/// P04 轮径与 P22 欠压值的 0.1 精度只在界面保留，下发时四舍五入为整数；
/// P10/P21/P23 的界面选项值与协议编码不同，由 [ParamDef.wireMap] 转换。
library;

import 'dart:convert';

enum ParamKind { segmented, toggle, number }

class ParamOption {
  final num value;
  final String label;
  const ParamOption(this.value, this.label);
}

class ParamDef {
  /// 参数编号（P01 → 1）
  final int index;
  final String name;
  final String group;
  final ParamKind kind;
  final num min;
  final num max;
  final num step;
  final String unit;
  final List<ParamOption> options;
  final String? note;
  final num defaultValue;

  /// 界面选项值 → 协议下行编码（V1.5）
  ///
  /// 例如 P10 界面 3/5 档对应协议编码 0/1；P21 界面 36/48/52V 对应 0/1/2；
  /// P23 界面 5/6/8/12 磁对应 0/1/2/3。为空时直接下发界面取整值。
  final Map<num, int>? wireMap;

  const ParamDef({
    required this.index,
    required this.name,
    required this.group,
    required this.kind,
    this.min = 0,
    this.max = 255,
    this.step = 1,
    this.unit = '',
    this.options = const <ParamOption>[],
    this.note,
    required this.defaultValue,
    this.wireMap,
  });

  String get code => 'P${index.toString().padLeft(2, '0')}';

  /// 下发值：裁剪到合法区间后取整；带 [wireMap] 的项换算为协议编码
  int encode(num value) {
    var v = value.round();
    if (v < min) v = min.round();
    if (v > max) v = max.round();
    if (v < 0) v = 0;
    if (v > 255) v = 255;
    final map = wireMap;
    if (map != null && map.isNotEmpty) {
      if (map.containsKey(value)) return map[value]!;
      if (map.containsKey(v)) return map[v]!;
      // 非标准选项：就近取一个选项编码，避免下发非法值
      num best = map.keys.first;
      var bestDiff = (best - value).abs().toDouble();
      for (final k in map.keys) {
        final d = (k - value).abs().toDouble();
        if (d < bestDiff) {
          bestDiff = d;
          best = k;
        }
      }
      return map[best]!;
    }
    return v;
  }

  String format(num value) {
    switch (kind) {
      case ParamKind.segmented:
        for (final o in options) {
          if (o.value == value) return o.label;
        }
        return '$value';
      case ParamKind.toggle:
        return value == 0 ? '关闭' : '开启';
      case ParamKind.number:
        final digits = step < 1 ? 1 : 0;
        return '${value.toStringAsFixed(digits)}${unit.isEmpty ? '' : ' $unit'}';
    }
  }

  bool valid(num value) => value >= min && value <= max;
}

class ParamCatalog {
  ParamCatalog._();

  static const String groupDisplay = '单位与显示';
  static const String groupTime = '时间与轮径';
  static const String groupPower = '动力与限制';
  static const String groupAssist = '骑行辅助';
  static const String groupGear = '档位与磁极';
  static const String groupVolt = '电压与协议';

  static const List<String> groups = <String>[
    groupDisplay,
    groupTime,
    groupPower,
    groupAssist,
    groupGear,
    groupVolt,
  ];

  static const List<ParamDef> all = <ParamDef>[
    // ---- 单位与显示 ----
    ParamDef(
      index: 1,
      name: '单位设置',
      group: groupDisplay,
      kind: ParamKind.segmented,
      options: <ParamOption>[
        ParamOption(0, '公制'),
        ParamOption(1, '英制'),
      ],
      defaultValue: 0,
    ),
    ParamDef(
      index: 2,
      name: '背光亮度',
      group: groupDisplay,
      kind: ParamKind.segmented,
      min: 1,
      max: 4,
      options: <ParamOption>[
        ParamOption(1, '1'),
        ParamOption(2, '2'),
        ParamOption(3, '3'),
        ParamOption(4, '4'),
      ],
      note: '1 最暗，4 最亮',
      defaultValue: 4,
    ),

    // ---- 时间与轮径 ----
    ParamDef(
      index: 3,
      name: '休眠时间',
      group: groupTime,
      kind: ParamKind.number,
      min: 0,
      max: 60,
      unit: 'min',
      note: '0 为不自动休眠',
      defaultValue: 5,
    ),
    ParamDef(
      index: 4,
      name: '轮径设置',
      group: groupTime,
      kind: ParamKind.number,
      min: 5,
      max: 50,
      step: 0.5,
      unit: 'inch',
      defaultValue: 26,
    ),

    // ---- 动力与限制 ----
    ParamDef(
      index: 5,
      name: '限速设置',
      group: groupPower,
      kind: ParamKind.number,
      min: 0,
      max: 100,
      unit: 'km/h',
      note: '0 为不限速，具体效果取决于控制器',
      defaultValue: 25,
    ),
    ParamDef(
      index: 7,
      name: '限制电流',
      group: groupPower,
      kind: ParamKind.number,
      min: 10,
      max: 20,
      unit: 'A',
      defaultValue: 15,
    ),
    ParamDef(
      index: 9,
      name: '运行模式',
      group: groupPower,
      kind: ParamKind.segmented,
      options: <ParamOption>[
        ParamOption(0, '纯助力'),
        ParamOption(1, '纯电动'),
        ParamOption(2, '混合'),
      ],
      defaultValue: 2,
    ),
    ParamDef(
      index: 22,
      name: '欠压值',
      group: groupPower,
      kind: ParamKind.number,
      min: 20,
      max: 55,
      step: 0.1,
      unit: 'V',
      note: '取值须在 P21−12 ~ P21 之间',
      defaultValue: 40,
    ),

    // ---- 骑行辅助 ----
    ParamDef(
      index: 6,
      name: '油门类型',
      group: groupAssist,
      kind: ParamKind.segmented,
      options: <ParamOption>[
        ParamOption(0, '正常转把'),
        ParamOption(1, '限速 6km/h'),
      ],
      note: '5S 协议参数，锂电 2 号协议下不生效',
      defaultValue: 0,
    ),
    ParamDef(
      index: 8,
      name: '定速巡航',
      group: groupAssist,
      kind: ParamKind.toggle,
      defaultValue: 0,
    ),
    ParamDef(
      index: 24,
      name: '助力灵敏度',
      group: groupAssist,
      kind: ParamKind.number,
      min: 1,
      max: 24,
      note: '静止状态下检测到第几个霍尔脉冲开始输出',
      defaultValue: 12,
    ),

    // ---- 档位与磁极 ----
    ParamDef(
      index: 10,
      name: '档位数量',
      group: groupGear,
      kind: ParamKind.segmented,
      options: <ParamOption>[
        ParamOption(3, '3 档'),
        ParamOption(5, '5 档'),
      ],
      wireMap: <num, int>{3: 0, 5: 1},
      defaultValue: 5,
    ),
    ParamDef(
      index: 23,
      name: '磁盘类型',
      group: groupGear,
      kind: ParamKind.segmented,
      options: <ParamOption>[
        ParamOption(5, '5 磁'),
        ParamOption(6, '6 磁'),
        ParamOption(8, '8 磁'),
        ParamOption(12, '12 磁'),
      ],
      wireMap: <num, int>{5: 0, 6: 1, 8: 2, 12: 3},
      defaultValue: 8,
    ),
    ParamDef(
      index: 25,
      name: '磁钢数量',
      group: groupGear,
      kind: ParamKind.number,
      min: 1,
      max: 60,
      note: '电机极对数的 2 倍',
      defaultValue: 1,
    ),

    // ---- 电压与协议 ----
    ParamDef(
      index: 21,
      name: '电压类型',
      group: groupVolt,
      kind: ParamKind.segmented,
      options: <ParamOption>[
        ParamOption(36, '36V'),
        ParamOption(48, '48V'),
        ParamOption(52, '52V'),
      ],
      wireMap: <num, int>{36: 0, 48: 1, 52: 2},
      defaultValue: 48,
    ),
    ParamDef(
      index: 27,
      name: '通讯协议',
      group: groupVolt,
      kind: ParamKind.segmented,
      options: <ParamOption>[
        ParamOption(0, '锂电 2 号'),
        ParamOption(1, '5S'),
      ],
      note: '修改后需重新握手',
      defaultValue: 0,
    ),
    ParamDef(
      index: 28,
      name: '启动模式',
      group: groupVolt,
      kind: ParamKind.segmented,
      options: <ParamOption>[
        ParamOption(0, '零启动'),
        ParamOption(1, '非零启动'),
      ],
      defaultValue: 0,
    ),
    ParamDef(
      index: 29,
      name: '里程清零',
      group: groupVolt,
      kind: ParamKind.segmented,
      options: <ParamOption>[
        ParamOption(0, '关机不清零'),
        ParamOption(1, '关机清零'),
      ],
      defaultValue: 0,
    ),
  ];

  static ParamDef? byCode(String code) {
    for (final p in all) {
      if (p.code == code) return p;
    }
    return null;
  }

  static ParamDef? byIndex(int index) {
    for (final p in all) {
      if (p.index == index) return p;
    }
    return null;
  }

  static List<ParamDef> byGroup(String group) =>
      all.where((p) => p.group == group).toList();

  /// 默认值表（未连接时展示，避免空白）
  static Map<String, num> defaults() => <String, num>{
        for (final p in all) p.code: p.defaultValue,
      };

  /// 交叉校验：返回空列表表示通过
  ///
  /// * P22 欠压值必须落在 P21−12 ~ P21 之间：V1.5 文档写 P21−6~P21，
  ///   但实机回传的欠压差值可达 8（48V → 40V），APP 暂按更宽的 −12 兜底；
  /// * P06 只在 5S 协议（P27 = 1）下生效
  static List<String> validate(Map<String, num> values) {
    final errs = <String>[];
    final p21 = values['P21'];
    final p22 = values['P22'];
    if (p21 != null && p22 != null) {
      if (p22 < p21 - 12 || p22 > p21) {
        errs.add('P22 欠压值须在 ${p21 - 12} ~ $p21 V 之间（当前 $p22 V）');
      }
    }
    for (final p in all) {
      final v = values[p.code];
      if (v == null) continue;
      if (!p.valid(v)) {
        errs.add('${p.code} ${p.name} 取值范围 ${p.min} ~ ${p.max}${p.unit}');
      }
    }
    return errs;
  }

  /// 与协议无关的提示（不做拦截，只在界面提示）
  static String? hintOf(Map<String, num> values, String code) {
    if (code == 'P06' && (values['P27'] ?? 0) == 0) {
      return '当前为锂电 2 号协议，该项不生效';
    }
    return null;
  }

  /* ---------------------- 配置 TXT 编解码（V2.1） ---------------------- */

  /// 配置文件的格式标识，写在文件头 `# 格式 Format：` 后面
  ///
  /// 只在格式发生不兼容变化时递增，导入端据此判断是否需要迁移。
  static const String txtFormat = 'howride/params/v1';

  /// 参数的界面值 → TXT 中的数值字面量
  ///
  /// P04（轮径，step 0.5）与 P22（欠压，step 0.1）保留一位小数，
  /// 其余取整——与界面输入框的呈现保持一致，读写往返不丢精度。
  static String rawOf(ParamDef def, num value) =>
      def.step < 1 ? value.toStringAsFixed(1) : value.round().toString();

  /// 生成参数正文（分组 + 逐行），文件头由调用方补
  ///
  /// 每行格式：`P01=0  # 单位设置 · 公制`。`=` 之后到行尾是数值，
  /// `#` 之后是给人看的注释，导入时整段丢弃，所以换语言不影响解析。
  static String encodeTxt(Map<String, num> values) {
    final b = StringBuffer();
    for (final g in groups) {
      b.writeln('# ---- $g ----');
      for (final p in byGroup(g)) {
        final v = values[p.code] ?? p.defaultValue;
        final extra = p.unit.isEmpty ? '' : '，${p.min}~${p.max} ${p.unit}';
        b.writeln('${p.code}=${rawOf(p, v)}  # ${p.name} · ${p.format(v)}$extra');
      }
      b.writeln();
    }
    return b.toString();
  }

  /// 解析配置 TXT
  ///
  /// 容错要点：
  /// * 只认行首（允许缩进）的 `P<数字>=<数值>`，`P1` 与 `P01` 等价；
  /// * `#` 之后一律当注释；空行、表头、说明文字自动跳过；
  /// * 自动剥离 UTF-8 BOM 与 `\r`（Windows 记事本改过的文件也能读）；
  /// * 同一编号出现多次时以最后一次为准。
  static ParamTxt parseTxt(String text) {
    final values = <String, num>{};
    final unknown = <String>[];
    final line = RegExp(r'^\s*P(\d{1,2})\s*=\s*(-?\d+(?:\.\d+)?)');
    for (final raw in const LineSplitter()
        .convert(text.replaceAll('\uFEFF', '').replaceAll('\r', ''))) {
      final body = raw.split('#').first;
      if (body.trim().isEmpty) continue;
      final m = line.firstMatch(body);
      if (m == null) continue;
      final code = 'P${int.parse(m.group(1)!).toString().padLeft(2, '0')}';
      final v = double.tryParse(m.group(2)!);
      if (v == null) continue;
      if (byCode(code) == null) {
        if (!unknown.contains(code)) unknown.add(code);
        continue;
      }
      values[code] = v;
    }
    return ParamTxt(values: values, unknownCodes: unknown);
  }
}

/// [ParamCatalog.parseTxt] 的结果
class ParamTxt {
  /// 参数字典（code → 界面值），只含协议里存在的编号
  final Map<String, num> values;

  /// 文件里出现但协议未定义的编号（如 P99），用于提示文件可能不属于本机型
  final List<String> unknownCodes;

  const ParamTxt({required this.values, this.unknownCodes = const <String>[]});
}

/// 车辆配置 TXT 的导入结果
///
/// 供界面组织提示：成功应用几项、哪些编号不认识、哪些值被拒（含原因）。
/// 导入只负责应用界面值并标脏，已连接时由界面调用 `pushDirtyParams`
/// 逐项下发（协议 V1.5 3.2.1.5 一帧一项）。
class ParamsImportResult {
  final int applied;
  final int matched;

  /// 无法识别的参数编号（如 P99）
  final List<String> unknownKeys;

  /// 被拒的项及原因（越界、交叉校验不过等）
  final List<String> errors;

  const ParamsImportResult({
    required this.applied,
    this.matched = 0,
    this.unknownKeys = const <String>[],
    this.errors = const <String>[],
  });

  bool get ok => applied > 0;
  int get skipped => matched - applied;
}

