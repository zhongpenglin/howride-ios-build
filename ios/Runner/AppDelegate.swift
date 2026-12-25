import CoreBluetooth
import Flutter
import UIKit
import UniformTypeIdentifiers

/// iOS 原生桥：CoreBluetooth（真实 BLE）+ 文件/分享/系统设置/常亮。
///
/// 通道协议与 Android 端完全一致：
/// - `bike_app/ble`        MethodChannel：permStatus / requestPermissions / startScan / stopScan /
///                            bondedDevices / connect / disconnect / mtu / deviceName / subscribed /
///                            writeChar / write
/// - `bike_app/ble_events` EventChannel ：scanResult / scanStopped / bluetoothOff / connected /
///                            connectTimeout / connectError / disconnected / notify / rssi / subscribed
/// - `bike_app/native`     MethodChannel：permStatus / requestPermissions / pickFile / readFileBytes /
///                            saveFile / shareText / shareFile / openAppSettings / openBluetoothSettings /
///                            keepScreenOn / platformInfo / prefsGet / prefsSet / toast
///
/// 说明：iOS 不暴露蓝牙 MAC 地址，设备标识统一使用 `CBPeripheral.identifier`（UUID 字符串），
/// Flutter 侧把它当作 mac 字段使用；同一设备在同一台手机上该 UUID 稳定。
/// iOS 无系统配对列表 API：`bondedDevices` 用「App 历史连接记录 + CoreBluetooth 系统缓存」近似，
/// 并把系统当前仍连接的 BLE 外设（retrieveConnectedPeripherals）一并列出/并入扫描结果，
/// 供「系统已配对设备」列表、设备列表与自动连接复用。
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
      case "bondedDevices":
        // iOS 无系统配对列表 API：用历史连接记录 + 系统缓存近似（见 BleCentral.bondedDevices）
        result(central.bondedDevices())
      case "write":
        let args = call.arguments as? [String: Any]
        let char = args?["char"] as? String ?? "ff21"
        let hex = args?["hex"] as? String ?? ""
        // 异步队列：等写完成回调后再返回结果（与 Android 端一致，避免并发写丢帧）
        central.write(charShort: char, hex: hex, result: result)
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
      case "appendPrivateFile":
        let args = call.arguments as? [String: Any]
        let name = args?["name"] as? String ?? ""
        let text = args?["text"] as? String ?? ""
        let maxLines = args?["maxLines"] as? Int ?? 0
        result(NativeOps.appendPrivateFile(name: name, text: text, maxLines: maxLines))
      case "readPrivateFile":
        let args = call.arguments as? [String: Any]
        let name = args?["name"] as? String ?? ""
        result(NativeOps.readPrivateFile(name: name))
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
  /// 是否已对当前外设发起 discoverServices（避免 didConnect 与已连接外设兜底路径重复发起）
  private var discoveryStarted = false
  /// 本次连接实际使用的下行写通道（FF21 优先，缺失时回退 FF01）
  private var writeChar = "ff21"
  private var writeFallback = false
  private var manualClose = false
  private var scanTimer: DispatchWorkItem?
  private var connectTimer: DispatchWorkItem?
  private var pendingPermResults: [FlutterResult] = []

  /// 写队列：CoreBluetooth 同一时刻只允许一个未完成写，这里把心跳/升级数据块串行化
  /// （与 Android BleManager 的写队列语义一致）
  private struct WriteTask {
    let ch: CBCharacteristic
    let data: Data
    let withoutResponse: Bool
    let key: String
    let result: FlutterResult
  }
  private var writeQueue: [WriteTask] = []
  private var writing = false
  private var writeGeneration = 0
  private var writeTimer: DispatchWorkItem?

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

  /* ---------------- 权限与状态 ---------------- */

  /// CBCentralManagerDelegate 的必选方法（缺失会导致 Swift 编译不通过）
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    resolvePendingPermissions(state: central.state)
  }

  private func resolvePendingPermissions(state: CBManagerState) {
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

  /* ---------------- 系统已配对 / 历史设备 ---------------- */

  /// 读取"系统已配对设备"（返回结构与 Android bondedDevices 一致：mac / name / type）。
  ///
  /// iOS 没有查询系统配对列表的 API：这里用「App 历史连接记录 + CoreBluetooth 系统缓存」近似——
  /// 从 UserDefaults 读取 Dart 侧持久化的 history（mac 即 CBPeripheral.identifier），
  /// 再经 retrievePeripherals(withIdentifiers:) 取系统仍认识的外设；
  /// 另外把系统当前仍连接的 BLE 外设（如被系统设置/其他 App 占着连接）也列出来，
  /// 供「系统已配对设备」列表与「启动/回前台自动连接」复用。
  func bondedDevices() -> [[String: Any]] {
    guard CBManager.authorization == .allowedAlways else { return [] }
    var out: [[String: Any]] = []
    var seen = Set<String>()
    if let raw = UserDefaults.standard.string(forKey: "history"),
      let data = raw.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data),
      let list = obj as? [[String: Any]]
    {
      var ids: [UUID] = []
      var nameByMac: [String: String] = [:]
      for item in list {
        guard let mac = item["mac"] as? String, let uuid = UUID(uuidString: mac) else { continue }
        if nameByMac[mac.uppercased()] == nil {
          ids.append(uuid)
          nameByMac[mac.uppercased()] = (item["name"] as? String) ?? ""
        }
      }
      if !ids.isEmpty {
        for p in central.retrievePeripherals(withIdentifiers: ids) {
          let mac = p.identifier.uuidString
          let cached = nameByMac[mac.uppercased()] ?? ""
          var name = cached
          if let n = p.name, !n.isEmpty {
            name = n
          }
          seen.insert(mac.uppercased())
          out.append([
            "mac": mac,
            "name": name,
            "type": 2, // 2 = BLE（与 Android BluetoothDevice.DEVICE_TYPE_LE 对应）
          ])
        }
      }
    }
    // 系统当前仍保持连接的 BLE 外设（即使不在本 App 历史中，也列出以便直接接管连接）
    for p in connectedPeripherals() {
      let mac = p.identifier.uuidString
      if !seen.insert(mac.uppercased()).inserted { continue }
      var name = "已连接设备"
      if let n = p.name, !n.isEmpty {
        name = n
      }
      out.append([
        "mac": mac,
        "name": name,
        "type": 2,
      ])
    }
    return out
  }

  /// 系统当前仍保持连接的 BLE 外设（被系统设置或其他 App 连接的外设通常不再广播，扫描发现不了）
  private func connectedPeripherals() -> [CBPeripheral] {
    let services = BleCentral.targetServiceShorts.map { CBUUID(string: $0.uppercased()) }
    return central.retrieveConnectedPeripherals(withServices: services)
  }

  /// 把系统当前已连接的 BLE 外设并入扫描结果：
  /// 被连接的 BLE 外设一般停止广播，scanForPeripherals 扫不到，
  /// 这里用 retrieveConnectedPeripherals 兜底上报，用户仍可在列表中看到并接管连接。
  /// 不写入 lastRssi/lastHadName：若之后又收到它的广播包，didDiscover 仍会正常更新。
  private func emitConnectedPeripherals() {
    for p in connectedPeripherals() {
      let id = p.identifier
      discovered[id] = p
      var name = "已连接设备"
      if let n = p.name, !n.isEmpty {
        name = n
      }
      emit([
        "type": "scanResult",
        "mac": id.uuidString,
        "name": name,
        "rssi": -60,
        "model": NSNull(),
        "state": NSNull(),
        "battery": NSNull(),
        "hasAdv": false,
      ])
    }
  }

  /* ---------------- 扫描 ---------------- */

  func startScan(durationSec: Int) {
    // 与 Android 对齐：先判蓝牙开关，再判权限（未授权时系统不给出开关状态，按权限问题上报）
    let st = central.state
    if st == .poweredOff || st == .unsupported || st == .resetting {
      emit(["type": "bluetoothOff"])
      return
    }
    if CBManager.authorization != .allowedAlways {
      emit(["type": "scanStopped", "reason": "NO_PERMISSION"])
      return
    }
    guard st == .poweredOn else {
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
    // 已被系统/其他 App 连着的 BLE 外设不再广播，扫描发现不了：并入系统当前连接的外设兜底
    emitConnectedPeripherals()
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
    // 与 Android 对齐：先判蓝牙开关，再判权限（未授权时系统不给出开关状态，按权限问题上报）
    let st = central.state
    if st == .poweredOff || st == .unsupported || st == .resetting {
      emit(["type": "bluetoothOff"])
      return
    }
    if CBManager.authorization != .allowedAlways {
      emit(["type": "connectError", "reason": "NO_PERMISSION"])
      return
    }
    guard st == .poweredOn else {
      emit(["type": "bluetoothOff"])
      return
    }
    guard let uuid = UUID(uuidString: identifier) else {
      emit(["type": "connectError", "reason": "BAD_ID"])
      return
    }
    guard let target = discovered[uuid]
      ?? central.retrievePeripherals(withIdentifiers: [uuid]).first
      ?? connectedPeripherals().first(where: { $0.identifier == uuid })
    else {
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
    discoveryStarted = false
    chars.removeAll()
    knownServices = []
    pendingCharServices.removeAll()
    subscribedChars.removeAll()
    writeChar = BleCentral.writeCandidates[0]
    writeFallback = false
    mtu = 23
    manualClose = false
    // 旧连接上挂起的写立即以 NOT_CONNECTED 结束（与 Android connect 里的 closeGatt 对齐）
    drainWrites(reason: "NOT_CONNECTED")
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

    // 系统设置或其他 App 已保持连接的外设（retrieveConnectedPeripherals 拿到）：
    // 部分 iOS 版本上 connect 不再回调 didConnect，加 1.5s 兜底直接开始发现服务
    if target.state == .connected {
      let fallback = DispatchWorkItem { [weak self, weak target] in
        guard let self = self, let t = target, self.peripheral === t, !self.discoveryStarted else {
          return
        }
        self.beginDiscovery(t)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(1500), execute: fallback)
    }
    central.connect(target, options: nil)
  }

  /// 开始发现服务（didConnect 与"系统已连接外设"的兜底路径共用，避免重复发起）
  private func beginDiscovery(_ peripheral: CBPeripheral) {
    guard !discoveryStarted, peripheral === self.peripheral else { return }
    discoveryStarted = true
    // 遍历全部服务（不限制 0xFF00）：特征按短 UUID 索引，ff01/ff02 等目标特征不依赖服务归属
    peripheral.discoverServices(nil)
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard peripheral === self.peripheral else {
      central.cancelPeripheralConnection(peripheral)
      return
    }
    beginDiscovery(peripheral)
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
    discoveryStarted = false
    chars.removeAll()
    knownServices = []
    pendingCharServices.removeAll()
    subscribedChars.removeAll()
    peripheral.delegate = nil
    self.peripheral = nil
    connectTimer?.cancel()
    connectTimer = nil
    // 断开后挂起的写永远等不到完成回调，立即以 NOT_CONNECTED 结束（与 Android closeGatt 对齐）
    drainWrites(reason: "NOT_CONNECTED")
    if was {
      emit(["type": "disconnected", "reason": manualClose ? "manual" : "lost"])
    } else if !manualClose {
      // 连接尚未建立就断开：统一按 connectError 上报（与 Android 对齐）
      emit(["type": "connectError", "reason": "CONNECT_FAIL"])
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
    if error != nil {
      failConnect(reason: "DISCOVER_FAIL")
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
    // 连接建立后读取一次真实 RSSI（与 Android readRemoteRssi 对齐）
    peripheral.readRSSI()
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

  /// 订阅通知特征；逐个上报 subscribed 事件（与 Android 端事件结构一致）。
  /// 优先订阅目标服务（FF00/FF12/FF20）内的可通知特征或短 UUID 为 ff02/ff06/ff07/ff14/ff22 的特征；
  /// 没有则退化为"所有可通知/可指示特征"（与 Android fallback 对齐）。
  private func subscribeNotifyTargets(_ peripheral: CBPeripheral) {
    subscribedChars.removeAll()
    var preferred: [String] = []
    var fallback: [String] = []
    for svc in knownServices {
      let inTarget = BleCentral.targetServiceShorts.contains(BleCentral.shortUuid(svc.uuid).lowercased())
      for ch in svc.characteristics ?? [] {
        guard ch.properties.contains(.notify) || ch.properties.contains(.indicate) else { continue }
        let short = BleCentral.shortUuid(ch.uuid).lowercased()
        if inTarget || BleCentral.notifyTargets.contains(short) {
          preferred.append(short)
        } else {
          fallback.append(short)
        }
      }
    }
    let source = preferred.isEmpty ? fallback : preferred
    var targets: [String] = []
    var seen = Set<String>()
    for t in source where seen.insert(t).inserted {
      targets.append(t)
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
    var failed: [String] = []
    for t in targets {
      guard let ch = chars[t] else {
        failed.append("\(t)(未找到特征)")
        emit([
          "type": "subscribed",
          "char": t,
          "ok": false,
          "chars": subscribedChars,
          "failed": failed,
        ])
        continue
      }
      peripheral.setNotifyValue(true, for: ch)
      subscribedChars.append(t)
      emit([
        "type": "subscribed",
        "char": t,
        "ok": true,
        "chars": subscribedChars,
        "failed": failed,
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
    guard peripheral === self.peripheral else { return }
    if let error = error {
      NSLog("[MeterDebug] 写入失败：\(error.localizedDescription)")
    }
    // 写完成回调：推进写队列（与 Android onCharacteristicWrite 对齐）
    finishHead(ok: error == nil)
  }

  func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
    guard peripheral === self.peripheral else { return }
    if error == nil {
      emit(["type": "rssi", "rssi": RSSI.intValue])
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

  /// 写入一帧（完成后经 MethodChannel 返回结果）。
  ///
  /// 与 Android 对齐：写操作统一入队、串行发送，等 didWriteValueFor 写完成后再发下一帧，
  /// 2 秒写超时清空队列（回调 WRITE_TIMEOUT），避免心跳与升级数据块并发写互相干扰。
  /// 无响应写（.withoutResponse）系统不会回调完成，写入后即视为完成并推进队列。
  func write(charShort: String, hex: String, result: @escaping FlutterResult) {
    guard connected, let peripheral = peripheral else {
      result(["ok": false, "reason": "NOT_CONNECTED"])
      return
    }
    let raw = charShort.lowercased()
    let key = raw.hasPrefix("0x") ? String(raw.dropFirst(2)) : raw
    // 请求的通道不存在时，用本次连接协商出的写通道兜底（FF21 → FF01 → 任意可写）
    let useKey = chars[key] != nil ? key : writeChar
    guard let ch = chars[useKey] else {
      result(["ok": false, "reason": "CHAR_MISSING"])
      return
    }
    guard let data = BleCentral.bytes(hex: hex), !data.isEmpty else {
      result(["ok": false, "reason": "BAD_HEX"])
      return
    }
    // 与 Android 对齐：支持带响应写（.write）时优先带响应，仅支持无响应写时才用 .withoutResponse
    // （对只声明了 WRITE 的特征发无响应写会被外设忽略）
    let withoutResponse = !ch.properties.contains(.write) &&
      ch.properties.contains(.writeWithoutResponse)
    let limit = peripheral.maximumWriteValueLength(for: withoutResponse ? .withoutResponse : .withResponse)
    if limit + 3 > mtu { mtu = limit + 3 }
    if data.count > limit {
      result(["ok": false, "reason": "TOO_LONG"])
      return
    }
    writeQueue.append(
      WriteTask(ch: ch, data: data, withoutResponse: withoutResponse, key: useKey, result: result))
    pumpWrite()
  }

  private func pumpWrite() {
    guard !writing else { return }
    guard connected, let peripheral = peripheral else {
      drainWrites(reason: "NOT_CONNECTED")
      return
    }
    guard !writeQueue.isEmpty else { return }
    writing = true
    let task = writeQueue[0]
    peripheral.writeValue(task.data, for: task.ch, type: task.withoutResponse ? .withoutResponse : .withResponse)
    if task.withoutResponse {
      // 无响应写没有完成回调：直接视为完成，继续下一帧
      finishHead(ok: true)
      return
    }
    let gen = writeGeneration
    let work = DispatchWorkItem { [weak self] in
      guard let self = self else { return }
      if self.writing && self.writeGeneration == gen {
        // 写完成回调一直没来：清空队列让上层重试（避免回调错配到下一帧）
        self.drainWrites(reason: "WRITE_TIMEOUT")
      }
    }
    writeTimer = work
    DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2), execute: work)
  }

  private func finishHead(ok: Bool, reason: String? = nil) {
    guard writing else { return }
    writing = false
    writeGeneration += 1
    writeTimer?.cancel()
    writeTimer = nil
    guard !writeQueue.isEmpty else { return }
    let task = writeQueue.removeFirst()
    if ok {
      task.result(["ok": true, "char": task.key])
    } else {
      task.result(["ok": false, "reason": reason ?? "WRITE_FAIL"])
    }
    DispatchQueue.main.async { [weak self] in self?.pumpWrite() }
  }

  private func drainWrites(reason: String) {
    writing = false
    writeGeneration += 1
    writeTimer?.cancel()
    writeTimer = nil
    let pending = writeQueue
    writeQueue.removeAll()
    for t in pending {
      t.result(["ok": false, "reason": reason])
    }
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
    discoveryStarted = false
    pendingCharServices.removeAll()
    knownServices = []
    subscribedChars.removeAll()
    if let p = peripheral {
      p.delegate = nil
      central.cancelPeripheralConnection(p)
    }
    peripheral = nil
    chars.removeAll()
    writeChar = BleCentral.writeCandidates[0]
    writeFallback = false
    drainWrites(reason: "NOT_CONNECTED")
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

    // 部署目标为 iOS 15.0，直接使用 UTType 选择器（.data 涵盖 .fot 等任意文件）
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
        ?? "Ride Manager"
      result("文件 App > 我的 iPhone > \(appName) > \(safeName)")
    } catch {
      result(FlutterError(code: "SAVE_FAIL", message: "保存失败：\(error.localizedDescription)", details: nil))
    }
  }

  /* ---------------- 应用私有文件（持续记录终端日志 mcudebug.ini 等） ---------------- */

  private static func privateFileURL(name: String) -> URL? {
    guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    else { return nil }
    let safeName = name.replacingOccurrences(of: "/", with: "_")
    return dir.appendingPathComponent(safeName)
  }

  /// 追加写入应用私有文件（不存在时新建）；maxLines > 0 时限制总行数，
  /// 超过后丢弃最前面的行，只保留最近 maxLines 行。
  static func appendPrivateFile(name: String, text: String, maxLines: Int = 0) -> Bool {
    guard let url = privateFileURL(name: name) else { return false }
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      if maxLines > 0 {
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        var lines = (old + text).components(separatedBy: "\n")
        // 每条日志以 \n 结尾，components 末尾多出的空串不算一行
        if lines.last?.isEmpty == true { lines.removeLast() }
        if lines.count > maxLines {
          let kept = lines.suffix(maxLines).joined(separator: "\n") + "\n"
          try kept.write(to: url, atomically: true, encoding: .utf8)
          return true
        }
      }
      if FileManager.default.fileExists(atPath: url.path) {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        if let data = text.data(using: .utf8) {
          try handle.write(contentsOf: data)
        }
      } else {
        try text.write(to: url, atomically: true, encoding: .utf8)
      }
      return true
    } catch {
      return false
    }
  }

  static func readPrivateFile(name: String) -> String? {
    guard let url = privateFileURL(name: name) else { return nil }
    return try? String(contentsOf: url, encoding: .utf8)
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
