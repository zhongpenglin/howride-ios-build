/// 端到端链路单测（演示模式）
///
/// 内置模拟终端会真实解析 APP 下发的帧并按协议回包，因此这一组用例覆盖了
/// 「编码 → 写入 → 外设解析 → 外设回包 → 解码 → 业务处理」的完整闭环，
/// 真机上唯一不同的只有传输层。
library;

import 'package:bike_app/core/model/link_state.dart';
import 'package:bike_app/core/model/log_entry.dart'; // LogLevel.tag 扩展
import 'package:bike_app/core/protocol/commands.dart';
import 'package:bike_app/core/protocol/frame.dart';
import 'package:bike_app/core/service/app_controller.dart';
import 'package:bike_app/platform/ble_types.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 语言切换会顺带把偏好写入原生侧（prefsSet），单测里把这条通道替换成
  // 内存实现：既避免 "Binding has not yet been initialized"，也不依赖真机。
  TestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, String> prefs = <String, String>{};

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('bike_app/native'),
      (MethodCall call) async {
        switch (call.method) {
          case 'prefsSet':
            final m = Map<String, dynamic>.from(call.arguments as Map);
            prefs['${m['key']}'] = '${m['value']}';
            return true;
          case 'prefsGet':
            final m = Map<String, dynamic>.from(call.arguments as Map);
            return prefs['${m['key']}'];
          default:
            return null;
        }
      },
    );
  });

  late AppController c;

  setUp(() async {
    prefs.clear();
    // 演示模式不经过原生通道，用空实现即可
    c = AppController(platform: UnsupportedBlePlatform());
    await c.connectDemo();
  });

  tearDown(() {
    c.dispose();
  });

  test('演示连接完成握手并拿到版本号', () {
    expect(c.link.state, LinkState.connected);
    expect(c.link.handshaked, isTrue);
    expect(c.link.version, isNotEmpty);
    expect(c.isDemo, isTrue);
    // 握手帧与应答都应留在帧列表里，便于工厂模式页回看
    expect(c.link.frames, isNotEmpty);
    expect(
      c.link.frames.any((r) => !r.tx && r.frame.cmd == BikeCmd.upVersion),
      isTrue,
    );
  });

  test('按键下发：协议编码正确且被外设执行', () async {
    final err = await c.sendKey(CtrlAction.headlight);
    expect(err, isNull);
    expect(c.sends, hasLength(1));
    expect(c.sends.first.name, CtrlAction.nameOf(CtrlAction.headlight));
    expect(c.sends.first.ok, isTrue);
    // 下发帧头为 A5 5A，命令 0x03
    expect(
      c.link.frames.any((r) => r.tx && r.frame.cmd == BikeCmd.downControl),
      isTrue,
    );
  });

  test('设备绑定 / 解绑按键：下发 CMD 0x03 动作码 241 / 242', () async {
    expect(await c.sendKey(CtrlAction.bind), isNull);
    expect(await c.sendKey(CtrlAction.unbind), isNull);
    // frames 为时间倒序（最新在前）
    final downs = c.link.frames
        .where((r) => r.tx && r.frame.cmd == BikeCmd.downControl)
        .map((r) => r.frame)
        .toList();
    expect(downs, hasLength(2));
    expect(downs[1].body, <int>[CtrlAction.bind]);
    expect(downs[0].body, <int>[CtrlAction.unbind]);
    expect(downs[1].data, <int>[downs[1].seq, 0xF1]);
    expect(downs[0].data, <int>[downs[0].seq, 0xF2]);
    expect(downs.every((f) => f.len == 5), isTrue);
    expect(c.sends[0].name, '设备解绑');
    expect(c.sends[0].ok, isTrue);
    expect(c.sends[1].name, '设备绑定');
    expect(c.sends[1].ok, isTrue);
  });

  test('车辆设置：只下发变更项，下发后 dirty 清空', () async {
    expect(c.hasDirty, isFalse);
    expect(c.setParamValue('P05', 30), isNull); // 限速 30
    expect(c.setParamValue('P04', 27), isNull); // 轮径 27
    expect(c.dirtyCodes, <String>{'P05', 'P04'});

    final err = await c.saveParams();
    expect(err, isEmpty);
    expect(c.hasDirty, isFalse);
    expect(c.savingParams, isFalse);
    // 一帧一项：两帧车辆设置
    final txParams = c.link.frames
        .where((r) => r.tx && r.frame.cmd == BikeCmd.downParams)
        .map((r) => r.frame)
        .toList();
    expect(txParams.length, greaterThanOrEqualTo(2));
    // V1.5：下行帧带 SEQ + P 码 + 参数值，LEN=6
    for (final f in txParams) {
      expect(f.hasSeq, isTrue);
      expect(f.len, 6);
    }
    expect(txParams.any((f) => f.body[0] == 5 && f.body[1] == 30), isTrue);
    expect(txParams.any((f) => f.body[0] == 4 && f.body[1] == 27), isTrue);
  });

  test('修改即下发：背光亮度 1→3 立即各发一帧 P02=3（协议 3.2.1.5）', () async {
    // 默认 P02=4（最亮），先改 1 再改 3：每次修改立即下发一帧
    expect(await c.applyParam('P02', 1), isNull);
    expect(await c.applyParam('P02', 3), isNull);
    expect(c.valueOf('P02'), 3);
    expect(c.hasDirty, isFalse, reason: '下发成功后基线跟随，不再是「已修改」');

    final downs = c.link.frames
        .where((r) => r.tx && r.frame.cmd == BikeCmd.downParams)
        .map((r) => r.frame)
        .toList();
    expect(downs, hasLength(2)); // 一帧一项：1 → 一帧，3 → 一帧
    // frames 为时间倒序（最新在前）
    expect(downs[1].body, <int>[2, 1]);
    expect(downs[0].body, <int>[2, 3]);
    final f = downs.first;
    expect(f.hasSeq, isTrue);
    expect(f.len, 6);
    final bytes = BikeProto.encode(f);
    expect(BikeProto.verify(bytes), isTrue);
    // 帧头与命令码：A5 5A 06 EA 05 SEQ 02 03 CheckSum
    expect(bytes.sublist(0, 5), <int>[0xA5, 0x5A, 0x06, 0xEA, 0x05]);
    expect(bytes.sublist(5, 8), <int>[f.seq, 0x02, 0x03]);
  });

  test('背光亮度回读：下发 P02=2 后同步回填仍为 2，不再跳成 3', () async {
    expect(await c.applyParam('P02', 2), isNull);
    expect(c.valueOf('P02'), 2);

    final applied = await c.syncParamsFromDevice();
    expect(applied, 17);
    expect(c.valueOf('P02'), 2, reason: '终端回传 Data11=2 应回填为 P02=2');
  });

  test('修改即下发：助力灵敏度 P24=23 对应十进制 P 码 24（0x18）', () async {
    expect(await c.applyParam('P24', 23), isNull);
    final f = c.link.frames
        .firstWhere((r) => r.tx && r.frame.cmd == BikeCmd.downParams)
        .frame;
    expect(f.body, <int>[24, 23]);
    expect(f.len, 6);
    expect(BikeProto.verify(BikeProto.encode(f)), isTrue);
    expect(c.hasDirty, isFalse);
  });

  test('值未变化不重复下发', () async {
    // 默认 P02=4，再设 4 不应发帧
    expect(await c.applyParam('P02', 4), isNull);
    expect(
      c.link.frames.where((r) => r.tx && r.frame.cmd == BikeCmd.downParams),
      isEmpty,
    );
    expect(await c.applyParam('P02', 3), isNull);
    expect(await c.applyParam('P02', 3), isNull);
    expect(
      c.link.frames.where((r) => r.tx && r.frame.cmd == BikeCmd.downParams),
      hasLength(1),
    );
  });

  test('未连接时修改只改界面值并标脏，不伪造下发', () async {
    await c.disconnect();
    expect(await c.applyParam('P05', 30), AppController.offlineParamMsg);
    expect(c.valueOf('P05'), 30);
    expect(c.dirtyCodes, contains('P05'));
    expect(
      c.link.frames.where((r) => r.tx && r.frame.cmd == BikeCmd.downParams),
      isEmpty,
    );
  });

  test('修改即下发：越界值被拦截，不写入也不发帧', () async {
    expect(await c.applyParam('P05', 200), isNotNull);
    expect(await c.applyParam('P22', 10), isNotNull); // 低于 P21−12
    expect(c.valueOf('P05'), 25);
    expect(c.hasDirty, isFalse);
    expect(
      c.link.frames.where((r) => r.tx && r.frame.cmd == BikeCmd.downParams),
      isEmpty,
    );
  });

  test('越界参数被拦截，不写入', () {
    expect(c.setParamValue('P05', 200), isNotNull);
    expect(c.setParamValue('P22', 10), isNotNull); // 低于 P21−12
    expect(c.hasDirty, isFalse);
  });

  test('读取故障码：多帧上行被聚合，并与知识库映射', () async {
    final err = await c.readFaults();
    expect(err, isNull);
    expect(c.faultLoaded, isTrue);
    expect(c.faults, hasLength(4));
    expect(c.faults.first.def?.code, 'E01');
    expect(c.faultTime, isNot('--'));
  });

  test('清除故障码：下发后本地列表清空', () async {
    await c.readFaults();
    expect(c.faults, isNotEmpty);
    final err = await c.clearFaults();
    expect(err, isNull);
    expect(c.faults, isEmpty);
  });

  test('未连接时按键不伪造成功', () async {
    await c.disconnect();
    expect(c.link.state, LinkState.idle);
    final err = await c.sendKey(CtrlAction.powerOn);
    expect(err, isNotNull);
    expect(c.sends, isEmpty);
    expect(await c.readFaults(), isNotNull);
  });

  test('日志记录了关键动作，可导出为 TXT', () {
    final text = c.buildLogTxt();
    // TXT 头部带设备与版本信息，正文按「时间 [级别] [来源/模块] 内容」逐行输出
    expect(text.startsWith('# 蓝牙手机 APP 调试日志'), isTrue);
    expect(text.contains('# 协议 Protocol：BLE V1.5'), isTrue);
    expect(text.contains(' [INFO] ['), isTrue);
    expect(c.logs.any((l) => l.module == '连接'), isTrue);
    expect(c.logs.first.line.contains('[${c.logs.first.level.tag}]'), isTrue);
  });

  test('语言切换后 t() 立即返回对应语言文案', () {
    expect(c.t('系统设置'), '系统设置');
    c.lang = 'en-US';
    expect(c.t('系统设置'), 'Settings');
    expect(c.t('扫描完成，发现 {n} 台设备', {'n': '2'}),
        'Scan finished, 2 device(s) found');
    c.lang = 'ja-JP';
    expect(c.t('系统设置'), '設定');
    // 未覆盖的条目回退英文，不残留中文
    expect(
        c.t('应用运行日志，可导出 TXT 或直接分享；终端日志（0x03）单独保存在 mcudebug 文件'),
        isNot(contains('日志')));
    c.lang = 'zh-CN';
  });
}
