/// P06 工厂模式：协议解析 + 日志打印
///
/// 面向研发/产线人员，页面只做「看」和「手动发」，不隐藏协议细节：
/// * 协议解析：帧列表（收/发双向）、原始收包、车身帧解析结果、手动发送
/// * 日志打印：来源/级别筛选、关键字搜索、暂停、清空、复制、导出
///
/// 数据来源是 [LinkController.frames] / [LinkController.rawChunks] / [AppController.logs]，
/// 均为有上限的环形缓冲，长时间运行不会无限增长。
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/i18n/i18n.dart';
import '../core/model/link_state.dart';
import '../core/protocol/builders.dart';
import '../core/protocol/commands.dart';
import '../core/protocol/frame.dart';
import '../core/protocol/parsers.dart';
import '../core/service/app_controller.dart';
import '../core/service/link_controller.dart';
import '../core/vehicle/vehicle_common.dart';
import '../core/vehicle/vehicle_registry.dart';
import 'log_panel.dart';
import 'theme.dart';
import 'widgets.dart';

class VendorPage extends StatefulWidget {
  const VendorPage({super.key});

  @override
  State<VendorPage> createState() => _VendorPageState();
}

class _VendorPageState extends State<VendorPage> {
  int _tab = 0; // 0 协议解析 / 1 日志打印
  int _protoTab = 0; // 帧列表 / 原始收包 / 车身解析 / 手动发送

  /// 单页最多渲染的条目数：列表本身有上限，但一次铺 500 行手机会卡
  static const int _renderLimit = 60;

  /* ------------------------------ 手动发送 ------------------------------ */

  final TextEditingController _hex = TextEditingController();
  String _sendNote = '';
  bool _sendOk = false;

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(c.t(T('工厂模式')))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: <Widget>[
          PageHead(
            title: c.t(T('工厂模式')),
            sub: c.t(T('查看协议收发细节与运行日志，用于产线验证与现场问题定位。')),
          ),
          SegBar(
            items: <String>[c.t(T('协议解析')), c.t(T('日志打印'))],
            index: _tab,
            onChanged: (i) => setState(() => _tab = i),
          ),
          const SizedBox(height: 12),
          if (_tab == 0)
            ..._protocolPanel(context, c)
          else
            _logPanel(context),
        ],
      ),
    );
  }

  /* ============================== 协议解析 ============================== */

  List<Widget> _protocolPanel(BuildContext context, AppController c) {
    final link = c.link;
    return <Widget>[
      _statCard(c, link),
      const SizedBox(height: 10),
      SegBar(
        items: <String>[T('帧列表'), T('原始收包'), T('车身解析'), T('手动发送')],
        index: _protoTab,
        onChanged: (i) => setState(() => _protoTab = i),
        dense: true,
      ),
      const SizedBox(height: 10),
      if (_protoTab == 0)
        ..._frameList(context, c)
      else if (_protoTab == 1)
        ..._rawList(context, c)
      else if (_protoTab == 2)
        ..._vehiclePanel(context, c)
      else
        ..._manualPanel(context, c),
    ];
  }

  Widget _statCard(AppController c, LinkController link) {
    return AppCard(
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              _stat(T('链路'), link.state.label),
              _stat(T('版本'), link.version.isEmpty ? '--' : link.version),
              _stat('MTU', '${link.mtu}'),
            ],
          ),
          const Divider(height: 18),
          Row(
            children: <Widget>[
              _stat(T('写通道'), link.writeChar.toUpperCase()),
              _stat(T('心跳次数'), '${link.heartbeatCount}'),
              _stat(T('帧 / 原始包'),
                  '${link.frames.length} / ${link.rawChunks.length}'),
            ],
          ),
          if (link.subscribedNote.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(link.subscribedNote, style: AppText.meta),
              ),
            ),
        ],
      ),
    );
  }

  Widget _stat(String k, String v) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(k, style: AppText.meta),
          const SizedBox(height: 2),
          Text(v,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  /* ------------------------------ 帧列表 ------------------------------ */

  List<Widget> _frameList(BuildContext context, AppController c) {
    final frames = c.link.frames;
    if (frames.isEmpty) {
      return <Widget>[
        EmptyState(
          title: T('暂无收发记录'),
          desc: T('连接终端并完成握手后，这里会按时间倒序显示每一帧的解析结果'),
        ),
      ];
    }
    final shown = frames.take(_renderLimit).toList();
    return <Widget>[
      SectionHead(
        T('收发帧'),
        trailing: frames.length > _renderLimit
            ? T('显示最近 {a} / {b}', <String, String>{
                'a': '${shown.length}',
                'b': '${frames.length}',
              })
            : T('共 {n} 条', <String, String>{'n': '${frames.length}'}),
        action: TextButton(
          onPressed: () async {
            final p = await c.exportFrames();
            if (!context.mounted) return;
            showToast(
                context,
                p == null
                    ? T('导出失败，请检查存储权限')
                    : T('已导出：{p}', <String, String>{'p': p}),
                error: p == null);
          },
          child: Text(T('导出 CSV')),
        ),
      ),
      ...shown.map((r) => Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _frameTile(context, r),
          )),
    ];
  }

  Widget _frameTile(BuildContext context, FrameRecord r) {
    final f = r.frame;
    final name = bikeCmdName(f.cmd, toMcu: f.toMcu);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
      onTap: () => showAppSheet<void>(
        context,
        child: _frameDetailSheet(context, r),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Tag(r.tx ? T('↑ 下发') : T('↓ 上报'),
                  tone: r.tx ? TagTone.brand : TagTone.info),
              const SizedBox(width: 8),
              Expanded(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
              ),
              Text(r.timeText, style: AppText.mono),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            f.hasSeq
                ? T('CMD 0x{c} · SEQ {s} · LEN {l} · {n} 字节', <String, String>{
                    'c': BikeProto.hex2(f.cmd),
                    's': '${f.seq}',
                    'l': '${f.len}',
                    'n': '${f.data.length}',
                  })
                : T('CMD 0x{c} · 无 SEQ · LEN {l} · {n} 字节', <String, String>{
                    'c': BikeProto.hex2(f.cmd),
                    'l': '${f.len}',
                    'n': '${f.data.length}',
                  }),
            style: AppText.meta,
          ),
          const SizedBox(height: 3),
          Text(
            f.hex,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppText.mono,
          ),
        ],
      ),
    );
  }

  Widget _frameDetailSheet(BuildContext context, FrameRecord r) {
    final f = r.frame;
    final meta = bikeMetaOf(f.cmd, toMcu: f.toMcu);
    final parsed = BikeParsers.parse(f);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 22),
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                    '${bikeCmdName(f.cmd, toMcu: f.toMcu)} '
                    '（CMD 0x${BikeProto.hex2(f.cmd)}）',
                    style: const TextStyle(
                        fontSize: 15.5, fontWeight: FontWeight.w600)),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
          if (meta != null) Text(meta.note, style: AppText.meta),
          const SizedBox(height: 12),
          AppCard(
            color: AppColors.surface2,
            child: Column(
              children: <Widget>[
                KvLine(T('方向'), f.toMcu ? 'APP → MCU（A5 5A）' : 'MCU → APP（5A A5）'),
                KvLine(T('时间'), r.timeText),
                KvLine(
                    T('LEN / 整帧'),
                    T('{a} / {b} 字节',
                        <String, String>{'a': '${f.len}', 'b': '${f.total}'})),
                KvLine('SEQ', f.hasSeq ? '${f.seq}' : T('无（数据域即业务数据）')),
                KvLine(T('数据域'), BikeProto.hex(f.data), mono: true),
                KvLine(T('原始数据'), BikeProto.hex(BikeProto.encode(f)), mono: true),
              ],
            ),
          ),
          if (parsed != null) ...<Widget>[
            SectionHead(T('解析结果')),
            AppCard(
              color: AppColors.surface2,
              child: Column(
                children: parsed.entries
                    .map((e) => KvLine(e.key, '${e.value}'))
                    .toList(),
              ),
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(
                  ClipboardData(text: BikeProto.hex(BikeProto.encode(f))));
              if (!context.mounted) return;
              showToast(context, T('该帧 HEX 已复制'));
            },
            icon: const Icon(Icons.copy_all_outlined, size: 18),
            label: Text(T('复制 HEX')),
          ),
        ],
      ),
    );
  }

  /* ------------------------------ 原始收包 ------------------------------ */

  List<Widget> _rawList(BuildContext context, AppController c) {
    final chunks = c.link.rawChunks;
    if (chunks.isEmpty) {
      return <Widget>[
        EmptyState(
          title: T('暂无原始收包'),
          desc: T('每次 BLE 通知到达都会记录一包原始字节，便于排查粘包与噪声'),
        ),
      ];
    }
    final shown = chunks.take(_renderLimit).toList();
    return <Widget>[
      SectionHead(
        T('通知原始字节'),
        trailing: chunks.length > _renderLimit
            ? T('最近 {a} / {b}', <String, String>{
                'a': '${shown.length}',
                'b': '${chunks.length}',
              })
            : T('共 {n} 条', <String, String>{'n': '${chunks.length}'}),
      ),
      ...shown.map((ch) => Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: AppCard(
              padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Tag(
                          T('通知 {c}',
                              <String, String>{'c': ch.char.toUpperCase()}),
                          tone: TagTone.gray),
                      const SizedBox(width: 8),
                      Tag(
                        ch.recognized
                            ? T('识别 {n} 帧',
                                <String, String>{'n': '${ch.frames}'})
                            : T('未识别'),
                        tone: ch.recognized ? TagTone.ok : TagTone.warn,
                      ),
                      const Spacer(),
                      Text(ch.timeText, style: AppText.mono),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                      T('{a} 字节 · 累计噪声 {n}', <String, String>{
                        'a': '${ch.bytes.length}',
                        'n': '${ch.noise}',
                      }),
                      style: AppText.meta),
                  const SizedBox(height: 3),
                  Text(ch.hex, style: AppText.mono),
                ],
              ),
            ),
          )),
    ];
  }

  /* ------------------------------ 车身解析 ------------------------------ */

  List<Widget> _vehiclePanel(BuildContext context, AppController c) {
    final r = c.lastVehicle;
    return <Widget>[
      AppCard(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(T('当前协议'), style: AppText.meta),
                  const SizedBox(height: 2),
                  Text(VehicleRegistry.nameOf(c.protocolMode),
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            TextButton(
              onPressed: () => _pickProtocol(context, c),
              child: Text(T('切换协议')),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      if (r == null)
        EmptyState(
          title: T('暂无车身帧'),
          desc: T('终端通过 0x02 上报车身总线原始帧，收到后在此展示解析字段'),
        )
      else ...<Widget>[
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(r.protocolName,
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600)),
                  ),
                  Tag(r.ok ? T('解析成功') : T('解析失败'),
                      tone: r.ok ? TagTone.ok : TagTone.err),
                ],
              ),
              if (!r.ok && r.error != null) ...<Widget>[
                const SizedBox(height: 6),
                Text(r.error!,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.danger, height: 1.5)),
              ],
              if (r.ok && r.fields.isNotEmpty) ...<Widget>[
                const Divider(height: 18),
                ...r.fields.map((f) => _fieldRow(f)),
              ],
              if (r.notes.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                ...r.notes.map((n) => Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text('· $n', style: AppText.meta),
                    )),
              ],
            ],
          ),
        ),
      ],
    ];
  }

  Widget _fieldRow(VehicleField f) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 104,
            child: Text(f.name, style: AppText.meta),
          ),
          Expanded(
            child: Text(f.display,
                style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w500)),
          ),
          if (f.note != null)
            Flexible(
              child: Text(f.note!,
                  textAlign: TextAlign.right, style: AppText.meta),
            ),
        ],
      ),
    );
  }

  Future<void> _pickProtocol(BuildContext context, AppController c) async {
    final options = <String>[VehicleRegistry.auto] +
        VehicleRegistry.parsers.map((p) => p.id).toList();
    final picked = await showAppSheet<String>(
      context,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(T('选择车身协议'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(T('自动识别按帧结构打分；指定协议后会校验长度/地址/校验和。'), style: AppText.meta),
            const SizedBox(height: 10),
            ...options.map((id) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(VehicleRegistry.nameOf(id),
                      style: const TextStyle(fontSize: 14)),
                  subtitle: Text(
                    id == VehicleRegistry.auto
                        ? T('按置信度自动匹配')
                        : (VehicleRegistry.byId(id)?.hint ?? ''),
                    style: AppText.meta,
                  ),
                  trailing: c.protocolMode == id
                      ? const Icon(Icons.check,
                          size: 18, color: AppColors.brand)
                      : null,
                  onTap: () => Navigator.of(context).pop(id),
                )),
          ],
        ),
      ),
    );
    if (picked != null) c.setProtocol(picked);
  }

  /* ------------------------------ 手动发送 ------------------------------ */

  List<Widget> _manualPanel(BuildContext context, AppController c) {
    final ready = c.link.state.ready || c.link.state == LinkState.handshaking;
    final bytes = BikeProto.parseHex(_hex.text);
    final note = _hex.text.trim().isEmpty
        ? T('输入完整帧 HEX（含 2 字节帧头与校验和）')
        : _verifyNote(bytes);

    return <Widget>[
      if (!ready)
        InfoBanner(
          text: T('链路未就绪，手动发送不可用；请先连接终端或进入演示模式。'),
          tone: BannerTone.warn,
        ),
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(T('手动发送'),
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              T('APP → MCU 帧头为 A5 5A，TYPE 固定 0xEA，末字节为校验和；' '输入框中允许空格、逗号、0x 前缀。'),
              style: AppText.meta,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _hex,
              maxLines: 4,
              minLines: 3,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
              decoration: InputDecoration(
                hintText: T('A5 5A 05 EA 01 01 AA 96（示例：握手帧）'),
                hintStyle: const TextStyle(fontSize: 12),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Icon(
                  note == T('合法帧')
                      ? Icons.check_circle_outline
                      : Icons.info_outline,
                  size: 15,
                  color: note == T('合法帧') ? AppColors.ok : AppColors.warn,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(note,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: note == T('合法帧') ? AppColors.ok : AppColors.warn,
                      )),
                ),
              ],
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: ready ? () => _send(context, c, bytes) : null,
              child: Text(T('发送')),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                _quick(
                    T('填充握手'), () => _fill(BikeBuilders.hello(c.link.nextSeq()))),
                _quick(T('填充心跳'),
                    () => _fill(BikeBuilders.heartbeat(c.link.nextSeq(), 0))),
                _quick(
                    T('填充请求故障码'),
                    () => _fill(BikeBuilders.faultRequest(
                        c.link.nextSeq(), FaultCategory.all,
                        config: c.link.config))),
                _quick(T('清空'), () => _fill(null)),
              ],
            ),
          ],
        ),
      ),
      if (_sendNote.isNotEmpty) ...<Widget>[
        const SizedBox(height: 10),
        AppCard(
          color: _sendOk ? AppColors.okTint : AppColors.dangerTint,
          borderColor: _sendOk
              ? AppColors.ok.withValues(alpha: 0.25)
              : AppColors.danger.withValues(alpha: 0.25),
          child: Row(
            children: <Widget>[
              Icon(
                _sendOk ? Icons.check_circle_outline : Icons.error_outline,
                size: 16,
                color: _sendOk ? AppColors.ok : AppColors.danger,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(_sendNote,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: _sendOk ? AppColors.ok : AppColors.danger,
                    )),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 8),
      Text(
        T('提示：手动发送不做协议封装，仅按字节原样写入；' '心跳由 APP 每 1 秒自动下发，重复手动发送不会影响链路。'),
        style: AppText.meta,
      ),
    ];
  }

  Widget _quick(String label, VoidCallback onTap) {
    return SizedBox(
      height: 32,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: const TextStyle(fontSize: 12),
        ),
        child: Text(label),
      ),
    );
  }

  void _fill(BikeFrame? f) {
    setState(() {
      _hex.text = f == null ? '' : BikeProto.hex(BikeProto.encode(f));
      _sendNote = '';
    });
  }

  /// 逐项校验并说明「哪一步不合法」，比只回一句「校验失败」可诊断得多
  String _verifyNote(List<int>? b) {
    if (b == null) return T('HEX 格式非法：需两位十六进制，可用空格分隔');
    if (b.isEmpty) return T('请输入至少 5 字节的完整帧');
    if (b.length < 5) return T('长度不足 5 字节，无法构成一帧');
    final len = b[2];
    if (b.length != len + 3) {
      return T('LEN=0x{l} 应对应 {e} 字节，实际输入 {a} 字节', <String, String>{
        'l': BikeProto.hex2(len),
        'e': '${len + 3}',
        'a': '${b.length}',
      });
    }
    if (b[3] != BikeProto.type) {
      return T('TYPE 应为 0xEA，实际 0x{t}',
          <String, String>{'t': BikeProto.hex2(b[3])});
    }
    final expect = BikeProto.sum8(b, 3, b.length - 1);
    if (expect != b[b.length - 1]) {
      return T('校验和应为 0x{e}，实际 0x{a}', <String, String>{
        'e': BikeProto.hex2(expect),
        'a': BikeProto.hex2(b[b.length - 1]),
      });
    }
    return T('合法帧');
  }

  Future<void> _send(
      BuildContext context, AppController c, List<int>? bytes) async {
    if (bytes == null || bytes.isEmpty) {
      showToast(context, T('请先输入要发送的 HEX'), error: true);
      return;
    }
    final valid = BikeProto.verify(bytes);
    if (!valid) {
      final ok = await confirmDialog(
        context,
        title: T('帧校验未通过'),
        content: '${_verifyNote(bytes)}\n'
            '${T('仍要按原样发送吗？终端可能直接丢弃该帧。')}',
        confirmText: T('仍然发送'),
        danger: true,
      );
      if (!ok || !context.mounted) return;
    }
    final r = await c.link.sendRaw(bytes);
    if (!context.mounted) return;
    setState(() {
      _sendOk = r.ok;
      _sendNote = r.ok
          ? T('已发送 {n} 字节{note}', <String, String>{
              'n': '${bytes.length}',
              'note': c.isDemo ? T('（演示，由内置模拟终端应答）') : '',
            })
          : T('发送失败：{e}', <String, String>{'e': r.text});
    });
    showToast(
        context,
        r.ok
            ? T('已发送')
            : T('发送失败：{e}', <String, String>{'e': r.text}),
        error: !r.ok);
  }

  /* ============================== 日志打印 ============================== */

  /// 复用独立日志页的 [LogPanel]：功能（筛选/搜索/记录开关/TXT 导出/分享）
  /// 与显示效果完全一致，避免两处实现漂移。
  Widget _logPanel(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return SizedBox(
      height: (h - 300).clamp(320.0, 760.0),
      child: const LogPanel(padding: EdgeInsets.zero, showHeader: false),
    );
  }
}
