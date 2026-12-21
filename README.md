# HowRide（Flutter 双端）

两轮车仪表蓝牙调试工具的 Android / iOS 客户端（应用显示名 **HowRide**），实现《仪表APP调试工具 BLE 通讯协议 V1.4》的扫描连接、数据解析、按键控制、车辆设置（含终端读取同步）、故障诊断、固件升级与工厂模式能力；并兼容 V1.5 上行 0x07「车辆基础信息上报」（主页电量 / 速度 / 电压 / 总里程 / 小计里程实时刷新）及 0xE1–0xE4 升级流程。

- 包名：Android `com.haoke.bike_app` / iOS `com.haoke.bikeApp`
- 版本：`1.0.6+23`（应用内显示 `V1.0.6`）
- 依赖：**零第三方插件**（蓝牙 / 文件 / 偏好 / 系统设置均走原生通道）

## 快速开始

```bash
flutter pub get
flutter analyze        # 应输出 No issues found!
flutter test           # 153 项单测，应输出 All tests passed!
flutter build apk --debug
```

Windows 下若命令找不到 Flutter，可用 `E:\flutter-sdk\bin\flutter.bat`，并先设置 `ANDROID_HOME`、`JAVA_HOME`（JDK 17）。
Android 一键构建：`bash build_android.sh`；iOS 见 [docs/BUILD_IOS.md](docs/BUILD_IOS.md)。

> **构建前必看两条**
>
> 1. `FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn` —— 引擎 AAR 走官方源国内只有 ~88 KB/s，会长时间卡在 `Running Gradle task 'assembleDebug'` 且无输出；镜像实测 12 MB/s。`build_android.sh` 已默认设置。
> 2. 工程路径不要含中文 —— 中文路径下 `flutter build apk --release` 会报 `Unable to read file …app.dill`（AOT 的 `gen_snapshot` 读不了非 ASCII 路径），debug 包不受影响。放到 `E:\work\bike_app` 这类路径即可。

本工程已在 Flutter 3.50.0 / Dart 3.14.0 / JDK 17.0.21 / AGP 9.3.1 下实测：`analyze` 0 问题、153 项单测全通过、debug 与 release（含按 ABI 拆分）均构建成功。

## 目录导航

| 目录 | 内容 |
| --- | --- |
| `lib/core/protocol/` | 帧编解码（`frame.dart`）、命令表与协议差异开关（`commands.dart`）、构造器（`builders.dart`）、上行解析（`parsers.dart`） |
| `lib/core/service/` | `link_controller.dart`（链路/握手/心跳/重传）、`ota_service.dart`（升级四阶段）、`app_controller.dart`（页面唯一状态源） |
| `lib/core/model/` | 设备（含 `hasName` 过滤依据）、链路状态、实时数据、18 项参数与配置 TXT 编解码（`param_def.dart`）、E01–E10 故障知识库、升级包 |
| `lib/core/vehicle/` | 车身协议解析器（锂电 2 号 / KM5S / 一线通公有·私有）+ 自动识别 |
| `lib/core/i18n/` | 轻量多语言词表：中文原文作 key，16 种语言，四级回退 |
| `lib/core/util/` | CRC32（IEEE 802.3）、MD5（RFC 1321） |
| `lib/platform/` | BLE 平台抽象（条件导出）与原生能力桥 |
| `lib/sim/` | 内置模拟终端：演示模式下真实解析下行帧并回包 |
| `lib/ui/` | 8 个页面 + 日志面板 `log_panel.dart`（嵌入工厂模式）+ 入口密码 `password_gate.dart` + 扫描雷达动效 + 主题令牌 + 通用组件 |
| `android/…/com/haoke/bike_app/` | `MainActivity.kt`（通道）、`BleManager.kt`（GATT）、`FileOps.kt`（文件） |
| `ios/Runner/AppDelegate.swift` | iOS 通道与 CoreBluetooth 实现 |
| `test/` | 协议（含 V1.4 命令码、0x06 同步与 V1.5 0x07 车辆基础信息）、校验、模型、演示链路、扫描状态机与设备过滤、日志导出/分享、配置 TXT 往返、车辆页同步、主界面一页显示/密码/关于、多语言词表、升级 0xE1–0xE4 端到端（11 个文件 / 153 项） |

## 设计要点

1. **单一状态源**：页面只依赖 `AppController`（`ChangeNotifier`），通过 `AppScope.of(context)` 订阅，不直接触碰蓝牙。
2. **协议差异集中化**：命令码与数据域（故障码请求/清除、车辆设置、请求命令）收敛到 `ProtocolConfig`，改一处即可适配不同固件；V1.4 已把 0x04/0x05/0x06 的归属写清，默认值与协议正文一致。
3. **不伪造结果**：未连接时按键返回失败原因；演示模式在界面明确标注「演示」；升级包签名项无定义时标 `skip` 而不是 `pass`。
4. **可诊断**：帧列表 / 原始收包 / 日志三级可查，手动发送逐项说明「哪一步不合法」；日志可导出 TXT 并直接分享（微信 / 邮件 / 隔空投送）。
5. **多语言即时生效**：界面写 `T('系统设置')`，`AppController.lang` 切换后同步全局 `currentLangCode` 并 `notifyListeners()`，整棵树重建即完成切换；`test/i18n_test.dart` 扫描全部 `T('…')` 保证不漏词。
6. **高风险入口加闸**：工厂模式可直接收发原始帧、改协议参数，V2.0 起进入前需输入密码 `1206`（`lib/ui/password_gate.dart`，仅防误触，非安全边界）。
7. **图标与名称**：`HowRide` + 白底橙色摩托车标（取自 `参考UI图/APK图标.png`）；Android 自适应图标背景改为 `#FFFFFF`、前景做白底透明化（单色主题不会变成实心方块），iOS AppIcon 全尺寸齐备。
8. **配置可搬运**：车辆设置把 18 项参数导出为「人可读 + 机可解析」的 TXT（`#` 前给程序读、`#` 后给人看，换语言不影响解析），导入后完整恢复并立即逐项下发（协议 V1.5 3.2.1.5 一帧一项）。
9. **列表不掺噪**：扫描只显示广播带名称的设备，无名外设计入「已屏蔽 N 台」提示；结果判定用 `namedDeviceCount` 而不是过滤后的列表，避免边扫边搜被误判成没扫到。
10. **进页面即同步**：进入车辆设置页自动下发 0x06 请求命令（`Data0=2`）读取终端设置，终端一帧一项回传后回填界面并以回传值为基线，因此不会误标「已修改」；正在编辑的项不被覆盖。
11. **一页显示**：主界面把车身图高度改成「剩余空间」，其余留白与字号收紧，360×640 逻辑像素下六项功能与页尾版本号都在首屏内（`test/home_page_test.dart` 断言 `maxScrollExtent == 0`）。
12. **0x07 基础信息接入**：终端上行 0x07（V1.5，实机帧首字节为 SEQ，后 21 字节 Data0~Data20）直接刷新主页电量 / 速度 / 总里程 / 小计里程 / 电压；电流不在 0x07 内，保持 `--` 或沿用 0x02 车身协议值；英里单位自动换算为公制。
13. **心跳 1 s**：握手成功后 0x02 心跳每 1 秒下发一次（原为 2 秒），次数仍从 0 开始递增。
14. **升级 0xE1–0xE4 对齐 V1.5**：APP 0xE3 数据块回显 MCU 0xE2 索块请求的 SEQ；传输循环按已完成块集合推进（多块包完整下发，重传不重复计数）；结果回执在 0xE4 发出前就开始监听避免竞态；中止/超时/异常在尚未发 0xE4 时补发 0xE4(1) 异常退出；成功握手后回写终端版本；MTU < 142 时提前给出明确报错。
15. **升级包格式与型号识别**：包格式校验仅支持 `.fot`（`.bin` / `.hex` 会判包格式失败）；`.fot` 必须是 POT 容器（文件头 `50 4F 54 00`，偏移 4 的小端长度 = 文件大小 - 8），仅改扩展名的普通文件会被拦截；文本判定识别 UTF-8 中文，中文日志改名 `.fot` 也会被判为文本失败；设备型号优先从广播名提取含字母+数字且非纯十六进制的片段（如 `KM5S-EU-01` → `KM5S`），`IOT_4142CF5981FD` 这类十六进制设备 ID 不再被误判为型号；广播名不含型号时按厂家确认的升级包名前缀校验——文件名前 6 个字符为 `AB202X` 即可（如 `AB202X.fot`、`AB202X_35L2_v1.02.fot`，不区分大小写），前缀不符判失败。

## 文档

- `../交付说明-V2.1.md`：冲突项与取舍、需求对照、兼容性、已知限制
- `../安装说明-V2.1.md`：环境、编译、安装、权限、验证清单、FAQ
- `../自检与验证报告-V2.1.md`：静态分析、单测、构建与关键流程验证设计
