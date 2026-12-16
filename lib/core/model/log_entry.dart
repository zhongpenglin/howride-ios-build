/// 运行日志与发送记录
library;

enum LogLevel { debug, info, warn, error }

extension LogLevelText on LogLevel {
  String get tag {
    switch (this) {
      case LogLevel.debug:
        return 'DEBUG';
      case LogLevel.info:
        return 'INFO';
      case LogLevel.warn:
        return 'WARN';
      case LogLevel.error:
        return 'ERROR';
    }
  }

  static LogLevel parse(String s) {
    switch (s.toUpperCase()) {
      case 'DEBUG':
        return LogLevel.debug;
      case 'WARN':
        return LogLevel.warn;
      case 'ERROR':
        return LogLevel.error;
      default:
        return LogLevel.info;
    }
  }
}

/// 日志来源：终端上行 / APP / 蓝牙
class LogSource {
  LogSource._();

  static const String terminal = '终端上行';
  static const String app = 'APP';
  static const String ble = '蓝牙';

  static const List<String> all = <String>[terminal, app, ble];
}

String two(int v) => v.toString().padLeft(2, '0');

/// 一条日志
class LogEntry {
  final DateTime at;
  final LogLevel level;
  final String source;

  /// 模块：连接 / 扫描 / 按键 / 设置 / 升级 / 故障 / 协议
  final String module;
  final String message;

  const LogEntry({
    required this.at,
    required this.level,
    required this.source,
    required this.module,
    required this.message,
  });

  String get timeText => '${two(at.hour)}:${two(at.minute)}:${two(at.second)}.'
      '${(at.millisecond ~/ 10).toString().padLeft(2, '0')}';

  String get line => '${at.year}-${two(at.month)}-${two(at.day)} $timeText '
      '[${level.tag}] [$source/$module] $message';

  /// 导出行（CSV 安全：逗号与引号转义）
  String get csvLine {
    String q(String s) => '"${s.replaceAll('"', '""')}"';
    return '${q(at.toIso8601String())},${q(level.tag)},${q(source)},'
        '${q(module)},${q(message)}';
  }
}

/// 一次按键/指令下发记录
class SendRecord {
  final String name;
  final String hex;
  final DateTime at;
  final bool ok;
  final bool demo;

  const SendRecord({
    required this.name,
    required this.hex,
    required this.at,
    required this.ok,
    required this.demo,
  });

  String get timeText => '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
}
