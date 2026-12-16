/// 主页实时数据（速度 / 电压 / 电量 / 电流 / 总里程 / 小计里程）
///
/// 数据来源有三条：
/// 1. 终端 0x02 上报的车身协议原始帧 → [VehicleRegistry] 解析 → [mergeVehicle]；
/// 2. 终端 0x07 上报的车辆基础信息（协议 V1.5）→ [mergeBasic]；
/// 3. 演示模式下的内置模拟器（明确标注「演示」，不冒充真机数据）。
///
/// 各整车厂的协议字段并不齐全（例如锂电 2 号协议的控制器帧不含电压），
/// 因此每个指标都允许为空，界面显示 `--`，不用 0 或上次值伪装成实时值。
library;

import '../vehicle/vehicle_common.dart';

class LiveData {
  /// 速度 km/h
  final double? speed;

  /// 电压 V
  final double? volt;

  /// 电量 %
  final double? soc;

  /// 电流 A
  final double? amp;

  /// 总里程 km
  final double? odo;

  /// 小计里程 km
  final double? trip;

  /// 车辆标识（协议名或终端型号）
  final String? vehicleId;

  /// 最近一次更新时间
  final DateTime? at;

  /// 是否为演示数据
  final bool demo;

  /// 解析失败/字段缺失的说明
  final String? note;

  const LiveData({
    this.speed,
    this.volt,
    this.soc,
    this.amp,
    this.odo,
    this.trip,
    this.vehicleId,
    this.at,
    this.demo = false,
    this.note,
  });

  static const LiveData empty = LiveData();

  bool get hasAny =>
      speed != null ||
      volt != null ||
      soc != null ||
      amp != null ||
      odo != null ||
      trip != null;

  String get speedText => speed == null ? '--' : _fmt(speed!, 0);
  String get voltText => volt == null ? '--' : _fmt(volt!, 1);
  String get socText => soc == null ? '--' : _fmt(soc!, 0);
  String get ampText => amp == null ? '--' : _fmt(amp!, 1);
  String get odoText => odo == null ? '--' : _fmt(odo!, 1);
  String get tripText => trip == null ? '--' : _fmt(trip!, 1);

  String get timeText {
    final t = at;
    if (t == null) return '--';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  static String _fmt(double v, int digits) =>
      digits == 0 ? v.round().toString() : v.toStringAsFixed(digits);

  LiveData copyWith({
    double? speed,
    double? volt,
    double? soc,
    double? amp,
    double? odo,
    double? trip,
    String? vehicleId,
    DateTime? at,
    bool? demo,
    String? note,
  }) =>
      LiveData(
        speed: speed ?? this.speed,
        volt: volt ?? this.volt,
        soc: soc ?? this.soc,
        amp: amp ?? this.amp,
        odo: odo ?? this.odo,
        trip: trip ?? this.trip,
        vehicleId: vehicleId ?? this.vehicleId,
        at: at ?? this.at,
        demo: demo ?? this.demo,
        note: note ?? this.note,
      );

  /// 用车身协议解析结果刷新指标；未提供的字段保留上一次的值
  ///
  /// [wheelInch] 用于在协议只给「轮转一圈耗时」时换算车速。
  LiveData mergeVehicle(VehicleParseResult r, {double wheelInch = 26}) {
    if (!r.ok) {
      // 解析失败时保留上一次的数值，只更新诊断信息（用 this. 避免与下方局部
      // 变量同名造成引用歧义）
      return LiveData(
        speed: this.speed,
        volt: this.volt,
        soc: this.soc,
        amp: this.amp,
        odo: this.odo,
        trip: this.trip,
        vehicleId: this.vehicleId ?? r.protocolName,
        at: this.at,
        demo: this.demo,
        note: r.error,
      );
    }

    final v = _num(r, const <String>['车速', '速度', '实时速度']);
    final volt = _num(r, const <String>['当前电压', '电压', '总电压', '母线电压', '电池电压']);
    final soc = _num(r, const <String>['剩余电量', 'SOC', '电量', '电池容量']);
    final amp = _num(r, const <String>['当前电流', '运行电流', '电流', '母线电流']);
    final odo = _num(r, const <String>['总里程', '累计里程', 'ODO']);
    final trip = _num(r, const <String>['小计里程', '单次里程', 'TRIP']);

    // 只有轮转一圈耗时时，按轮径换算：v = π·D·3600 / t(ms)
    double? speed = v;
    if (speed == null) {
      final ms = _num(r, const <String>['轮转一圈']);
      if (ms != null && ms > 0) {
        final meter = 3.1415926 * wheelInch * 0.0254;
        speed = meter / (ms / 1000) * 3.6;
      }
    }

    return LiveData(
      speed: speed ?? this.speed,
      volt: volt ?? this.volt,
      soc: soc ?? this.soc,
      amp: amp ?? this.amp,
      odo: odo ?? this.odo,
      trip: trip ?? this.trip,
      vehicleId: r.protocolName,
      at: DateTime.now(),
      demo: false,
      note: null,
    );
  }

  /// 用 0x07 车辆基础信息刷新指标；未提供的字段（如电流）保留原值
  LiveData mergeBasic({
    double? speed,
    double? volt,
    double? soc,
    double? odo,
    double? trip,
    String? vehicleId,
  }) =>
      LiveData(
        speed: speed ?? this.speed,
        volt: volt ?? this.volt,
        soc: soc ?? this.soc,
        amp: this.amp,
        odo: odo ?? this.odo,
        trip: trip ?? this.trip,
        vehicleId: vehicleId ?? this.vehicleId,
        at: DateTime.now(),
        demo: false,
        note: null,
      );

  LiveData mergeDemo({
    required double speed,
    required double volt,
    required double soc,
    required double amp,
    required double odo,
    required double trip,
    String vehicleId = 'DEMO-KM5S',
  }) =>
      LiveData(
        speed: speed,
        volt: volt,
        soc: soc,
        amp: amp,
        odo: odo,
        trip: trip,
        vehicleId: vehicleId,
        at: DateTime.now(),
        demo: true,
        note: null,
      );

  /// 断开连接后清空实时值（保留车辆标识便于界面稳定）
  LiveData cleared() => LiveData(vehicleId: vehicleId);

  static double? _num(VehicleParseResult r, List<String> names) {
    for (final name in names) {
      for (final f in r.fields) {
        if (f.name != name) continue;
        final v = double.tryParse(
          f.value.replaceAll(RegExp(r'[^0-9.\-]'), ''),
        );
        if (v != null) return v;
      }
    }
    return null;
  }
}
