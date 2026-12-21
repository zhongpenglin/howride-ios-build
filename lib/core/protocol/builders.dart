/// 命令构造器（APP → MCU），严格按协议 V1.5 的字节布局
///
/// V1.5 起所有下行帧的数据域均以 SEQ 开头（0x04/0x05/0x06 也不再例外）。
library;

import 'commands.dart';
import 'frame.dart';

class BikeBuilders {
  BikeBuilders._();

  /// 0x01 同步握手：SEQ + 0xAA
  static BikeFrame hello(int seq) =>
      BikeFrame(true, BikeCmd.downHello, <int>[seq & 0xFF, 0xAA]);

  /// 0x02 心跳：SEQ + 发送次数（4 字节大端，每次连接从 0 开始）
  static BikeFrame heartbeat(int seq, int count) {
    final d = <int>[seq & 0xFF];
    BikeProto.pushU32be(d, count);
    return BikeFrame(true, BikeCmd.downHeartbeat, d);
  }

  /// 0x03 仪表控制：SEQ + 动作码
  static BikeFrame control(int seq, int action) =>
      BikeFrame(true, BikeCmd.downControl, <int>[seq & 0xFF, action & 0xFF]);

  /// 0x05 车辆设置（写入）：SEQ + P 码 + 参数值（LEN=6，整帧 9 字节）
  ///
  /// 协议 3.2.1.5：Data0=SEQ，Data1=P 码，Data2=参数值。参数值按单字节整数
  /// 下发（P04/P22 的 0.1 精度只在界面上保留，下发时四舍五入）。
  static BikeFrame paramSet(int seq, int paramCode, int value,
      {ProtocolConfig config = ProtocolConfig.standard}) {
    if (paramCode < 1 || paramCode > 0xFF) {
      throw BikeProtoException('参数编号非法：$paramCode');
    }
    if (value < 0 || value > 0xFF) {
      throw BikeProtoException('参数值 $value 超出单字节范围');
    }
    return BikeFrame(
      true,
      config.paramsCmd,
      <int>[seq & 0xFF, paramCode & 0xFF, value & 0xFF],
    );
  }

  /// 0x06 请求命令：SEQ + 请求内容 + 开始/关闭（LEN=6，整帧 9 字节）
  ///
  /// 协议 3.2.1.6：Data1 = 1 电量速度 / 2 车辆设置 / 3 日志 / 4 车身原始帧，
  /// Data2 = 1 开始、0 关闭。终端按 Data1 决定回哪类数据：
  /// 车辆设置走上行 0x06（整包 19 字段），日志走 0x03，车身帧走 0x02。
  static BikeFrame requestInfo(
    int seq,
    int target, {
    bool start = true,
    ProtocolConfig config = ProtocolConfig.standard,
  }) {
    if (target < 1 || target > 4) {
      throw BikeProtoException('请求内容非法：$target');
    }
    return BikeFrame(
      true,
      config.requestCmd,
      <int>[seq & 0xFF, target & 0xFF, start ? 0x01 : 0x00],
    );
  }

  /// 请求故障码：SEQ + 类别字（LEN=5）
  static BikeFrame faultRequest(
    int seq,
    int category, {
    ProtocolConfig config = ProtocolConfig.standard,
  }) =>
      BikeFrame(
        true,
        config.faultRequestCmd,
        <int>[seq & 0xFF, category & 0xFF],
      );

  /// 清除故障码：SEQ + [ProtocolConfig.faultClearData] 下发
  static BikeFrame faultClear(
    int seq, {
    ProtocolConfig config = ProtocolConfig.standard,
  }) =>
      BikeFrame(
        true,
        config.faultClearCmd,
        <int>[seq & 0xFF, ...config.faultClearData],
      );

  /// 0xE1 请求进入升级：SEQ + 0x88
  static BikeFrame otaEnter(int seq) =>
      BikeFrame(true, BikeCmd.downOtaEnter, <int>[seq & 0xFF, 0x88]);

  /// 0xE2 升级文件头：SEQ + 总长度(4B 大端) + CRC(4B 大端，预留)
  static BikeFrame otaHeader(int seq, {required int total, int crc = 0}) {
    if (total < 0) throw const BikeProtoException('升级文件长度不能为负');
    final d = <int>[seq & 0xFF];
    BikeProto.pushU32be(d, total);
    BikeProto.pushU32be(d, crc);
    return BikeFrame(true, BikeCmd.downOtaHeader, d);
  }

  /// 0xE3 升级数据包：SEQ + 块号(4B 大端) + 数据
  static BikeFrame otaData(int seq, int block, List<int> chunk) {
    if (chunk.isEmpty) throw const BikeProtoException('升级数据块不能为空');
    if (chunk.length > BikeProto.otaChunkSize) {
      throw BikeProtoException(
          '数据块 ${chunk.length} 字节超过 ${BikeProto.otaChunkSize} 字节上限');
    }
    final d = <int>[seq & 0xFF];
    BikeProto.pushU32be(d, block);
    d.addAll(chunk);
    return BikeFrame(true, BikeCmd.downOtaData, d);
  }

  /// 0xE4 数据发送结束：SEQ + 0 完成 / 1 异常退出
  static BikeFrame otaEnd(int seq, {bool aborted = false}) => BikeFrame(
        true,
        BikeCmd.downOtaEnd,
        <int>[seq & 0xFF, aborted ? 0x01 : 0x00],
      );

  /// 手动构造任意命令（调试页「手动发送」用），可指定是否带 SEQ
  static BikeFrame manual({
    required bool toMcu,
    required int cmd,
    int seq = 0,
    List<int> body = const <int>[],
    bool hasSeq = true,
  }) =>
      BikeFrame(
        toMcu,
        cmd & 0xFF,
        <int>[if (hasSeq) seq & 0xFF, ...body],
        hasSeq: hasSeq,
      );

  /// 原样构造一段完整帧（用户自己写 HEX，用于校验学习）
  static List<int> rawBytes(BikeFrame f) => BikeProto.encode(f);
}
