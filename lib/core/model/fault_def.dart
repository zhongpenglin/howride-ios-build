/// 故障诊断知识库（E01–E10）与协议故障码映射
///
/// 说明：协议 3.1.1.5 上报的是「故障类别 + 故障代码」两个字节，并没有 E 码概念；
/// E01–E10 是需求规格里定义的排查知识条目。两者的对应关系由 [byWire] 描述，
/// 属于本工程的约定（见《交付说明》第 4.3 节），终端侧确认后只需改这张表。
library;

enum FaultSeverity { high, mid, low }

extension FaultSeverityText on FaultSeverity {
  String get label {
    switch (this) {
      case FaultSeverity.high:
        return '严重';
      case FaultSeverity.mid:
        return '一般';
      case FaultSeverity.low:
        return '提示';
    }
  }
}

class FaultDef {
  final String code;
  final String name;

  /// 业务分类（电池/电机/电源/控制器/传感器/通讯/仪表）
  final String category;
  final FaultSeverity severity;
  final String desc;
  final List<String> causes;
  final List<String> steps;

  /// 关联参数（P 码）
  final String params;

  /// 触发条件
  final String when;

  /// 协议故障类别（3.1.1.5 Data0），无对应时为 null
  final int? wireCategory;

  /// 协议故障代码（3.1.1.5 Data1），无对应时为 null
  final int? wireCode;

  const FaultDef({
    required this.code,
    required this.name,
    required this.category,
    required this.severity,
    required this.desc,
    required this.causes,
    required this.steps,
    required this.params,
    required this.when,
    this.wireCategory,
    this.wireCode,
  });
}

class FaultCatalog {
  FaultCatalog._();

  /// 演示模式下上报的故障（与 UI 原型一致）
  static const List<String> demoActive = <String>[
    'E01',
    'E03',
    'E05',
    'E07',
    'E09',
  ];

  static const List<FaultDef> all = <FaultDef>[
    FaultDef(
      code: 'E01',
      name: '电池欠压',
      category: '电池',
      severity: FaultSeverity.high,
      desc: '电池组电压低于欠压保护阈值，控制器限制输出功率。',
      causes: <String>[
        '电池电量过低或长时间未充电',
        '电池组单节一致性差，存在落后单体',
        '放电回路接插件氧化、接触电阻偏大',
        'P22 欠压值设置高于实际电池平台',
      ],
      steps: <String>[
        '读取实时电压，与 P21、P22 设定值对比',
        '满电静置 30 分钟后复测，排除电量不足',
        '逐串测量单体电压，定位落后单体',
        '检查电池接插件与线束压降',
      ],
      params: 'P21 电压类型 · P22 欠压值',
      when: '电压持续 3 s 低于 P22 阈值',
      wireCategory: 0x01,
      wireCode: 0x01,
    ),
    FaultDef(
      code: 'E02',
      name: '电池过流',
      category: '电池',
      severity: FaultSeverity.high,
      desc: '放电电流超过保护阈值，BMS 切断或限制输出。',
      causes: <String>[
        '长坡重载持续大电流放电',
        '电机绕组局部短路导致电流异常',
        '限流参数 P07 设置偏大',
        '采样电阻或电流传感器漂移',
      ],
      steps: <String>[
        '读取实时电流并与 P07 对比',
        '空载转动电机，观察电流是否异常偏高',
        '核对 P07 限制电流设置',
        '必要时用钳形表校验实际电流',
      ],
      params: 'P07 限制电流',
      when: '电流超过阈值持续 2 s',
      wireCategory: 0x01,
      wireCode: 0x02,
    ),
    FaultDef(
      code: 'E03',
      name: '电机霍尔异常',
      category: '电机',
      severity: FaultSeverity.high,
      desc: '电机霍尔信号缺失或相位错误，无法正常换相。',
      causes: <String>[
        '霍尔线束断路、短路或接插件松动',
        '霍尔元件损坏或受潮',
        '电机相线与霍尔线接错',
        '控制器霍尔检测电路故障',
      ],
      steps: <String>[
        '检查霍尔接插件是否插紧、有无进水',
        '万用表测量霍尔供电 5 V 是否正常',
        '手动转动轮毂，观察三路霍尔跳变',
        '替换霍尔组件后复测',
      ],
      params: 'P23 磁盘类型 · P25 磁钢数量',
      when: '连续 3 个换相周期无有效霍尔信号',
      wireCategory: 0x02,
      wireCode: 0x01,
    ),
    FaultDef(
      code: 'E04',
      name: '电机过温',
      category: '电机',
      severity: FaultSeverity.mid,
      desc: '电机绕组或壳体温度超过告警阈值，功率受限。',
      causes: <String>[
        '长时间爬坡或重载运行',
        '电机散热结构堵塞、导热硅脂老化',
        '环境温度过高且持续高负荷',
        '温度传感器采样偏差',
      ],
      steps: <String>[
        '停机冷却后复测温度',
        '检查电机表面散热与异物遮挡',
        '核对负载与骑行工况',
        '对比环境温度判断是否为传感器偏差',
      ],
      params: '—',
      when: '绕组温度 ≥ 110 ℃ 持续 10 s',
      wireCategory: 0x02,
      wireCode: 0x02,
    ),
    FaultDef(
      code: 'E05',
      name: '电源输出异常',
      category: '电源',
      severity: FaultSeverity.high,
      desc: '控制器内部 5 V / 12 V 辅助电源超出允许范围。',
      causes: <String>[
        '辅助电源负载短路（转把、刹车、霍尔）',
        '控制器内部电源模块损坏',
        '线束磨破对地短路',
        '电池电压波动过大',
      ],
      steps: <String>[
        '断开外设，测量 5 V 输出是否恢复',
        '逐一接入转把、刹车、霍尔排查短路点',
        '检查线束绝缘与过孔磨损',
        '确认电池电压在 P21 允许范围',
      ],
      params: 'P21 电压类型',
      when: '5 V 输出偏离 ±10% 超过 1 s',
      wireCategory: 0x03,
      wireCode: 0x01,
    ),
    FaultDef(
      code: 'E06',
      name: '控制器过温',
      category: '控制器',
      severity: FaultSeverity.mid,
      desc: 'MOS 管或控制器壳体温度过高，进入降功率保护。',
      causes: <String>[
        '大电流长时间运行',
        '控制器安装位置通风不良',
        '散热面积不足或导热硅脂干涸',
        '环境温度过高',
      ],
      steps: <String>[
        '停机冷却，观察故障是否自恢复',
        '检查控制器安装位置与通风条件',
        '核对 P07 限流与实际工况',
        '必要时补涂导热硅脂、改善散热',
      ],
      params: 'P07 限制电流',
      when: '壳体温度 ≥ 85 ℃ 持续 10 s',
    ),
    FaultDef(
      code: 'E07',
      name: '转把信号异常',
      category: '传感器',
      severity: FaultSeverity.high,
      desc: '转把输出电压超出有效区间或跳变，控制器拒绝输出。',
      causes: <String>[
        '转把插头松动、进水或氧化',
        '转把霍尔损坏，输出漂移',
        '转把线与刹车线接错',
        '转把供电异常',
      ],
      steps: <String>[
        '拔插转把接插件并检查是否进水',
        '测量转把供电 5 V 与信号 0.8～4.2 V 区间',
        '缓慢拧动转把，观察信号是否连续',
        '更换转把后复测',
      ],
      params: 'P06 油门类型',
      when: '信号 < 0.5 V 或 > 4.5 V 持续 200 ms',
    ),
    FaultDef(
      code: 'E08',
      name: '刹车信号异常',
      category: '传感器',
      severity: FaultSeverity.low,
      desc: '刹车开关状态与转把信号同时有效，或刹车信号长期闭合。',
      causes: <String>[
        '刹车开关卡滞未回位',
        '刹车线束对地短路',
        '刹车断电开关损坏',
        '接插件受潮漏电',
      ],
      steps: <String>[
        '松开刹把，观察故障是否消失',
        '拔掉刹车线，确认信号是否恢复',
        '测量刹车开关通断状态',
        '检查线束是否磨破搭铁',
      ],
      params: '—',
      when: '刹车有效且转把开度 > 5% 持续 1 s',
    ),
    FaultDef(
      code: 'E09',
      name: '通讯超时',
      category: '通讯',
      severity: FaultSeverity.mid,
      desc: '控制器与仪表之间超过设定时间未收到有效报文。',
      causes: <String>[
        '通讯线 A/B 断路或接反',
        '终端与仪表协议不一致',
        '终端休眠或掉电',
        '总线终端电阻缺失、干扰严重',
      ],
      steps: <String>[
        '检查通讯线连接与极性',
        '核对 P27 通讯协议设置',
        '用协议解析确认是否有上行报文',
        '检查屏蔽接地与走线干扰',
      ],
      params: 'P27 通讯协议',
      when: '连续 3 s 未收到有效帧',
      wireCategory: 0x07,
      wireCode: 0x01,
    ),
    FaultDef(
      code: 'E10',
      name: '仪表存储错误',
      category: '仪表',
      severity: FaultSeverity.low,
      desc: '仪表参数区读写校验失败，部分设置可能未生效。',
      causes: <String>[
        '参数写入过程中断电',
        '存储区擦写次数耗尽',
        '固件升级中断导致参数区损坏',
        '供电不稳造成写失败',
      ],
      steps: <String>[
        '重新下发参数并保存，观察是否复现',
        '断电重启后重新读取参数核对',
        '执行恢复默认值后重新配置',
        '仍失败时通过升级修复或更换仪表',
      ],
      params: 'P01～P29 全部参数',
      when: '参数区 CRC 校验失败',
      wireCategory: 0x05,
      wireCode: 0x01,
    ),
  ];

  static FaultDef? byCode(String code) {
    for (final f in all) {
      if (f.code == code) return f;
    }
    return null;
  }

  /// 协议上报的（类别, 代码）映射到知识库条目
  static FaultDef? byWire(int category, int code) {
    for (final f in all) {
      if (f.wireCategory == category && f.wireCode == code) return f;
    }
    return null;
  }

  /// 该协议类别下可参考的排查条目（用于「未识别故障码」时给建议）
  static List<FaultDef> suggestionsFor(int category) =>
      all.where((f) => f.wireCategory == category).toList();
}
