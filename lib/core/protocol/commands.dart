/// 协议命令码、控制动作、故障类别与展示元数据（依据协议 V1.6）
///
/// 同一码值在上下行含义不同，全部按方向区分。
///
/// 协议版本要点：
/// * V1.4：请求故障码回到 CMD 0x04，车辆设置改 CMD 0x05，新增 0x06 请求命令；
/// * V1.5：所有帧的数据域首字节均为 SEQ——0x04 请求故障码 LEN=5、
///   0x05 车辆设置 LEN=6、0x06 请求命令 LEN=6 都补上了 SEQ；
///   上行 0x04 改为「仪表绑定信息」（绑定标志 + MAC）、上行 0x05 故障码
///   增加 SEQ、上行 0x06 车辆设置改为整包 19 字段上报（Data0=SEQ，
///   Data1..Data19）；新增 0x07 修改开机密码（下行）/ 0x08 当前开机密码
///   （上行）、0x07 车辆基础信息上报（上行，数据域首字节仍为 SEQ，
///   其后 21 字节 Data0~Data20）。
/// * V1.6：3.2.1.3 仪表控制命令（CMD 0x03）新增动作码 241 设备绑定、
///   242 设备解绑；0x06 请求命令 Data1=5 新增「请求绑定状态」。
library;

/// 命令码
class BikeCmd {
  BikeCmd._();

  // ---- 上行 MCU → APP（协议 3.1.1）----
  static const int upVersion = 0x01; // 仪表版本信息
  static const int upBodyFrame = 0x02; // 车身协议原始数据帧
  static const int upLog = 0x03; // 日志信息
  static const int upMac = 0x04; // MAC 地址上报
  static const int upFault = 0x05; // 故障码上报
  static const int upSettings = 0x06; // 车辆设置信息（整包上报，V1.5 改版）
  static const int upBasic = 0x07; // 车辆基础信息上报（V1.5 新增）
  static const int upPassword = 0x08; // 发送当前开机密码（V1.5 新增）
  static const int upOtaAllow = 0xE1; // 升级请求进入应答
  static const int upOtaBlock = 0xE2; // 升级数据包请求（MCU 索要第 N 块）
  static const int upOtaResult = 0xE3; // 升级结果状态

  // ---- 下行 APP → MCU（协议 3.2.1）----
  static const int downHello = 0x01; // 同步握手
  static const int downHeartbeat = 0x02; // 心跳（每 1 s）
  static const int downControl = 0x03; // 仪表控制
  static const int downFaultReq = 0x04; // 请求故障码
  static const int downParams = 0x05; // 车辆设置（按 P 码下发）
  static const int downRequest = 0x06; // 请求命令（V1.5 补 SEQ）
  static const int downPassword = 0x07; // 修改开机密码（V1.5 新增）
  static const int downOtaEnter = 0xE1; // 请求进入升级
  static const int downOtaHeader = 0xE2; // 升级文件头
  static const int downOtaData = 0xE3; // 升级文件包数据
  static const int downOtaEnd = 0xE4; // 升级文件发送状态
}

/// 0x06 请求命令的请求内容（Data1，协议 V1.5 3.2.1.6）
class RequestTarget {
  RequestTarget._();

  static const int telemetry = 1; // 电池电量、速度等信息
  static const int settings = 2; // 车辆设置信息
  static const int logs = 3; // 日志信息
  static const int bodyFrame = 4; // 车身协议原始数据帧

  static const Map<int, String> names = <int, String>{
    telemetry: '电量速度信息',
    settings: '车辆设置信息',
    logs: '日志信息',
    bodyFrame: '车身原始帧',
  };

  static String nameOf(int v) => names[v] ?? '请求内容 0x${v.toRadixString(16)}';
}

/// 仪表控制动作（0x03 的 Data1，协议 3.2.1.3）
class CtrlAction {
  CtrlAction._();

  static const int powerOn = 1; // 开机
  static const int powerOff = 2; // 关机
  static const int headlight = 3; // 大灯开关
  static const int walk = 4; // 推行模式
  static const int cruise = 5; // 定速巡航
  static const int horn = 6; // 喇叭开关
  static const int gearUp = 7; // 档位 +
  static const int gearDown = 8; // 档位 −
  static const int reset = 240; // 复位指令（0xF0）
  static const int bind = 241; // 设备绑定（0xF1，V1.6 3.2.1.3）
  static const int unbind = 242; // 设备解绑（0xF2，V1.6 3.2.1.3）

  static const Map<int, String> names = <int, String>{
    powerOn: '开机',
    powerOff: '关机',
    headlight: '大灯开关',
    walk: '推行模式',
    cruise: '定速巡航',
    horn: '喇叭',
    gearUp: '档位 +',
    gearDown: '档位 −',
    reset: '复位',
    bind: '设备绑定',
    unbind: '设备解绑',
  };

  static String nameOf(int v) =>
      names[v] ?? '未知动作(0x${v.toRadixString(16).toUpperCase()})';

  /// 会影响终端运行、需要二次确认的动作
  static bool needsConfirm(int v) => v == powerOff || v == reset;
}

/// 故障类别（协议 3.1.1.5 Data1）
class FaultCategory {
  FaultCategory._();

  static const int battery = 0x01;
  static const int motor = 0x02;
  static const int power = 0x03;
  static const int tailLight = 0x04;
  static const int meter = 0x05;
  static const int charge = 0x06;
  static const int bus = 0x07;

  /// 请求全部故障码（协议 3.2.1.4）
  static const int all = 0xFE;

  static const Map<int, String> names = <int, String>{
    battery: '电池',
    motor: '电机',
    power: '电源',
    tailLight: '尾灯',
    meter: '仪表',
    charge: '充电',
    bus: '总线',
  };

  static String nameOf(int v) => names[v] ?? '类别 0x${v.toRadixString(16)}';
}

/// 升级结果码（上行 0xE3 的 Data1）
class OtaResultCode {
  OtaResultCode._();

  static const int ok = 1;
  static const int crcFail = 2;
  static const int other = 3;

  static String textOf(int v) {
    switch (v) {
      case ok:
        return '文件写入成功';
      case crcFail:
        return 'CRC 校验失败';
      case other:
        return '其他错误';
      default:
        return '未定义结果码(0x${v.toRadixString(16).toUpperCase()})';
    }
  }
}

/// 单条命令的展示信息
class BikeMeta {
  final int cmd;
  final bool toMcu;
  final String name;
  final String note;

  const BikeMeta(this.cmd, this.toMcu, this.name, this.note);

  String get dirLabel => toMcu ? '↑ 下发' : '↓ 上报';

  String get cmdHex =>
      '0x${cmd.toRadixString(16).toUpperCase().padLeft(2, '0')}';
}

const Map<int, BikeMeta> _metas = <int, BikeMeta>{
  0x100 | BikeCmd.downHello:
      BikeMeta(BikeCmd.downHello, true, '同步握手', '携带 0xAA，请求仪表版本'),
  0x100 | BikeCmd.downHeartbeat:
      BikeMeta(BikeCmd.downHeartbeat, true, '心跳', '每 1 秒一次，携带发送次数'),
  0x100 | BikeCmd.downControl:
      BikeMeta(BikeCmd.downControl, true, '仪表控制', '开机/关机/大灯/推行/定速/喇叭/档位/复位/绑定/解绑'),
  0x100 | BikeCmd.downParams:
      BikeMeta(BikeCmd.downParams, true, '车辆设置（写入）', 'SEQ + P 码 + 参数值（LEN=6）'),
  0x100 | BikeCmd.downFaultReq:
      BikeMeta(BikeCmd.downFaultReq, true, '请求故障码', 'SEQ + 类别，0xFE 请求全部'),
  0x100 | BikeCmd.downRequest: BikeMeta(BikeCmd.downRequest, true, '请求命令',
      'SEQ + 1 电量速度 / 2 车辆设置 / 3 日志 / 4 车身帧 + 开始/关闭（LEN=6）'),
  0x100 | BikeCmd.downPassword:
      BikeMeta(BikeCmd.downPassword, true, '修改开机密码', 'SEQ + 位数 + 各位密码'),
  0x100 | BikeCmd.downOtaEnter:
      BikeMeta(BikeCmd.downOtaEnter, true, '请求进入升级', '数据 0x88'),
  0x100 | BikeCmd.downOtaHeader:
      BikeMeta(BikeCmd.downOtaHeader, true, '升级文件头', '总长度 + CRC'),
  0x100 | BikeCmd.downOtaData:
      BikeMeta(BikeCmd.downOtaData, true, '升级数据包', '块号 + 128 字节'),
  0x100 | BikeCmd.downOtaEnd:
      BikeMeta(BikeCmd.downOtaEnd, true, '数据发送结束', '0 完成 / 1 异常退出'),
  0x000 | BikeCmd.upVersion:
      BikeMeta(BikeCmd.upVersion, false, '仪表版本信息', '版本号字符串'),
  0x000 | BikeCmd.upBodyFrame:
      BikeMeta(BikeCmd.upBodyFrame, false, '车身协议原始帧', '车身总线透传'),
  0x000 | BikeCmd.upLog: BikeMeta(BikeCmd.upLog, false, '日志信息', '仪表日志文本'),
  0x000 | BikeCmd.upMac: BikeMeta(
      BikeCmd.upMac, false, '仪表绑定信息', '绑定标志（0x55 已绑定）+ 蓝牙 MAC'),
  0x000 | BikeCmd.upFault:
      BikeMeta(BikeCmd.upFault, false, '故障码上报', 'SEQ + 类别 + 故障代码'),
  0x000 | BikeCmd.upSettings:
      BikeMeta(BikeCmd.upSettings, false, '车辆设置信息', '整包 19 字段（电压/欠压/轮径/限速/驱动等）'),
  0x000 | BikeCmd.upBasic: BikeMeta(
      BikeCmd.upBasic, false, '车辆基础信息上报', '电量 / 电压 / 车速 / 里程 / 开关机状态'),
  0x000 | BikeCmd.upPassword:
      BikeMeta(BikeCmd.upPassword, false, '当前开机密码', '位数 + 各位密码'),
  0x000 | BikeCmd.upOtaAllow:
      BikeMeta(BikeCmd.upOtaAllow, false, '允许进入升级', '数据 0x88'),
  0x000 | BikeCmd.upOtaBlock:
      BikeMeta(BikeCmd.upOtaBlock, false, '请求数据块', 'MCU 请求第 N 块'),
  0x000 | BikeCmd.upOtaResult:
      BikeMeta(BikeCmd.upOtaResult, false, '升级结果', '1 成功 / 2 CRC 错 / 3 其他'),
};

BikeMeta? bikeMetaOf(int cmd, {required bool toMcu}) =>
    _metas[(toMcu ? 0x100 : 0) | cmd];

String bikeCmdName(int cmd, {required bool toMcu}) =>
    bikeMetaOf(cmd, toMcu: toMcu)?.name ??
    '未定义命令 0x${cmd.toRadixString(16).toUpperCase().padLeft(2, '0')}';

/// 协议差异项的集中开关
///
/// V1.5 中所有帧的数据域首字节均为 SEQ（0x04/0x05/0x06 也不例外），
/// 默认值与协议正文一致，本类只保留「终端另有约定时的改法」：
/// 1. [faultRequestCmd] / [paramsCmd] 换成别的码值，业务代码不必改动；
/// 2. 协议未定义「清除故障码」命令；按需求规格以 Data0=0x00 表示清除，
///    若终端另有约定只需改 [faultClearCmd] / [faultClearData]。
class ProtocolConfig {
  /// 请求故障码的下行命令
  final int faultRequestCmd;

  /// 请求全部类别的类别字
  final int faultRequestAllCat;

  /// 清除故障码的下行命令
  final int faultClearCmd;

  /// 清除故障码的数据域（不含 SEQ）
  final List<int> faultClearData;

  /// 车辆设置下行命令
  final int paramsCmd;

  /// 车辆设置单帧最大参数项（一帧一项，便于终端回显定位）
  final int paramsPerFrame;

  /// 请求命令下行命令（0x06）
  final int requestCmd;

  const ProtocolConfig({
    this.faultRequestCmd = BikeCmd.downFaultReq,
    this.faultRequestAllCat = FaultCategory.all,
    this.faultClearCmd = BikeCmd.downFaultReq,
    this.faultClearData = const <int>[0x00],
    this.paramsCmd = BikeCmd.downParams,
    this.paramsPerFrame = 1,
    this.requestCmd = BikeCmd.downRequest,
  });

  /// 默认配置：与协议 V1.5 正文一致
  static const ProtocolConfig standard = ProtocolConfig();

  ProtocolConfig copyWith({
    int? faultRequestCmd,
    int? faultRequestAllCat,
    int? faultClearCmd,
    List<int>? faultClearData,
    int? paramsCmd,
    int? paramsPerFrame,
    int? requestCmd,
  }) =>
      ProtocolConfig(
        faultRequestCmd: faultRequestCmd ?? this.faultRequestCmd,
        faultRequestAllCat: faultRequestAllCat ?? this.faultRequestAllCat,
        faultClearCmd: faultClearCmd ?? this.faultClearCmd,
        faultClearData: faultClearData ?? this.faultClearData,
        paramsCmd: paramsCmd ?? this.paramsCmd,
        paramsPerFrame: paramsPerFrame ?? this.paramsPerFrame,
        requestCmd: requestCmd ?? this.requestCmd,
      );
}
