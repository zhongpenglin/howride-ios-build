/// 链路状态机
library;

enum LinkState {
  /// 空闲（未连接、未扫描）
  idle,

  /// 正在扫描
  scanning,

  /// 正在建立 GATT 连接
  connecting,

  /// 已连接，正在握手（等待版本号）
  handshaking,

  /// 已连接且握手完成，指令可用
  connected,

  /// 正在断开
  disconnecting,
}

extension LinkStateText on LinkState {
  String get label {
    switch (this) {
      case LinkState.idle:
        return '未连接';
      case LinkState.scanning:
        return '扫描中';
      case LinkState.connecting:
        return '连接中';
      case LinkState.handshaking:
        return '握手中';
      case LinkState.connected:
        return '已连接';
      case LinkState.disconnecting:
        return '断开中';
    }
  }

  /// 是否处于「已连上但还在握手」的中间态
  bool get isBusy =>
      this == LinkState.connecting ||
      this == LinkState.handshaking ||
      this == LinkState.disconnecting;

  /// 可以下发指令
  bool get ready => this == LinkState.connected;
}
