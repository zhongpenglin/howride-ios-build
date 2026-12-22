/// 模型与业务规则单测：参数校验、故障映射、实时数据合并、设备去重
///
/// 这些规则来自需求规格与协议备注，属于「界面不做但必须约束」的部分，
/// 单测固定住行为，后续改界面不会破坏规则。
library;

import 'package:bike_app/core/model/device.dart';
import 'package:bike_app/core/model/fault_def.dart';
import 'package:bike_app/core/model/live_data.dart';
import 'package:bike_app/core/model/param_def.dart';
import 'package:bike_app/core/protocol/commands.dart';
import 'package:bike_app/core/protocol/frame.dart';
import 'package:bike_app/core/service/app_controller.dart';
import 'package:bike_app/core/vehicle/vehicle_common.dart';
import 'package:bike_app/core/vehicle/vehicle_registry.dart';
import 'package:bike_app/platform/ble_types.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('车辆参数（协议 V1.5 3.2.1.5）', () {
    test('18 项、6 组，编号与协议一致', () {
      expect(ParamCatalog.all.length, 18);
      expect(ParamCatalog.groups.length, 6);
      for (final g in ParamCatalog.groups) {
        expect(ParamCatalog.byGroup(g), isNotEmpty);
      }
      // 缺号：P11–P20、P26 未定义
      expect(ParamCatalog.byCode('P11'), isNull);
      expect(ParamCatalog.byCode('P26'), isNull);
      expect(ParamCatalog.byCode('P27')?.name, '通讯协议');
    });

    test('下发值四舍五入并裁剪到单字节', () {
      final wheel = ParamCatalog.byCode('P04')!;
      expect(wheel.encode(26.5), 27);
      expect(wheel.encode(26.4), 26);
      final under = ParamCatalog.byCode('P22')!;
      expect(under.encode(39.96), 40);
      expect(under.encode(0), under.min.round());
    });

    test('V1.5 协议编码映射：P10 / P21 / P23 界面值 → 协议字节', () {
      expect(ParamCatalog.byCode('P10')!.encode(3), 0);
      expect(ParamCatalog.byCode('P10')!.encode(5), 1);
      expect(ParamCatalog.byCode('P21')!.encode(36), 0);
      expect(ParamCatalog.byCode('P21')!.encode(48), 1);
      expect(ParamCatalog.byCode('P21')!.encode(52), 2);
      expect(ParamCatalog.byCode('P23')!.encode(5), 0);
      expect(ParamCatalog.byCode('P23')!.encode(6), 1);
      expect(ParamCatalog.byCode('P23')!.encode(8), 2);
      expect(ParamCatalog.byCode('P23')!.encode(12), 3);
      // 未带映射的项直接下发界面取整值
      expect(ParamCatalog.byCode('P05')!.encode(30), 30);
    });

    test('交叉校验：P22 必须落在 P21−12 ~ P21', () {
      final ok = ParamCatalog.defaults()..['P21'] = 48;
      ok['P22'] = 40;
      expect(ParamCatalog.validate(ok), isEmpty);

      final bad = ParamCatalog.defaults()..['P21'] = 48;
      bad['P22'] = 20; // 低于 36
      expect(ParamCatalog.validate(bad), hasLength(1));
    });

    test('P06 在锂电 2 号协议下只提示不拦截', () {
      final v = ParamCatalog.defaults();
      expect(ParamCatalog.hintOf(v, 'P06'), contains('不生效'));
      v['P27'] = 1; // 切到 5S
      expect(ParamCatalog.hintOf(v, 'P06'), isNull);
    });
  });

  group('故障知识库', () {
    test('E01–E10 齐全，协议（类别, 代码）可映射', () {
      expect(FaultCatalog.all.length, 10);
      final e01 = FaultCatalog.byWire(FaultCategory.battery, 0x01);
      expect(e01?.code, 'E01');
      final e09 = FaultCatalog.byWire(FaultCategory.bus, 0x01);
      expect(e09?.code, 'E09');
    });

    test('未登记代码不丢：按类别给出可参考条目', () {
      expect(FaultCatalog.byWire(FaultCategory.battery, 0x7F), isNull);
      final s = FaultCatalog.suggestionsFor(FaultCategory.battery);
      expect(s, isNotEmpty);
      expect(s.every((f) => f.wireCategory == FaultCategory.battery), isTrue);
    });

    test('无对应类别的条目（E06 控制器过温）不会误映射', () {
      expect(FaultCatalog.byCode('E06')?.wireCategory, isNull);
      for (final f in FaultCatalog.all) {
        if (f.wireCategory == null) continue;
        expect(FaultCatalog.byWire(f.wireCategory!, f.wireCode!), isNotNull);
      }
    });

    test('演示故障集都能在知识库中找到', () {
      for (final code in FaultCatalog.demoActive) {
        expect(FaultCatalog.byCode(code), isNotNull, reason: code);
      }
    });
  });

  group('实时数据合并', () {
    VehicleParseResult vehicle(List<VehicleField> fields) => VehicleParseResult(
          protocolId: 'km5s',
          protocolName: 'KM5S V1.0',
          ok: true,
          fields: fields,
        );

    test('按字段名取数，未提供的字段保持 null 并显示 --', () {
      final d = LiveData.empty.mergeVehicle(vehicle(<VehicleField>[
        const VehicleField('车速', '18'),
        const VehicleField('当前电压', '47.6'),
      ]));
      expect(d.speed, 18);
      expect(d.volt, 47.6);
      expect(d.soc, isNull);
      expect(d.socText, '--');
    });

    test('只有「轮转一圈」时按轮径换算车速', () {
      // 26 inch = 0.6604 m 周长 2.0746 m；1000 ms 一圈 → 2.0746 m/s ≈ 7.5 km/h
      final d = LiveData.empty.mergeVehicle(
        vehicle(<VehicleField>[const VehicleField('轮转一圈', '1000')]),
        wheelInch: 26,
      );
      expect(d.speed, closeTo(7.47, 0.1));
    });

    test('解析失败时保留上次数值，只更新提示', () {
      const prev = LiveData(speed: 12, volt: 48, soc: 60, demo: false);
      final fail = VehicleParseResult.fail('km5s', 'KM5S V1.0', '帧长度不符');
      final d = prev.mergeVehicle(fail);
      expect(d.speed, 12);
      expect(d.volt, 48);
      expect(d.note, '帧长度不符');
    });

    test('演示数据被显式标记，退出连接后清空', () {
      const d = LiveData(speed: 20, demo: true);
      expect(d.demo, isTrue);
      expect(d.cleared().speed, isNull);
      expect(d.cleared().demo, isFalse);
    });

    test('0x07 合并：刷新速度/电压/电量/里程，电流无字段保持原值', () {
      const prev = LiveData(amp: 5.5);
      final d = prev.mergeBasic(
          speed: 18,
          volt: 47.6,
          soc: 80,
          odo: 12.3,
          trip: 1.5,
          vehicleId: 'HK35L2-V9.1.0');
      expect(d.speedText, '18');
      expect(d.voltText, '47.6');
      expect(d.socText, '80');
      expect(d.odoText, '12.3');
      expect(d.tripText, '1.5');
      expect(d.ampText, '5.5');
      expect(d.vehicleId, 'HK35L2-V9.1.0');
      expect(d.demo, isFalse);
      expect(d.at, isNotNull);
    });
  });

  group('0x07 接入主页实时数据', () {
    test('收到实机 0x07 帧后 controller.live 同步刷新，电流仍为 --', () {
      final c = AppController(platform: UnsupportedBlePlatform());
      addTearDown(c.dispose);
      // 日志 bike_log_20261216_151135.txt 中的真实帧数据域（SEQ + Data0..20）
      const f = BikeFrame(false, BikeCmd.upBasic, <int>[
        0x9E, 0x00, 0x00, 0x01, 0x29, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x02, 0xD1,
      ]);
      c.link.onFrame!(f);
      expect(c.live.voltText, '29.7');
      expect(c.live.socText, '0');
      expect(c.live.speedText, '0');
      expect(c.live.odoText, '0.0');
      expect(c.live.tripText, '0.0');
      expect(c.live.ampText, '--'); // 0x07 不含电流
    });
  });

  group('设备列表', () {
    test('后到的无名广播不覆盖已知名称', () {
      const prev = DeviceItem(
          id: 'A', name: 'Ebike-Debug-01', mac: 'AA:BB:CC:DD:EE:FF', rssi: -60);
      const next =
          DeviceItem(id: 'A', name: '', mac: 'AA:BB:CC:DD:EE:FF', rssi: -55);
      final m = mergeScanResult(prev, next);
      expect(m.name, 'Ebike-Debug-01');
      expect(m.rssi, -55); // 信号强度用最新值
    });

    test('无名称时显示占位文案', () {
      const d = DeviceItem(id: 'A', name: '  ', mac: 'AA', rssi: -90);
      expect(d.displayName, kUnknownDeviceName);
      expect(d.rssiLabel, '很弱');
    });

    test('hasName 只认广播里的有效名称（V2.1 列表过滤依据）', () {
      const named =
          DeviceItem(id: 'A', name: 'EBike-01', mac: 'AA', rssi: -50);
      const blank = DeviceItem(id: 'B', name: '   ', mac: 'BB', rssi: -50);
      const placeholder = DeviceItem(
          id: 'C', name: kUnknownDeviceName, mac: 'CC', rssi: -50);
      expect(named.hasName, isTrue);
      expect(blank.hasName, isFalse);
      expect(placeholder.hasName, isFalse);
    });

    test('历史记录序列化往返', () {
      const d = DeviceItem(
          id: 'A',
          name: 'X',
          mac: 'AA:BB:CC:DD:EE:FF',
          rssi: -50,
          hasAdv: true);
      final back = DeviceItem.fromJson(d.toJson())!;
      expect(back.mac, d.mac);
      expect(back.name, d.name);
      expect(back.hasAdv, isTrue);
      expect(DeviceItem.fromJson(<String, dynamic>{}), isNull); // 无 mac 丢弃
    });
  });

  group('车身协议注册表', () {
    test('自动识别在无匹配数据时给出原因而不是抛异常', () {
      final r = VehicleRegistry.parse(VehicleRegistry.auto, <int>[0xFF]);
      expect(r.ok, isFalse);
      expect(r.error, isNotNull);
    });

    test('指定协议下数据不匹配时说明不匹配项', () {
      final id = VehicleRegistry.parsers.first.id;
      final r = VehicleRegistry.parse(id, const <int>[0x00, 0x01]);
      expect(r.ok, isFalse);
      expect(r.error, isNotNull);
    });

    test('全部解析器都有 id / name / hint', () {
      for (final p in VehicleRegistry.parsers) {
        expect(p.id, isNotEmpty);
        expect(p.name, isNotEmpty);
        expect(p.hint, isNotEmpty);
      }
    });
  });
}
