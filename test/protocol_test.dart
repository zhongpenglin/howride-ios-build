/// 协议层单测：帧编解码、流式解码器的粘包/半包/噪声处理、上行解析器
///
/// 这些是「APP 与终端能不能对上话」的地基，任何一处偏差都会表现为
/// 现场「连上了但没数据」，因此按字节逐项断言。
library;

import 'package:bike_app/core/protocol/builders.dart';
import 'package:bike_app/core/protocol/commands.dart';
import 'package:bike_app/core/protocol/frame.dart';
import 'package:bike_app/core/protocol/parsers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('帧编码（协议 2.2）', () {
    test('握手帧字节布局：A5 5A 05 EA 01 01 AA 96', () {
      final f = BikeBuilders.hello(0x01);
      expect(f.len, 5); // TYPE + CMD + 2 DATA + CHK
      expect(f.total, 8); // LEN + 3
      expect(BikeProto.hex(BikeProto.encode(f)), 'A5 5A 05 EA 01 01 AA 96');
    });

    test('校验和 = TYPE + CMD + DATA 的低 8 位', () {
      final bytes = BikeProto.encode(BikeBuilders.hello(0x01));
      final body = bytes.sublist(3, bytes.length - 1);
      expect(bytes.last, BikeProto.sum8(body));
      expect(BikeProto.verify(bytes), isTrue);
    });

    test('车辆设置帧：V1.5 携带 SEQ，数据域为「SEQ + 参数编号 + 值」', () {
      final f = BikeBuilders.paramSet(0x10, 1, 25);
      expect(f.hasSeq, isTrue);
      expect(f.data, <int>[0x10, 1, 25]);
      expect(f.len, 6); // 协议 V1.5 3.2.1.5：LEN=6
      expect(f.total, 9);
      expect(BikeProto.verify(BikeProto.encode(f)), isTrue);
    });

    test('心跳携带 4 字节大端次数', () {
      final f = BikeBuilders.heartbeat(0x02, 7);
      expect(f.data, <int>[0x02, 0x00, 0x00, 0x00, 0x07]);
      expect(BikeProto.u32be(f.body, 0), 7);
    });

    test('数据域超上限时抛异常，不产生半截帧', () {
      expect(
        () => BikeProto.encode(
            BikeFrame(true, BikeCmd.downOtaData, List<int>.filled(300, 0))),
        throwsA(isA<BikeProtoException>()),
      );
    });
  });

  group('协议 V1.5 新增 / 变更命令', () {
    test('命令码与协议正文一致：请求故障码 0x04、车辆设置 0x05、请求命令 0x06', () {
      // V1.3 正文里「请求故障码」与「车辆设置」都是 0x04（撞码），本工程曾
      // 临时把故障码请求改成 0x05；V1.4 已分别定为 0x04 / 0x05，V1.5 沿用，
      // 这里逐项锁死，避免以后改协议时两边再次错位。
      expect(BikeCmd.downFaultReq, 0x04);
      expect(BikeCmd.downParams, 0x05);
      expect(BikeCmd.downRequest, 0x06);
      expect(BikeCmd.upMac, 0x04);
      expect(BikeCmd.upFault, 0x05);
      expect(BikeCmd.upSettings, 0x06);

      expect(ProtocolConfig.standard.faultRequestCmd, 0x04);
      expect(ProtocolConfig.standard.paramsCmd, 0x05);
      expect(ProtocolConfig.standard.requestCmd, 0x06);
    });

    test('请求车辆设置帧：A5 5A 06 EA 06 01 02 01 F4（带 SEQ，LEN=6）', () {
      final f = BikeBuilders.requestInfo(0x01, RequestTarget.settings);
      expect(f.cmd, 0x06);
      expect(f.hasSeq, isTrue);
      expect(f.seq, 0x01);
      expect(f.data, <int>[1, 2, 1]); // SEQ=1，Data1=2 车辆设置，Data2=1 开始
      expect(f.len, 6);
      expect(f.total, 9);
      expect(BikeProto.hex(BikeProto.encode(f)), 'A5 5A 06 EA 06 01 02 01 F4');
      expect(BikeProto.verify(BikeProto.encode(f)), isTrue);
    });

    test('请求命令的四个请求内容都能构造，越界值拒绝', () {
      for (final t in <int>[
        RequestTarget.telemetry,
        RequestTarget.settings,
        RequestTarget.logs,
        RequestTarget.bodyFrame,
      ]) {
        expect(BikeBuilders.requestInfo(1, t).cmd, 0x06);
      }
      expect(
          () => BikeBuilders.requestInfo(1, 9), throwsA(isA<BikeProtoException>()));
    });

    test('0x05 车辆设置写入帧的命令码为 0x05，带 SEQ', () {
      final f = BikeBuilders.paramSet(7, 21, 48);
      expect(f.cmd, 0x05);
      expect(f.data, <int>[7, 21, 48]);
      expect(f.hasSeq, isTrue);
      expect(f.len, 6);
    });

    test('3.2.1.5 车辆设置写入：P02=4 与 P24=23 的精确帧（P 码为十进制）', () {
      // P02 背光亮度 = 4（最亮）：A5 5A 06 EA 05 SEQ 02 04 CheckSum
      final p02 = BikeBuilders.paramSet(0x00, 2, 4);
      expect(
          BikeProto.hex(BikeProto.encode(p02)), 'A5 5A 06 EA 05 00 02 04 F5');
      // P24 助力灵敏度 = 23：P 码为十进制 24（0x18），值 23（0x17）
      final p24 = BikeBuilders.paramSet(0x00, 24, 23);
      expect(
          BikeProto.hex(BikeProto.encode(p24)), 'A5 5A 06 EA 05 00 18 17 1E');
      // 换 SEQ 只影响 SEQ 字节与校验和
      final seq5 = BikeBuilders.paramSet(0x05, 2, 4);
      expect(
          BikeProto.hex(BikeProto.encode(seq5)), 'A5 5A 06 EA 05 05 02 04 FA');
    });

    test('请求故障码 / 清除故障码：V1.5 携带 SEQ（LEN=5）', () {
      final req = BikeBuilders.faultRequest(5, FaultCategory.all);
      expect(req.cmd, 0x04);
      expect(req.data, <int>[5, 0xFE]);
      expect(req.len, 5);
      expect(req.total, 8);
      expect(BikeProto.verify(BikeProto.encode(req)), isTrue);

      final clr = BikeBuilders.faultClear(6);
      expect(clr.cmd, 0x04);
      expect(clr.data, <int>[6, 0x00]);
      expect(clr.len, 5);
    });

    test('V1.6 3.2.1.3 仪表控制：设备绑定 241 / 设备解绑 242 的精确帧', () {
      expect(CtrlAction.bind, 241);
      expect(CtrlAction.unbind, 242);
      expect(CtrlAction.nameOf(CtrlAction.bind), '设备绑定');
      expect(CtrlAction.nameOf(CtrlAction.unbind), '设备解绑');

      final bind = BikeBuilders.control(0x01, CtrlAction.bind);
      expect(bind.cmd, 0x03);
      expect(bind.data, <int>[0x01, 0xF1]);
      expect(bind.len, 5);
      expect(BikeProto.hex(BikeProto.encode(bind)), 'A5 5A 05 EA 03 01 F1 DF');
      expect(BikeProto.verify(BikeProto.encode(bind)), isTrue);

      final unbind = BikeBuilders.control(0x01, CtrlAction.unbind);
      expect(unbind.cmd, 0x03);
      expect(unbind.data, <int>[0x01, 0xF2]);
      expect(BikeProto.hex(BikeProto.encode(unbind)), 'A5 5A 05 EA 03 01 F2 E0');
      expect(BikeProto.verify(BikeProto.encode(unbind)), isTrue);
    });

    test('解析 0x06 车辆设置整包：按实机 V1.5 帧解码并映射为 P 码', () {
      // 日志 bike_log_20261216_204629.txt 中的真实整包上报帧
      final bytes = BikeProto.parseHex(
          '5A A5 17 EA 06 01 01 08 03 2E 0C 01 00 00 00 05 02 00 64 02 01 00 00 0C 00 B2')!;
      final d = BikeDecoder();
      final got = <BikeFrame>[];
      d.push(bytes, got.add);
      expect(got, hasLength(1));
      final f = got.single;
      expect(f.cmd, BikeCmd.upSettings);
      expect(f.seq, 1);
      final r = BikeParsers.vehicleSettings(f)!;
      expect(r.voltageType, 1);
      expect(r.voltageValue, 48);
      expect(r.underVoltDiff, 8);
      expect(r.underVoltValue, 40);
      expect(r.diskType, 3);
      expect(r.wheelRaw, 0x2E);
      expect(r.wheelInch, 23.0);
      expect(r.magnetCount, 12);
      expect(r.assistSensitivity, 1);
      expect(r.commProtocol, 0);
      expect(r.startMode, 0);
      expect(r.odoClear, 0);
      expect(r.sleepMinutes, 5);
      expect(r.brightness, 2);
      expect(r.flags, 0);
      expect(r.unitMile, isFalse);
      expect(r.cruiseOn, isTrue);
      expect(r.sentinelOn, isFalse);
      expect(r.speedLimit, 100);
      expect(r.driveMode, 2);
      expect(r.gearMode, 1);
      expect(r.currentGear, 0);
      expect(r.ambientMode, 0);
      expect(r.currentLimit, 12);
      expect(r.reserved, 0);

      final p = r.toParamValues();
      expect(p[1], 0); // 单位：公制
      expect(p[2], 2); // 亮度 2 → P02 = 2（Data11 直通，不能 +1）
      expect(p[3], 5);
      expect(p[4], 23.0);
      expect(p[5], 100);
      expect(p[7], 12);
      expect(p[8], 1); // 巡航 ON → P08 = 1
      expect(p[9], 2);
      expect(p[10], 5);
      expect(p.containsKey(6), isFalse); // P06 无读取字段
      expect(p[21], 48);
      expect(p[22], 40);
      expect(p[23], 12);
      expect(p[24], 1);
      expect(p[25], 12);
      expect(p[27], 0);
      expect(p[28], 0);
      expect(p[29], 0);
      expect(p.length, 17);

      // 帧详情与摘要都能正常生成
      final parsed = BikeParsers.parse(f)!;
      expect(parsed['voltage'], 48);
      expect(parsed['underVolt'], 40);
      final s = BikeParsers.summarize(f);
      expect(s, contains('48V'));
      expect(s, contains('欠压40V'));
    });

    test('0x06 数据不足 19 字节返回 null，不构造伪设置', () {
      const short =
          BikeFrame(false, BikeCmd.upSettings, <int>[0x01, 1, 2, 3]);
      expect(BikeParsers.vehicleSettings(short), isNull);
      expect(BikeParsers.parse(short), isNull);
    });
  });

  group('帧校验', () {
    test('长度不符 / TYPE 错误 / 校验和错误都判为非法', () {
      final ok = BikeProto.encode(BikeBuilders.hello(1));
      expect(BikeProto.verify(ok), isTrue);

      final badLen = List<int>.from(ok)..[2] = 0x09;
      expect(BikeProto.verify(badLen), isFalse);

      final badType = List<int>.from(ok)..[3] = 0x00;
      expect(BikeProto.verify(badType), isFalse);

      final badSum = List<int>.from(ok)..[ok.length - 1] = 0x00;
      expect(BikeProto.verify(badSum), isFalse);
    });
  });

  group('流式解码器', () {
    test('单帧完整接收', () {
      final d = BikeDecoder();
      final got = <BikeFrame>[];
      d.push(BikeProto.encode(BikeBuilders.hello(3)), got.add);
      expect(got, hasLength(1));
      expect(got.single.cmd, BikeCmd.downHello);
      expect(got.single.seq, 3);
      expect(got.single.body, <int>[0xAA]);
    });

    test('半包（先到前 4 字节）不会丢帧', () {
      final d = BikeDecoder();
      final got = <BikeFrame>[];
      final bytes = BikeProto.encode(BikeBuilders.hello(4));
      d.push(bytes.sublist(0, 4), got.add);
      expect(got, isEmpty);
      expect(d.pending, 4);
      d.push(bytes.sublist(4), got.add);
      expect(got, hasLength(1));
      expect(d.pending, 0);
    });

    test('粘包一次到达两帧', () {
      final d = BikeDecoder();
      final got = <BikeFrame>[];
      d.push(<int>[
        ...BikeProto.encode(BikeBuilders.hello(5)),
        ...BikeProto.encode(BikeBuilders.heartbeat(6, 1)),
      ], got.add);
      expect(got, hasLength(2));
      expect(got[0].cmd, BikeCmd.downHello);
      expect(got[1].cmd, BikeCmd.downHeartbeat);
    });

    test('前缀噪声被丢弃并计数，后续帧仍可解析', () {
      final d = BikeDecoder();
      final got = <BikeFrame>[];
      d.push(
          <int>[0x00, 0x11, 0x22, ...BikeProto.encode(BikeBuilders.hello(7))],
          got.add);
      expect(got, hasLength(1));
      expect(d.noise, 3);
    });

    test('校验和错误的帧被跳过，不阻塞下一帧', () {
      final d = BikeDecoder();
      final got = <BikeFrame>[];
      final bad = List<int>.from(BikeProto.encode(BikeBuilders.hello(8)));
      bad[bad.length - 1] ^= 0xFF; // 破坏校验和
      d.push(
          <int>[...bad, ...BikeProto.encode(BikeBuilders.hello(9))], got.add);
      expect(d.checksumErrors, greaterThanOrEqualTo(1));
      expect(got, hasLength(1));
      expect(got.single.seq, 9);
    });

    test('双向帧头都能识别，并标记方向', () {
      final d = BikeDecoder();
      final got = <BikeFrame>[];
      d.push(BikeProto.encode(BikeBuilders.hello(1)), got.add);
      d.push(
        BikeProto.encode(
          const BikeFrame(false, BikeCmd.upVersion, <int>[1, 1, 0x56]),
        ),
        got.add,
      );
      expect(got[0].toMcu, isTrue);
      expect(got[1].toMcu, isFalse);
    });
  });

  group('上行解析器', () {
    BikeFrame up(int cmd, List<int> data, {bool hasSeq = true}) =>
        BikeFrame(false, cmd, data, hasSeq: hasSeq);

    test('版本号：长度前缀 + 文本', () {
      final text = 'V3.0.2'.codeUnits;
      final m = BikeParsers.version(
          up(BikeCmd.upVersion, <int>[1, text.length, ...text]))!;
      expect(m['version'], 'V3.0.2');
      expect(m['format'], 'len+text');
    });

    test('版本号：整段是文本（SEQ 之后无长度前缀）也能解析', () {
      final m = BikeParsers.version(
          up(BikeCmd.upVersion, <int>[0x01, ...'V1.2.0'.codeUnits]))!;
      expect(m['version'], 'V1.2.0');
      expect(m['format'], 'text');
    });

    test('版本号：无法识别时退化为 HEX，不抛异常', () {
      final m = BikeParsers.version(
          up(BikeCmd.upVersion, <int>[0xFF, 0xFE, 0xFD, 0xFC, 0xFB]))!;
      expect('${m['version']}'.startsWith('HEX'), isTrue);
    });

    test('故障上报：V1.5 带 SEQ，body 按「类别 + 代码」成对解析', () {
      final one = BikeParsers.faultReport(
          up(BikeCmd.upFault, <int>[0x07, 0x01, 0x01]))!;
      expect(one, hasLength(1));
      expect(one.single.category, 0x01);
      expect(one.single.code, 0x01);

      final multi = BikeParsers.faultReport(
          up(BikeCmd.upFault, <int>[0x07, 0x01, 0x01, 0x02, 0x01]))!;
      expect(multi, hasLength(2));
      expect(multi[1].category, 0x02);
    });

    test('仪表绑定信息：绑定标志 + MAC（取最低 6 字节）', () {
      final bound = BikeParsers.mac(up(BikeCmd.upMac,
          <int>[0x04, 0x55, 0xC8, 0x2B, 0x96, 0x1F, 0x0A, 0x11]))!;
      expect(bound['bound'], isTrue);
      expect(bound['mac'], 'C8:2B:96:1F:0A:11');

      final unbound = BikeParsers.mac(up(BikeCmd.upMac,
          <int>[0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]))!;
      expect(unbound['bound'], isFalse);
      expect(unbound['mac'], '00:00:00:00:00:00');
    });

    test('车身帧与日志：SEQ 之后 Data1 是长度，后续为内容', () {
      final body = BikeParsers.bodyFrame(
          up(BikeCmd.upBodyFrame, <int>[0x01, 0x03, 0x3A, 0x1A, 0x52]))!;
      expect(body['actualLen'], 3);
      expect(body['bytes'], <int>[0x3A, 0x1A, 0x52]);

      final log = BikeParsers.logText(
          up(BikeCmd.upLog, <int>[0x01, 0x05, 0x4F, 0x4B, 0x21, 0x21, 0x21]))!;
      expect(log['text'], 'OK!!!');
    });

    test('长度字段大于实际数据时标记截断', () {
      final m = BikeParsers.logText(up(BikeCmd.upLog, <int>[0x01, 10, 0x41]))!;
      expect(m['truncated'], isTrue);
      expect(m['text'], 'A');
    });

    test('升级结果码映射', () {
      expect(BikeParsers.otaResult(up(BikeCmd.upOtaResult, <int>[1, 1]))!['ok'],
          isTrue);
      expect(
          BikeParsers.otaResult(up(BikeCmd.upOtaResult, <int>[1, 2]))!['text'],
          'CRC 校验失败');
    });

    test('摘要不抛异常且包含命令名', () {
      final s = BikeParsers.summarize(
          up(BikeCmd.upFault, <int>[0x07, 0x01, 0x01]));
      expect(s.contains('故障'), isTrue);
      final s2 = BikeParsers.summarize(up(BikeCmd.upSettings, <int>[
        0x01, 1, 8, 3, 46, 12, 1, 0, 0, 0, 5, 2, 0, 100, 2, 1, 0, 0, 12, 0
      ]));
      expect(s2.contains('48V'), isTrue);
      expect(s2.contains('欠压40V'), isTrue);
    });

    test('0x07 车辆基础信息上报：实机帧解码（含 SEQ）并提取主页指标', () {
      // 日志 bike_log_20261216_151135.txt 中的真实帧（SEQ=0x9E，开机、29.7V）
      final bytes = BikeProto.parseHex(
          '5A A5 19 EA 07 9E 00 00 01 29 00 00 00 00 00 00 00 00 00 00 '
          '01 00 01 00 00 02 D1 8E')!;
      final d = BikeDecoder();
      final got = <BikeFrame>[];
      d.push(bytes, got.add);
      expect(got, hasLength(1));
      final f = got.single;
      expect(f.toMcu, isFalse);
      expect(f.cmd, BikeCmd.upBasic);
      expect(f.seq, 0x9E);
      expect(bikeCmdName(f.cmd, toMcu: false), '车辆基础信息上报');
      final m = BikeParsers.parse(f)!;
      expect(m['locked'], isFalse);
      expect(m['soc'], 0);
      expect(m['volt'], 29.7);
      expect(m['speed'], 0);
      expect(m['gear'], 0);
      expect(m['odo'], 0.0);
      expect(m['trip'], 0.0);
      expect(m['fault1'], 0x01);
      expect(m['powerOn'], isTrue);
      expect(m['rideMinutes'], 0x02D1);
      final s = BikeParsers.summarize(f);
      expect(s, contains('车辆基础信息上报'));
      expect(s, contains('29.7V'));
    });

    test('0x07 字段换算：电压 0.1V、里程 0.1km，英里单位换算为公制', () {
      // SEQ=1 + Data0..Data20
      final d = <int>[
        0x01,
        0x01, 87, // 解锁状态=上锁、电量 87%
        0x01, 0xA2, // 电压 41.8V
        0x00, // KM(KM/H)
        25, 3, // 车速 25km/h、3 档
        0x00, 0x12, 0x34, // 总里程 466.0km
        0x00, 0x64, // 小里程 10.0km
        0x00, 0xFA, // 续航 25.0km
        0x00, 0x00, // 无故障、无报警
        0x01, // 开机
        12, 30, // 平均 / 最大车速
        0x00, 0x45, // 骑行时间 69 分钟
      ];
      final m = BikeParsers.basicInfo(BikeFrame(false, BikeCmd.upBasic, d))!;
      expect(m['locked'], isTrue);
      expect(m['soc'], 87);
      expect(m['volt'], 41.8);
      expect(m['speed'], 25.0);
      expect(m['gear'], 3);
      expect(m['odo'], 466.0);
      expect(m['trip'], 10.0);
      expect(m['range'], 25.0);
      expect(m['powerOn'], isTrue);
      expect(m['avgSpeed'], 12);
      expect(m['maxSpeed'], 30);
      expect(m['rideMinutes'], 69);

      // Data4 Bit0=1 英里单位：10 MPH → 16.09 km/h，总里程 10 mile → 16.09 km
      final mil = List<int>.from(d);
      mil[5] = 0x01; // Data4（下标：SEQ 占 0，Data4 在 5）
      mil[6] = 10; // Data5 车速
      mil[8] = 0x00;
      mil[9] = 0x00;
      mil[10] = 0x0A; // Data7~9 总里程 raw=10
      final mm = BikeParsers.basicInfo(BikeFrame(false, BikeCmd.upBasic, mil))!;
      expect(mm['mile'], isTrue);
      expect(mm['speed'] as double, closeTo(16.09, 0.01));
      expect(mm['odo'] as double, closeTo(16.09, 0.01));
    });

    test('0x07 数据不足 21 字节返回 null，不产生伪数据', () {
      const f = BikeFrame(false, BikeCmd.upBasic, <int>[0x01, 0, 0]);
      expect(BikeParsers.basicInfo(f), isNull);
      expect(BikeParsers.parse(f), isNull);
    });
  });

  group('HEX 工具', () {
    test('兼容空格 / 逗号 / 连字符 / 0x 前缀', () {
      expect(BikeProto.parseHex('A5 5A 05'), <int>[0xA5, 0x5A, 0x05]);
      expect(BikeProto.parseHex('0xA5,0x5A,0x05'), <int>[0xA5, 0x5A, 0x05]);
      expect(BikeProto.parseHex('A5-5A-05'), <int>[0xA5, 0x5A, 0x05]);
    });

    test('非法输入返回 null', () {
      expect(BikeProto.parseHex('A5 5'), isNull);
      expect(BikeProto.parseHex('ZZ'), isNull);
    });
  });
}
