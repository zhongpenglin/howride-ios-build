/// Android / iOS 的 BLE 实现：MethodChannel + EventChannel
///
/// 原生侧（Kotlin BleManager / Swift BleCentral）负责：
/// 扫描不过滤服务、连接后协商 MTU、订阅 ff02/ff06/ff07/ff14/ff22、
/// 选择下行写通道（ff21 优先，缺失回退 ff01 或任意可写特征）。
library;

import 'dart:async';

import 'package:flutter/services.dart';

import 'ble_types.dart';

BlePlatform createBlePlatform() => BleChannelPlatform();

const MethodChannel _ch = MethodChannel('bike_app/ble');
const EventChannel _ev = EventChannel('bike_app/ble_events');

class BleChannelPlatform implements BlePlatform {
  final StreamController<BleEvent> _ctl =
      StreamController<BleEvent>.broadcast();
  StreamSubscription<dynamic>? _sub;
  int _mtu = 23;
  bool _connected = false;

  BleChannelPlatform() {
    _sub = _ev.receiveBroadcastStream().listen(_onRaw);
  }

  void _onRaw(dynamic raw) {
    if (raw is! Map) return;
    final m = Map<String, dynamic>.from(raw);
    switch (m['type'] as String?) {
      case 'scanResult':
        _ctl.add(BleEvent(
          BleEventType.scanResult,
          mac: m['mac'] as String?,
          name: m['name'] as String?,
          rssi: (m['rssi'] as num?)?.toInt(),
          model: (m['model'] as num?)?.toInt(),
          state: (m['state'] as num?)?.toInt(),
          battery: (m['battery'] as num?)?.toInt(),
          hasAdv: m['hasAdv'] == true,
        ));
        break;
      case 'scanStopped':
        _ctl.add(
            BleEvent(BleEventType.scanStopped, reason: m['reason'] as String?));
        break;
      case 'rssi':
        _ctl.add(BleEvent(BleEventType.rssi,
            rssi: (m['rssi'] as num?)?.toInt()));
        break;
      case 'bluetoothOff':
        _ctl.add(const BleEvent(BleEventType.bluetoothOff));
        break;
      case 'connected':
        _connected = true;
        _mtu = (m['mtu'] as num?)?.toInt() ?? 23;
        _ctl.add(BleEvent(
          BleEventType.connected,
          mtu: _mtu,
          writeChar: m['writeChar'] as String?,
          writeFallback: m['writeFallback'] as bool?,
        ));
        break;
      case 'connectTimeout':
        _ctl.add(
            const BleEvent(BleEventType.connectTimeout, reason: 'TIMEOUT'));
        break;
      case 'connectError':
        _ctl.add(BleEvent(BleEventType.connectError,
            reason: m['reason'] as String? ?? 'ERROR'));
        break;
      case 'disconnected':
        _connected = false;
        _ctl.add(BleEvent(BleEventType.disconnected,
            reason: m['reason'] as String? ?? 'lost'));
        break;
      case 'notify':
        _ctl.add(BleEvent(
          BleEventType.notify,
          char: m['char'] as String? ?? 'ff02',
          bytes: _hexToBytes(m['hex'] as String? ?? ''),
        ));
        break;
      case 'writeError':
        _ctl.add(BleEvent(BleEventType.writeError,
            reason: m['reason'] as String? ?? 'WRITE_FAIL'));
        break;
      case 'subscribed':
        _ctl.add(BleEvent(
          BleEventType.subscribed,
          char: m['char'] as String? ?? '',
          ok: m['ok'] == true,
          chars: (m['chars'] as List?)?.map((e) => '$e').toList(),
          reason: (m['failed'] as List?)?.map((e) => '$e').join('、'),
        ));
        break;
      case 'bondChanged':
        _ctl.add(BleEvent(
          BleEventType.bondChanged,
          mac: m['mac'] as String?,
          reason: m['state'] as String?,
        ));
        break;
      case 'sysEvent':
        _ctl.add(BleEvent(
          BleEventType.sysEvent,
          reason: m['msg'] as String?,
        ));
        break;
    }
  }

  @override
  bool get supported => true;

  @override
  Stream<BleEvent> get events => _ctl.stream;

  @override
  Future<PermState> permStatus() async {
    final r = await _ch.invokeMapMethod<String, dynamic>('permStatus');
    return PermState(
      bleScan: r?['bleScan'] == true,
      bleConnect: r?['bleConnect'] == true,
      location: r?['location'] != false,
      bluetoothOn: r?['bluetoothOn'] == true,
    );
  }

  @override
  Future<bool> requestPermissions() async {
    final ok = await _ch.invokeMethod<bool>('requestPermissions');
    return ok ?? false;
  }

  @override
  Future<void> startScan(int durationSec) async {
    await _ch.invokeMethod('startScan', {'duration': durationSec});
  }

  @override
  Future<void> stopScan() async {
    await _ch.invokeMethod('stopScan');
  }

  @override
  Future<List<BondedDevice>> bondedDevices() async {
    final raw = await _ch.invokeListMethod<dynamic>('bondedDevices');
    if (raw == null) return const <BondedDevice>[];
    final out = <BondedDevice>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final m = Map<String, dynamic>.from(e);
      final mac = '${m['mac'] ?? ''}';
      if (mac.isEmpty) continue;
      out.add(BondedDevice(
        mac: mac,
        name: '${m['name'] ?? ''}',
        type: (m['type'] as num?)?.toInt() ?? 0,
      ));
    }
    return out;
  }

  @override
  Future<void> connect(String mac) async {
    await _ch.invokeMethod('connect', {'mac': mac});
  }

  @override
  Future<void> disconnect() async {
    await _ch.invokeMethod('disconnect');
  }

  @override
  Future<int> mtu() async {
    // 已通过 connected 事件拿到 mtu，这里做一次兜底查询
    final v = await _ch.invokeMethod<int>('mtu');
    if (v != null && v > 0) _mtu = v;
    return _mtu;
  }

  @override
  Future<String> deviceName(String mac) async {
    final s = await _ch.invokeMethod<String>('deviceName', {'mac': mac});
    return s ?? '';
  }

  @override
  Future<List<String>> subscribedChars() async {
    final l = await _ch.invokeListMethod<String>('subscribed');
    return l ?? const <String>[];
  }

  @override
  Future<WriteResult> write(String charUuid, List<int> bytes) async {
    if (!_connected) return const WriteResult(false, 'NOT_CONNECTED');
    final r = await _ch.invokeMapMethod<String, dynamic>('write', {
      'char': charUuid,
      'hex':
          bytes.map((e) => (e & 0xFF).toRadixString(16).padLeft(2, '0')).join(),
    });
    if (r == null) return const WriteResult(false, 'WRITE_FAIL');
    return WriteResult(r['ok'] == true, r['reason'] as String?);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ctl.close();
  }

  static List<int> _hexToBytes(String hex) {
    final clean = hex.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    if (clean.isEmpty || clean.length.isOdd) return const <int>[];
    final out = <int>[];
    for (var i = 0; i < clean.length; i += 2) {
      out.add(int.parse(clean.substring(i, i + 2), radix: 16));
    }
    return out;
  }
}
