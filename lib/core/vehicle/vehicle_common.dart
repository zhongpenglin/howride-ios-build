/// 车身协议解析框架
///
/// BLE 0x02 命令承载的是车身总线上的原始帧（MCU 透传），
/// 不同整车厂用不同协议，这里做成可插拔解析器 + 自动识别。
library;

/// 一条可展示的解析字段
class VehicleField {
  final String name;
  final String value;
  final String? unit;

  /// 原始位/字节的说明，例如 bit 定义
  final String? note;

  const VehicleField(this.name, this.value, {this.unit, this.note});

  String get display => unit == null || unit!.isEmpty ? value : '$value $unit';
}

/// 解析结果
class VehicleParseResult {
  final String protocolId;
  final String protocolName;
  final bool ok;
  final String? error;
  final List<VehicleField> fields;

  /// 本帧占用的字节数（用于从多帧拼接的数据中切分）
  final int consumed;

  /// 附加提示（例如"电流单位按 0.1A 解析"）
  final List<String> notes;

  const VehicleParseResult({
    required this.protocolId,
    required this.protocolName,
    required this.ok,
    this.error,
    this.fields = const <VehicleField>[],
    this.consumed = 0,
    this.notes = const <String>[],
  });

  factory VehicleParseResult.fail(String id, String name, String msg) =>
      VehicleParseResult(
        protocolId: id,
        protocolName: name,
        ok: false,
        error: msg,
      );

  factory VehicleParseResult.empty(String id, String name) =>
      VehicleParseResult(
        protocolId: id,
        protocolName: name,
        ok: false,
        error: '数据不足，无法解析',
      );
}

/// 解析器接口
abstract class VehicleParser {
  /// 稳定 id，用于设置持久化
  String get id;

  /// 显示名
  String get name;

  /// 简短说明（显示在协议选择项下）
  String get hint;

  /// 置信度 0~100，0 表示不像本协议
  int score(List<int> bytes);

  /// 解析（调用前应确认 score > 0）
  VehicleParseResult parse(List<int> bytes);
}

/// 位运算辅助
class Bits {
  Bits._();

  static bool bit(int b, int i) => ((b >> i) & 1) == 1;

  static int val(int b, int mask, [int shift = 0]) => (b & mask) >> shift;

  static String onOff(int b, int i, {String on = '是', String off = '否'}) =>
      bit(b, i) ? on : off;

  static String hex(int v) =>
      '0x${v.toRadixString(16).toUpperCase().padLeft(2, '0')}';
}
