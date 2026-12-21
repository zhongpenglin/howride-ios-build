/// 《仪表APP调试工具 BLE 通讯协议 V1.5》帧编解码
///
/// 帧结构（文档 2.2 帧传输格式）：
///   APP → MCU :  A5 5A | LEN | 0xEA | CMD | SEQ + DATA… | CHK
///   MCU → APP :  5A A5 | LEN | 0xEA | CMD | SEQ + DATA… | CHK
///
/// * LEN    = TYPE + CMD + DATA + CHK 的字节总数，整帧长度 = LEN + 3（2 字节帧头 + LEN 本身）
/// * CHK    = (TYPE + CMD + 所有 DATA) 的低 8 位累加和
/// * 无帧尾，TYPE 固定 0xEA
/// * DATA[0] 恒为 SEQ：0x00~0xFF 循环，应答须与请求一致
///
/// V1.5 起所有上行/下行帧的数据域首字节均为 SEQ（含 0x04/0x05/0x06、
/// 车辆设置整包与故障码上报），上行帧由 [BikeDecoder] 统一按带 SEQ 构造。
/// [BikeFrame.hasSeq] 仅保留给手动构造特殊帧或演示数据使用。
library;

import 'dart:convert';

/// 协议异常（构造或解析参数非法时抛出）
class BikeProtoException implements Exception {
  final String message;
  const BikeProtoException(this.message);

  @override
  String toString() => 'BikeProtoException: $message';
}

/// 一帧协议报文
class BikeFrame {
  /// true = APP → MCU（A5 5A）；false = MCU → APP（5A A5）
  final bool toMcu;
  final int cmd;

  /// 完整数据域，[0] 为 SEQ（协议 V1.5 所有帧均带 SEQ）
  final List<int> data;

  /// 数据域是否以 SEQ 开头
  ///
  /// 协议 V1.5 所有帧均以 SEQ 开头，因此默认且恒为 true；仅手动构造
  /// 无 SEQ 的演示/测试帧时传 false，此时 [seq] 为 0、[body] 即完整数据域。
  final bool hasSeq;

  const BikeFrame(this.toMcu, this.cmd, this.data, {this.hasSeq = true});

  int get seq => hasSeq && data.isNotEmpty ? data[0] : 0;

  /// 去掉 SEQ 后的业务数据
  List<int> get body => !hasSeq || data.length <= 1 ? data : data.sublist(1);

  int get len => 2 + data.length + 1;
  int get total => len + 3;

  List<int> get bytes => BikeProto.encode(this);

  String get hex => BikeProto.hex(bytes);

  @override
  String toString() =>
      '${toMcu ? "APP→MCU" : "MCU→APP"} CMD=0x${BikeProto.hex2(cmd)} SEQ=$seq '
      'DATA=${BikeProto.hex(data)}';
}

/// 协议常量与通用工具
class BikeProto {
  BikeProto._();

  /// APP → MCU 帧头
  static const int up1 = 0xA5;
  static const int up2 = 0x5A;

  /// MCU → APP 帧头
  static const int down1 = 0x5A;
  static const int down2 = 0xA5;

  /// 固定类型字
  static const int type = 0xEA;

  /// 单帧数据域上限：LEN 为 1 字节 → 整帧不超过 258，留余量取 249
  static const int maxData = 249;

  /// 默认单包固件长度（协议 3.2.1.7：默认 128 字节）
  static const int otaChunkSize = 128;

  static String hex2(int v) =>
      v.toRadixString(16).toUpperCase().padLeft(2, '0');

  static String hex(List<int> b) => b.map((e) => hex2(e & 0xFF)).join(' ');

  static String hexCompact(List<int> b) => b.map((e) => hex2(e & 0xFF)).join();

  /// 解析空格 / 连字符 / 0x 前缀混杂的 HEX 串；非法返回 null
  static List<int>? parseHex(String input) {
    final cleaned = input
        .replaceAll(RegExp(r'0[xX]'), '')
        .replaceAll(RegExp(r'[\s,;\-:]'), '');
    if (cleaned.isEmpty) return const <int>[];
    if (cleaned.length.isOdd) return null;
    final out = <int>[];
    for (var i = 0; i < cleaned.length; i += 2) {
      final v = int.tryParse(cleaned.substring(i, i + 2), radix: 16);
      if (v == null) return null;
      out.add(v);
    }
    return out;
  }

  /// 8 位累加和（TYPE + CMD + DATA）
  static int sum8(List<int> bytes, [int start = 0, int? end]) {
    final e = end ?? bytes.length;
    var s = 0;
    for (var i = start; i < e; i++) {
      s += bytes[i] & 0xFF;
    }
    return s & 0xFF;
  }

  static void pushU32be(List<int> out, int v) {
    out.add((v >> 24) & 0xFF);
    out.add((v >> 16) & 0xFF);
    out.add((v >> 8) & 0xFF);
    out.add(v & 0xFF);
  }

  static int u32be(List<int> b, int off) {
    if (off + 4 > b.length) return 0;
    return ((b[off] & 0xFF) << 24) |
        ((b[off + 1] & 0xFF) << 16) |
        ((b[off + 2] & 0xFF) << 8) |
        (b[off + 3] & 0xFF);
  }

  static int u16be(List<int> b, int off) {
    if (off + 2 > b.length) return 0;
    return ((b[off] & 0xFF) << 8) | (b[off + 1] & 0xFF);
  }

  static int u16le(List<int> b, int off) {
    if (off + 2 > b.length) return 0;
    return (b[off] & 0xFF) | ((b[off + 1] & 0xFF) << 8);
  }

  static String decodeUtf8(List<int> b) {
    // 终端日志里混入 0x00 会截断字符串，先过滤再按 UTF-8 解码
    final clean = b.where((e) => e != 0).toList();
    try {
      return utf8.decode(clean, allowMalformed: true);
    } catch (_) {
      return hex(clean);
    }
  }

  /// 编码一帧（自动补帧头与校验和）
  static List<int> encode(BikeFrame f) {
    if (f.data.length > maxData) {
      throw BikeProtoException('数据域 ${f.data.length} 字节超出上限 $maxData');
    }
    final body = <int>[type, f.cmd & 0xFF, ...f.data];
    return <int>[
      if (f.toMcu) up1 else down1,
      if (f.toMcu) up2 else down2,
      body.length + 1,
      ...body,
      sum8(body),
    ];
  }

  /// 校验一段字节是否为合法帧（长度 + TYPE + 校验和）
  static bool verify(List<int> frame) {
    if (frame.length < 5) return false;
    final len = frame[2];
    if (len < 3 || frame.length != len + 3) return false;
    if (frame[3] != type) return false;
    final expect = sum8(frame, 3, frame.length - 1);
    return expect == (frame[frame.length - 1] & 0xFF);
  }
}

/// 流式解码器：同时识别双向帧头，靠长度 + 校验和消除歧义
///
/// BLE 通知一次可能只给半帧，也可能一包粘了多帧，因此必须缓冲；
/// 帧头合法但数据未到齐时保留等待，不能当噪声丢掉。
class BikeDecoder {
  final List<int> _buf = <int>[];

  /// 已丢弃的噪声字节数（诊断用）
  int noise = 0;

  /// 校验和错误的候选帧数（诊断用）
  int checksumErrors = 0;

  int get pending => _buf.length;

  void reset() {
    _buf.clear();
    noise = 0;
    checksumErrors = 0;
  }

  /// 送入字节流，每识别出一帧回调一次
  void push(List<int> bytes, void Function(BikeFrame) onFrame) {
    if (bytes.isEmpty) return;
    _buf.addAll(bytes);
    _drain(onFrame);
  }

  void _drain(void Function(BikeFrame) onFrame) {
    while (_buf.length >= 3) {
      final b0 = _buf[0];
      final b1 = _buf[1];
      final isSync = (b0 == BikeProto.up1 && b1 == BikeProto.up2) ||
          (b0 == BikeProto.down1 && b1 == BikeProto.down2);
      if (!isSync) {
        _buf.removeAt(0);
        noise++;
        continue;
      }
      final len = _buf[2];
      if (len < 3) {
        _buf.removeAt(0);
        noise++;
        continue;
      }
      final total = len + 3;
      if (_buf.length < total) return; // 半帧，等下一包
      final f = _match();
      if (f != null) {
        onFrame(f);
        _buf.removeRange(0, total);
        continue;
      }
      // 帧头命中但校验失败：丢一个字节重新同步，避免整包卡死
      checksumErrors++;
      _buf.removeAt(0);
      noise++;
    }
    // 异常长缓冲保护（正常单帧不超过 258 字节）
    if (_buf.length > 1024) {
      noise += _buf.length - 512;
      _buf.removeRange(0, _buf.length - 512);
    }
  }

  BikeFrame? _match() {
    if (_buf.length < 5) return null;
    final b0 = _buf[0];
    bool toMcu;
    if (b0 == BikeProto.up1 && _buf[1] == BikeProto.up2) {
      toMcu = true;
    } else if (b0 == BikeProto.down1 && _buf[1] == BikeProto.down2) {
      toMcu = false;
    } else {
      return null;
    }
    final len = _buf[2];
    final total = len + 3;
    if (_buf.length < total) return null;
    if (_buf[3] != BikeProto.type) return null;
    final cmd = _buf[4];
    final dataEnd = total - 1;
    final expect = BikeProto.sum8(_buf, 3, dataEnd);
    if (expect != (_buf[dataEnd] & 0xFF)) return null;
    return BikeFrame(toMcu, cmd, _buf.sublist(5, dataEnd));
  }
}
