import CoreBluetooth
import Flutter
import UIKit
import UniformTypeIdentifiers

/// iOS 原生桥：CoreBluetooth（真实 BLE）+ 文件/分享/系统设置/常亮。
///
/// 通道协议与 Android 端完全一致：
/// - `bike_app/ble`        MethodChannel：permStatus / requestPermissions / startScan / stopScan /
///                            connect / disconnect / mtu / deviceName / subscribed / writeChar / write
/// - `bike_app/ble_events` EventChannel ：scanResult / scanStopped / bluetoothOff / connected /
///                            connectTimeout / connectError / disconnected / notify / writeError / subscribed
/// - `bike_app/native`     MethodChannel：permStatus / requestPermissions / pickFile / readFileBytes /
///                            saveFile / shareText / shareFile / openAppSettings / openBluetoothSettings /
///                            keepScreenOn / platformInfo / prefsGet / prefsSet / toast
///
/// 说明：iOS 不暴露蓝牙 MAC 地址，设备标识统一使用 `CBPeripheral.identifier`（UUID 字符串），
/// Flutter 侧把它当作 mac 字段使用；同一设备在同一台手机上该 UUID 稳定。
@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var ble: BleCentral?
  private var eventChannel: FlutterEventChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MeterDebugBridge") else {
      NSLog("[MeterDebug] registrar 不可用，原生通道未注册")
      return
    }
    registerChannels(messenger: registrar.messenger())
  }

  private func registerChannels(messenger: FlutterBinaryMessenger) {
    let central = BleCentral()
    ble = central

    let bleChannel = FlutterMethodChannel(name: "bike_app/ble", binaryMessenger: messenger)
    bleChannel.setMethodCallHandler { [weak central] call, result in
      guard let central = central else {
        result(FlutterError(code: "NO_BLE", message: "蓝牙模块未就绪", details: nil))
        return
      }
      switch call.method {
      case "permStatus":
        result(central.permMap())
      case "requestPermissions":
        central.requestPermissions(result: result)
      case "startScan":
        let args = call.arguments as? [String: Any]
        let duration = args?["duration"] as? Int ?? 12
        central.startScan(durationSec: duration)
        result(nil)
      case "stopScan":
        central.stopScan()
        result(nil)
      case "connect":
        let args = call.arguments as? [String: Any]
        guard let mac = args?["mac"] as? String else {
          result(FlutterError(code: "BAD_ARG", message: "mac required", details: nil))
          return
        }
        central.connect(identifier: mac)
        result(nil)
      case "disconnect":
        central.disconnect()
        result(nil)
      case "mtu":
        result(central.currentMtu())
      case "deviceName":
        let args = call.arguments as? [String: Any]
        result(central.deviceName(for: args?["mac"] as? String ?? ""))
      case "subscribed":
        result(central.currentSubscribed())
      case "writeChar":
        result(central.currentWriteChar())
      case "write":
        let args = call.arguments as? [String: Any]
        let char = args?["char"] as? String ?? "ff21"
        let hex = args?["hex"] as? String ?? ""
        result(central.write(charShort: char, hex: hex))
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let events = FlutterEventChannel(name: "bike_app/ble_events", binaryMessenger: messenger)
    events.setStreamHandler(central)
    eventChannel = events

    let native = FlutterMethodChannel(name: "bike_app/native", binaryMessenger: messenger)
    native.setMethodCallHandler { call, result in
      switch call.method {
      case "permStatus":
        result(NativeOps.permMap(central: central))
      case "requestPermissions":
        NativeOps.requestPermissions(central: central, result: result)
      case "pickFile":
        NativeOps.pickFile(result: result)
      case "readFileBytes":
        let args = call.arguments as? [String: Any]
        guard let uri = args?["uri"] as? String else {
          result(FlutterError(code: "BAD_ARG", message: "uri required", details: nil))
          return
        }
        NativeOps.readFileBytes(path: uri, result: result)
      case "saveFile":
        let args = call.arguments as? [String: Any]
        let name = args?["name"] as? String ?? "export.txt"
        let bytes = args?["bytes"] as? FlutterStandardTypedData
        guard let data = bytes?.data else {
          result(FlutterError(code: "BAD_ARG", message: "bytes required", details: nil))
          return
        }
        NativeOps.saveFile(name: name, data: data, result: result)
      case "shareText":
        let args = call.arguments as? [String: Any]
        NativeOps.shareText(args?["text"] as? String ?? "")
        result(nil)
      case "shareFile":
        let args = call.arguments as? [String: Any]
        let name = args?["name"] as? String ?? "share.txt"
        guard let data = (args?["bytes"] as? FlutterStandardTypedData)?.data else {
          result(FlutterError(code: "BAD_ARG", message: "bytes required", details: nil))
          return
        }
        result(NativeOps.shareFile(name: name, data: data))
      case "openAppSettings", "openBluetoothSettings":
        NativeOps.openSettings()
        result(nil)
      case "keepScreenOn":
        let args = call.arguments as? [String: Any]
        UIApplication.shared.isIdleTimerDisabled = (args?["on"] as? Bool) ?? false
        result(nil)
      case "platformInfo":
        result(NativeOps.platformInfo())
      // 轻量键值存储：界面语言、默认协议、日志开关等偏好落盘（UserDefaults）
      case "prefsGet":
        let args = call.arguments as? [String: Any]
        let key = args?["key"] as? String ?? ""
        result(UserDefaults.standard.string(forKey: key))
      case "prefsSet":
        let args = call.arguments as? [String: Any]
        let key = args?["key"] as? String ?? ""
        UserDefaults.standard.set(args?["value"] as? String ?? "", forKey: key)
        result(nil)
      case "toast":
        // Flutter 侧已用 SnackBar 呈现，原生不再重复提示
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/* ============================== BLE（CoreBluetooth） ============================== */

final class BleCentral: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, FlutterStreamHandler {
  /// 仪表终端的目标服务（仅作说明：扫描与连接都不依赖它，特征按短 UUID 索引）
  private static let svcUuid = CBUUID(string: "FF00")
  /// 部分终端把数据通道拆在 FF12 / FF20 两个自定义服务（与 Android 端一致）
  private static let targetServiceShorts = ["ff00", "ff12", "ff20"]
  /// 下行写通道候选：优先 FF21（V3.0.2 起的终端），旧终端只有 FF01 时自动回退
  private static let writeCandidates = ["ff21", "ff01"]
  /// 需要主动订阅通知的特征（ff02 应答/上报、ff06 日志、ff07 升级进度；
  /// ff14/ff22 为部分终端 FF12/FF20 服务的通知通道）
  private static let notifyTargets = ["ff02", "ff06", "ff07", "ff14", "ff22"]
  /// 广播厂商数据（厂商 ID 0x0A0B）里带型号/状态/电量
  private static let manufacturerId: UInt16 = 0x0A0B

  private var central: CBCentralManager!
  private var sink: FlutterEventSink?
  private var pendingEvents: [[String: Any]] = []

  private var discovered: [UUID: CBPeripheral] = [:]
  private var lastRssi: [UUID: Int] = [:]
  private var lastHadName: [UUID: Bool] = [:]
  private var peripheral: CBPeripheral?
  /// 特征表：短 UUID 一律小写（ff02/ff21…），写入与订阅都按小写查找
  private var chars: [String: CBCharacteristic] = [:]
  private var knownServices: [CBService] = []
  /// 尚未回调 didDiscoverCharacteristics 的服务（全部发现完才上报 connected）
  private var pendingCharServices: Set<String> = []
  private var subscribedChars: [String] = []

  private var mtu = 23
  private var connected = false
  /// 本次连接实际使用的下行写通道（FF21 优先，缺失时回退 FF01）
  private var writeChar = "ff21"
  private var writeFallback = false
  private var manualClose = false
  private var scanTimer: DispatchWorkItem?
  private var connectTimer: DispatchWorkItem?
  private var pendingPermResults: [FlutterResult] = []

  override init() {
    super.init()
    // queue 为 nil 时回调在主线程，符合 Flutter 通道线程要求
    central = CBCentralManager(delegate: self, queue: nil)
  }

  /* ---------------- 事件上报 ---------------- */

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    for e in pendingEvents {
      events(e)
    }
    pendingEvents.removeAll()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  private func emit(_ event: [String: Any]) {
    if let sink = sink {
      sink(event)
    } else if pendingEvents.count < 64 {
      // 通道尚未就绪（如页面重建期间）先缓存，避免丢事件
      pendingEvents.append(event)
    }
  }

  private func emitError(_ reason: String) {
    emit(["type": "writeError", "reason": reason])
  }

  /* ---------------- 权限与状态 ---------------- */

  /// CBCentralManagerDelegate 的必选方法（缺失会导致 Swift 编译不通过）
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    resolvePendingPermissions(state: central.state)
  }

  private func resolvePendingPermissions(state: CBCentralManager.State) {
    guard !pendingPermResults.isEmpty else { return }
    let auth = CBManager.authorization
    var value: Bool?
    if auth == .allowedAlways {
      // 权限已授予（即使蓝牙开关处于关闭状态，权限本身已通过）
      value = true
    } else if auth == .denied || auth == .restricted || state == .unsupported {
      value = false
    }
    // .notDetermined 且弹窗尚未作答：保持等待，等系统回调状态变化后再返回
    guard let allowed = value else { return }
    let list = pendingPermResults
    pendingPermResults.removeAll()
    for r in list { r(allowed) }
  }

  func permMap() -> [String: Any] {
    let granted = CBManager.authorization == .allowedAlways
    // 权限未授予时系统不会给出真实蓝牙开关状态（state 为 unauthorized/unknown），
    // 这里仍按「蓝牙已开」上报，让 Flutter 侧走「申请权限 / 去设置授权」分支，
    // 而不是误报「蓝牙未开启」。
    let st = central.state
    let btOff = st == .poweredOff || st == .unsupported || st == .resetting
    return [
      "bleScan": granted,
      "bleConnect": granted,
      "location": true, // iOS 扫描不需要定位权限
      "bluetoothOn": !btOff,
    ]
  }

  /// 申请蓝牙权限：已授权/已拒绝立即返回；首次弹窗时等用户在系统框里作出选择
  func requestPermissions(result: @escaping FlutterResult) {
    let auth = CBManager.authorization
    if auth == .allowedAlways {
      result(true)
      return
    }
    if auth == .denied || auth == .restricted || central.state == .unsupported {
      result(false)
      return
    }
    pendingPermResults.append(result)
    // CBCentralManager 在 init 时已触发系统蓝牙授权弹窗；
    // 结果通过 centralManagerDidUpdateState 回调返回。
  }

  /* ---------------- 扫描 ---------------- */

  func startScan(durationSec: Int) {
    let auth = CBManager.authorization
    if auth == .denied || auth == .restricted {
      emit(["type": "scanStopped", "reason": "NO_PERMISSION"])
      return
    }
    guard central.state == .poweredOn else {
      emit(["type": "bluetoothOff"])
      return
    }
    stopScanInternal()
    lastRssi.removeAll()
    lastHadName.removeAll()
    // 不指定服务 UUID：withServices 传 nil 时系统会上报附近全部 BLE 外设
    central.scanForPeripherals(
      withServices: nil,
      options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
    )
    let work = DispatchWorkItem { [weak self] in
      self?.stopScanInternal()
      self?.emit(["type": "scanStopped"])
    }
    scanTimer = work
    let sec = max(4, min(durationSec, 60))
    DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(sec), execute: work)
  }

  private func stopScanInternal() {
    if central.state == .poweredOn {
      central.stopScan()
    }
    scanTimer?.cancel()
    scanTimer = nil
  }

  func stopScan() {
    stopScanInternal()
    emit(["type": "scanStopped"])
  }

  func centralManager(
    _ central: CBCentralManager,
    didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any],
    rssi RSSI: NSNumber
  ) {
    let id = peripheral.identifier
    let rssi = RSSI.intValue
    if rssi == 127 { return } // 127 表示 RSSI 暂不可用
    var name = peripheral.name ?? ""
    if name.isEmpty {
      name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
    }
    let known = !name.isEmpty

    // 与 Android 对齐：RSSI 变化小于 3dBm 的重复包不再上报；
    // 若这次拿到了名称而上一次没有，必须放行，否则名字永远是「未知设备」。
    let nameUpgraded = known && lastHadName[id] != true
    if let prev = lastRssi[id], abs(prev - rssi) < 3, !nameUpgraded { return }
    lastRssi[id] = rssi
    lastHadName[id] = known
    discovered[id] = peripheral

    var model: Any = NSNull()
    var state: Any = NSNull()
    var battery: Any = NSNull()
    if let raw = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, raw.count >= 10 {
      // iOS 的厂商数据含 2 字节小端公司 ID（Android 侧已按 0x0A0B 过滤），
      // 这里校验公司 ID 后按同一偏移解析型号/状态/电量。
      let bytes = [UInt8](raw)
      let cid = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
      if cid == BleCentral.manufacturerId {
        model = (Int(bytes[4]) << 8) | Int(bytes[5])
        state = Int(bytes[8])
        battery = Int(bytes[9])
      }
    }

    emit([
      "type": "scanResult",
      "mac": id.uuidString,
      "name": known ? name : "未知设备",
      "rssi": rssi,
      "model": model,
      "state": state,
      "battery": battery,
      "hasAdv": !advertisementData.isEmpty,
    ])
  }

  /* ---------------- 连接 ---------------- */

  func connect(identifier: String) {
    let auth = CBManager.authorization
    if auth == .denied || auth == .restricted {
      emit(["type": "connectError", "reason": "NO_PERMISSION"])
      return
    }
    guard central.state == .poweredOn else {
      emit(["type": "bluetoothOff"])
      return
    }
    guard let uuid = UUID(uuidString: identifier) else {
      emit(["type": "connectError", "reason": "BAD_ID"])
      return
    }
    guard let target = discovered[uuid] ?? central.retrievePeripherals(withIdentifiers: [uuid]).first else {
      emit(["type": "connectError", "reason": "NOT_FOUND"])
      return
    }

    // 清理上一次未完成的连接与超时任务，避免旧定时器/旧回调影响新连接
    connectTimer?.cancel()
    connectTimer = nil
    if let old = peripheral, old !== target {
      old.delegate = nil
      central.cancelPeripheralConnection(old)
    }
    connected = false
    chars.removeAll()
    knownServices = []
    pendingCharServices.removeAll()
    subscribedChars.removeAll()
    writeChar = BleCentral.writeCandidates[0]
    writeFallback = false
    mtu = 23
    manualClose = false
    peripheral = target
    target.delegate = self

    let work = DispatchWorkItem { [weak self] in
      guard let self = self, !self.connected else { return }
      self.manualClose = true
      self.closePeripheral()
      self.emit(["type": "connectTimeout"])
    }
    connectTimer = work
    DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(10), execute: work)

    central.connect(target, options: nil)
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard peripheral === self.peripheral else {
      central.cancelPeripheralConnection(peripheral)
      return
    }
    // 遍历全部服务（不限制 0xFF00）：特征按短 UUID 索引，ff01/ff02 等目标特征不依赖服务归属
    peripheral.discoverServices(nil)
  }

  func centralManager(
    _ central: CBCentralManager,
    didFailToConnect peripheral: CBPeripheral,
    error: Error?
  ) {
    guard peripheral === self.peripheral else { return }
    failConnect(reason: error?.localizedDescription ?? "CONNECT_FAIL")
  }

  func centralManager(
    _ central: CBCentralManager,
    didDisconnectPeripheral peripheral: CBPeripheral,
    error: Error?
  ) {
    guard peripheral === self.peripheral else { return }
    let was = connected
    connected = false
    chars.removeAll()
    knownServices = []
    pendingCharServices.removeAll()
    subscribedChars.removeAll()
    peripheral.delegate = nil
    self.peripheral = nil
    connectTimer?.cancel()
    connectTimer = nil
    if was || !manualClose {
      emit(["type": "disconnected", "reason": manualClose ? "manual" : "lost"])
    }
  }

  /// 连接过程中出现错误：上报 connectError 并释放连接（不再补发 disconnected，避免重复报错）
  private func failConnect(reason: String) {
    connectTimer?.cancel()
    connectTimer = nil
    manualClose = true
    connected = false
    emit(["type": "connectError", "reason": reason])
    closePeripheral()
  }

  /* ---------------- 服务与特征 ---------------- */

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard peripheral === self.peripheral else { return }
    if let error = error {
      failConnect(reason: "DISCOVER_FAIL: \(error.localizedDescription)")
      return
    }
    let services = peripheral.services ?? []
    knownServices = services
    if services.isEmpty {
      failConnect(reason: "NO_SERVICE")
      return
    }
    pendingCharServices = Set(services.map { $0.uuid.uuidString })
    for svc in services {
      peripheral.discoverCharacteristics(nil, for: svc)
    }
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didDiscoverCharacteristicsFor service: CBService,
    error: Error?
  ) {
    guard peripheral === self.peripheral else { return }
    if let error = error {
      failConnect(reason: "DISCOVER_CHAR_FAIL: \(error.localizedDescription)")
      return
    }
    for ch in service.characteristics ?? [] {
      // 与 Android 对齐：统一用小写短 UUID 作键，write/subscribe 都按小写查找；
      // 大小写不一致会导致通知订阅静默失败、写通道总走回退。
      chars[BleCentral.shortUuid(ch.uuid).lowercased()] = ch
    }
    pendingCharServices.remove(service.uuid.uuidString)
    if pendingCharServices.isEmpty {
      completeDiscovery(peripheral)
    }
  }

  /// 全部服务的特征都发现完后：读 MTU、选写通道、订阅通知、上报 connected
  private func completeDiscovery(_ peripheral: CBPeripheral) {
    guard !connected, peripheral === self.peripheral else { return }
    // iOS 不提供 MTU 协商 API；此时 ATT 协商已完成，用单次写长度 + 3 字节 ATT 头近似
    let maxWrite = max(
      peripheral.maximumWriteValueLength(for: .withoutResponse),
      peripheral.maximumWriteValueLength(for: .withResponse)
    )
    mtu = maxWrite + 3
    pickWriteChar()
    subscribeNotifyTargets(peripheral)
    connected = true
    connectTimer?.cancel()
    connectTimer = nil
    emit([
      "type": "connected",
      "mtu": mtu,
      "name": peripheral.name ?? "",
      "chars": subscribedChars,
      "writeChar": writeChar,
      "writeFallback": writeFallback,
    ])
  }

  /// 选择下行写通道：FF21 → FF01 → 任意可写特征（与 Android 端一致）
  private func pickWriteChar() {
    let writable = chars.keys.filter { key in
      guard let ch = chars[key] else { return false }
      return ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse)
    }.sorted()
    let picked = BleCentral.writeCandidates.first { writable.contains($0) } ?? writable.first
    writeChar = picked ?? BleCentral.writeCandidates[0]
    writeFallback = picked != nil && picked != BleCentral.writeCandidates[0]
  }

  /// 订阅通知特征；逐个上报 subscribed 事件（与 Android 端事件结构一致）
  private func subscribeNotifyTargets(_ peripheral: CBPeripheral) {
    subscribedChars.removeAll()
    var targets: [String] = []
    var seen = Set<String>()
    for svc in knownServices {
      let inTarget = BleCentral.targetServiceShorts.contains(BleCentral.shortUuid(svc.uuid).lowercased())
      for ch in svc.characteristics ?? [] {
        guard ch.properties.contains(.notify) || ch.properties.contains(.indicate) else { continue }
        let short = BleCentral.shortUuid(ch.uuid).lowercased()
        if inTarget || BleCentral.notifyTargets.contains(short) {
          if seen.insert(short).inserted { targets.append(short) }
        }
      }
    }
    if targets.isEmpty {
      emit([
        "type": "subscribed",
        "char": "",
        "ok": false,
        "chars": [String](),
        "failed": ["设备没有任何可通知/可指示特征"],
      ])
      return
    }
    for t in targets {
      guard let ch = chars[t] else { continue }
      peripheral.setNotifyValue(true, for: ch)
      subscribedChars.append(t)
      emit([
        "type": "subscribed",
        "char": t,
        "ok": true,
        "chars": subscribedChars,
        "failed": [String](),
      ])
    }
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didUpdateNotificationStateFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard peripheral === self.peripheral, let error = error else { return }
    let short = BleCentral.shortUuid(characteristic.uuid).lowercased()
    subscribedChars.removeAll { $0 == short }
    emit([
      "type": "subscribed",
      "char": short,
      "ok": false,
      "chars": subscribedChars,
      "failed": ["\(short)(\(error.localizedDescription))"],
    ])
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didUpdateValueFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard peripheral === self.peripheral else { return }
    guard let data = characteristic.value, !data.isEmpty else { return }
    emit([
      "type": "notify",
      "char": BleCentral.shortUuid(characteristic.uuid).lowercased(),
      "hex": BleCentral.hexString(data),
    ])
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didWriteValueFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    if let error = error {
      emitError(error.localizedDescription)
    }
  }

  /* ---------------- 写入 ---------------- */

  func currentMtu() -> Int { mtu }
  func currentSubscribed() -> [String] { subscribedChars }
  func currentWriteChar() -> String { writeChar }

  func deviceName(for identifier: String) -> String {
    guard let uuid = UUID(uuidString: identifier) else { return "" }
    if peripheral?.identifier == uuid {
      return peripheral?.name ?? ""
    }
    return discovered[uuid]?.name ?? ""
  }

  func write(charShort: String, hex: String) -> [String: Any] {
    guard connected, let peripheral = peripheral else {
      return ["ok": false, "reason": "NOT_CONNECTED"]
    }
    let key = charShort.lowercased().replacingOccurrences(of: "0x", with: "")
    // 请求的通道不存在时，用本次连接协商出的写通道兜底（FF21 → FF01）
    let useKey = chars[key] != nil ? key : writeChar
    guard let ch = chars[useKey] else { return ["ok": false, "reason": "CHAR_MISSING"] }
    guard let data = BleCentral.bytes(hex: hex), !data.isEmpty else {
      return ["ok": false, "reason": "BAD_HEX"]
    }
    // 与 Android 对齐：支持带响应写（.write）时优先带响应，仅支持无响应写时才用 .withoutResponse
    // （对只声明了 WRITE 的特征发无响应写会被外设忽略）
    let withoutResponse = !ch.properties.contains(.write) &&
      ch.properties.contains(.writeWithoutResponse)
    let limit = peripheral.maximumWriteValueLength(for: withoutResponse ? .withoutResponse : .withResponse)
    if limit + 3 > mtu { mtu = limit + 3 }
    if data.count > limit { return ["ok": false, "reason": "TOO_LONG"] }
    peripheral.writeValue(data, for: ch, type: withoutResponse ? .withoutResponse : .withResponse)
    return ["ok": true, "char": useKey]
  }

  func disconnect() {
    manualClose = true
    connected = false
    closePeripheral()
    emit(["type": "disconnected", "reason": "manual"])
  }

  private func closePeripheral() {
    connectTimer?.cancel()
    connectTimer = nil
    pendingCharServices.removeAll()
    knownServices = []
    subscribedChars.removeAll()
    if let p = peripheral {
      p.delegate = nil
      central.cancelPeripheralConnection(p)
    }
    peripheral = nil
    chars.removeAll()
  }

  /* ---------------- 工具 ---------------- */

  static func shortUuid(_ uuid: CBUUID) -> String {
    let s = uuid.uuidString.uppercased()
    if s.count == 4 { return s }
    if s.hasPrefix("0000") && s.hasSuffix("-0000-1000-8000-00805F9B34FB") {
      return String(s.dropFirst(4).prefix(4))
    }
    return s
  }

  static func hexString(_ data: Data) -> String {
    var out = String()
    out.reserveCapacity(data.count * 2)
    for b in data {
      out += String(format: "%02X", b)
    }
    return out
  }

  static func bytes(hex: String) -> Data? {
    let clean = hex.filter { $0.isHexDigit }
    if clean.isEmpty || clean.count % 2 != 0 { return nil }
    var data = Data(capacity: clean.count / 2)
    var idx = clean.startIndex
    while idx < clean.endIndex {
      let next = clean.index(idx, offsetBy: 2)
      guard let v = UInt8(clean[idx..<next], radix: 16) else { return nil }
      data.append(v)
      idx = next
    }
    return data
  }
}

/* ============================== 原生能力（文件/分享/设置） ============================== */

enum NativeOps {
  static func permMap(central: BleCentral) -> [String: Any] {
    central.permMap()
  }

  static func requestPermissions(central: BleCentral, result: @escaping FlutterResult) {
    central.requestPermissions(result: result)
  }

  /* ---------------- 文件选择（OTA 升级包） ---------------- */

  private static var pendingPick: FlutterResult?

  static func pickFile(result: @escaping FlutterResult) {
    if pendingPick != nil {
      result(FlutterError(code: "BUSY", message: "已有文件选择进行中", details: nil))
      return
    }
    guard let root = topViewController() else {
      result(FlutterError(code: "NO_VC", message: "无法获取界面", details: nil))
      return
    }
    pendingPick = result

    // 部署目标为 iOS 15.0，直接使用 UTType 选择器（.data 涵盖 .fot/.bin 等任意文件）
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
    picker.delegate = PickerDelegate.shared
    picker.allowsMultipleSelection = false
    root.present(picker, animated: true)
  }

  static func finishPick(cancelled: Bool, url: URL?, error: String?) {
    guard let result = pendingPick else { return }
    pendingPick = nil
    if cancelled {
      result(["cancelled": true])
      return
    }
    if let error = error {
      result(FlutterError(code: "PICK_FAIL", message: error, details: nil))
      return
    }
    guard let url = url else {
      result(["cancelled": true])
      return
    }
    // asCopy/import 模式文件已拷入沙盒，可直接读取
    var size = 0
    if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
       let bytes = attrs[.size] as? Int {
      size = bytes
    }
    result([
      "cancelled": false,
      "uri": url.path,
      "name": url.lastPathComponent,
      "size": size,
    ])
  }

  static func readFileBytes(path: String, result: @escaping FlutterResult) {
    let url = URL(fileURLWithPath: path)
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      let data = try Data(contentsOf: url)
      result(FlutterStandardTypedData(bytes: data))
    } catch {
      result(FlutterError(code: "READ_FAIL", message: "无法读取文件：\(error.localizedDescription)", details: nil))
    }
  }

  /* ---------------- 保存文件（日志导出，落沙盒 Documents，可在"文件"App 查看） ---------------- */

  static func saveFile(name: String, data: Data, result: @escaping FlutterResult) {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
      result(FlutterError(code: "SAVE_FAIL", message: "找不到文档目录", details: nil))
      return
    }
    let safeName = name.replacingOccurrences(of: "/", with: "_")
    let url = docs.appendingPathComponent(safeName)
    do {
      try data.write(to: url, options: .atomic)
      let appName = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
        ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
        ?? "HowRide"
      result("文件 App > 我的 iPhone > \(appName) > \(safeName)")
    } catch {
      result(FlutterError(code: "SAVE_FAIL", message: "保存失败：\(error.localizedDescription)", details: nil))
    }
  }

  /* ---------------- 分享 ---------------- */

  static func shareText(_ text: String) {
    guard let root = topViewController() else { return }
    let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
    if let pop = vc.popoverPresentationController {
      pop.sourceView = root.view
      pop.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.midY, width: 0, height: 0)
    }
    root.present(vc, animated: true)
  }

  /// 分享真实文件（TXT / CSV）：先写临时目录，再用 UIActivityViewController 分享 URL。
  /// 分享到「文件 / 邮件 / 微信」拿到的是文件本身，而不是一段文本。
  static func shareFile(name: String, data: Data) -> Bool {
    guard let root = topViewController() else { return false }
    let safeName = name.replacingOccurrences(of: "/", with: "_")
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("share", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let url = dir.appendingPathComponent(safeName)
      try data.write(to: url, options: .atomic)
      let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
      if let pop = vc.popoverPresentationController {
        pop.sourceView = root.view
        pop.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.midY, width: 0, height: 0)
      }
      root.present(vc, animated: true)
      return true
    } catch {
      return false
    }
  }

  static func openSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    // 直接打开本应用的系统设置页（iOS 没有公开的蓝牙设置直达链接）
    UIApplication.shared.open(url, options: [:], completionHandler: nil)
  }

  static func platformInfo() -> String {
    var systemInfo = utsname()
    uname(&systemInfo)
    let machine = withUnsafePointer(to: &systemInfo.machine) {
      $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
    }
    return "iOS \(UIDevice.current.systemVersion) · \(machine)"
  }

  static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
      ?? scene?.windows.first?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }
}

/// 文档选择回调
final class PickerDelegate: NSObject, UIDocumentPickerDelegate {
  static let shared = PickerDelegate()

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    NativeOps.finishPick(cancelled: false, url: urls.first, error: nil)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    NativeOps.finishPick(cancelled: true, url: nil, error: nil)
  }
}
