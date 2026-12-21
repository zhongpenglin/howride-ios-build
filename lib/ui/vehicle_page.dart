/// P04 车辆设置：18 项车身参数（6 组），修改即下发
///
/// 协议 V1.5 3.2.1.5 车辆设置写入是「一帧一项」：修改单项参数后立即下发
/// 一帧 0x05（SEQ + P 码十进制 + 参数值），不再等统一的「保存设置」。
/// 「保存设置」按钮暂时隐藏（[_showSaveButton]），下方说明文字随之上移。
///
/// V2.1 新增「配置导入导出」：把当前 18 项参数保存为 TXT、导入已有 TXT 恢复、
/// 以及把生成的 TXT 直接分享出去，便于批量生产配置与售后维护。
/// 导入后已连接且有变更项时会立即逐项下发；未连接时仅更新界面值并标脏。
///
/// V2.1（本次）：按协议 V1.5 补上「读取」——进入本页即下发 0x06 请求命令
/// （Data1 = 2 车辆设置信息，Data2 = 1 开始），终端随后以 0x06 整包
/// （19 字段）回传，回填界面并把回传值作为「已保存」基线，因此同步完不会误标「已修改」。
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/i18n/i18n.dart';
import '../core/model/link_state.dart';
import '../core/model/param_def.dart';
import '../core/service/app_controller.dart';
import 'theme.dart';
import 'widgets.dart';

class VehiclePage extends StatefulWidget {
  const VehiclePage({super.key});

  @override
  State<VehiclePage> createState() => _VehiclePageState();
}

class _VehiclePageState extends State<VehiclePage> {
  /// 数字参数的输入控制器（按 P 码缓存，避免每次重建丢焦点）
  final Map<String, TextEditingController> _ctrls =
      <String, TextEditingController>{};
  final Map<String, String> _errors = <String, String>{};

  /// 导入 / 导出进行中，避免重复点击拉起多个文件选择器
  bool _busy = false;

  /// 只在首次进入时自动同步一次（从别的页面返回不应再次打断）
  bool _autoSyncPending = true;

  /// 暂时隐藏「保存设置」按钮：车辆设置已改为「修改即下发」。
  ///
  /// 保留按钮与 [_save] 的完整实现，后续需要恢复时改为 true 即可。
  static bool _showSaveButton = false;

  @override
  void initState() {
    super.initState();
    _autoSyncPending = true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_autoSyncPending) return;
    _autoSyncPending = false;
    final c = AppScope.of(context);
    if (!c.link.handshaked) return; // 未连接时不发请求，避免必然超时
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync(context, c, silent: true);
    });
  }

  @override
  void dispose() {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctrlOf(ParamDef def, num value) {
    final c = _ctrls.putIfAbsent(
      def.code,
      () => TextEditingController(text: _text(def, value)),
    );
    return c;
  }

  String _text(ParamDef def, num v) =>
      def.step < 1 ? v.toStringAsFixed(1) : v.round().toString();

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final ready = c.link.state.ready;

    return Scaffold(
      appBar: AppBar(title: Text(T('车辆设置'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: <Widget>[
          PageHead(
            title: T('车辆设置'),
            sub: T('修改参数后立即下发到终端（协议 3.2.1.5 一帧一项）。'),
          ),
          _syncBanner(context, c),
          if (!ready)
            InfoBanner(
              text: c.link.state.isBusy
                  ? T('正在{state}，请稍候…',
                      <String, String>{'state': T(c.link.state.label)})
                  : T('未连接设备，可以浏览与预填参数，但修改不会下发。'),
              tone: BannerTone.warn,
              actionLabel: T('去连接'),
              onAction: () => Navigator.of(context).pop(),
            ),
          _configCard(context, c),
          ...ParamCatalog.groups.map((g) => _group(context, c, g)),
          const SizedBox(height: 12),
          if (_showSaveButton) ...<Widget>[
            FilledButton(
              onPressed: ready && c.hasDirty && !c.savingParams
                  ? () => _save(context, c)
                  : null,
              child: Text(
                c.savingParams
                    ? T('保存中…')
                    : (c.hasDirty
                        ? T('保存设置（{n} 项）',
                            <String, String>{'n': '${c.dirtyCodes.length}'})
                        : T('保存设置')),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            T('P06 为 5S 协议参数，锂电 2 号协议下不生效；' 'P22 取值须在 P21−12 ~ P21 之间；' '进入本页会自动向终端同步设置，回传值以终端为准。'),
            style: AppText.meta,
          ),
        ],
      ),
    );
  }

  /* ------------------------------ 终端设置同步 ------------------------------ */

  /// 同步状态条：进入本页会自动请求一次，失败/未应答时可手动重试
  Widget _syncBanner(BuildContext context, AppController c) {
    final t = c.t;
    late final String text;
    late final BannerTone tone;
    if (c.syncingParams) {
      text = t('正在同步终端设置…');
      tone = BannerTone.info;
    } else if (c.syncError.isNotEmpty) {
      text = c.syncError;
      tone = BannerTone.warn;
    } else if (c.lastSyncAt != null) {
      text = t('已同步终端设置 {n} 项',
          <String, String>{'n': '${c.lastSyncCount}'});
      tone = BannerTone.info;
    } else if (!c.link.handshaked) {
      // 未连接时不会发请求（避免必然超时），直接说明原因
      text = t('未连接终端，无法同步设置');
      tone = BannerTone.warn;
    } else {
      text = t('进入本页会自动向终端索取设置（协议 V1.5 CMD 0x06），'
          '终端未应答时可直接在下方填写参数。');
      tone = BannerTone.info;
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InfoBanner(
        text: text,
        tone: tone,
        actionLabel: c.syncingParams ? null : t('重新同步'),
        onAction: c.syncingParams ? null : () => _sync(context, c),
      ),
    );
  }

  /// 下发 0x06 请求命令并回填；[silent] 为 true 时不弹提示（自动同步用）
  ///
  /// 同步会跳过已标脏（离线修改）的项；若同步后仍有变更项未下发，
  /// 这里自动逐项补发，保证「修改即下发」在重新连上后也能补齐。
  Future<void> _sync(BuildContext context, AppController c,
      {bool silent = false}) async {
    final n = await c.syncParamsFromDevice();
    if (!mounted) return;
    // 输入框缓存了 controller，回填后必须同步文本，否则还显示旧值
    _syncControllers(c);
    if (c.link.handshaked && c.hasDirty) {
      final err = await c.pushDirtyParams();
      if (!mounted) return;
      _syncControllers(c);
      if (err != null && !silent && context.mounted) {
        showToast(context, err, error: true);
      }
    }
    if (silent || !context.mounted) return;
    if (n > 0) {
      showToast(context,
          c.t('已从终端同步 {n} 项设置', <String, String>{'n': '$n'}));
    }
  }

  /* ------------------------------ 配置导入导出 ------------------------------ */

  Widget _configCard(BuildContext context, AppController c) {
    final t = c.t;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SectionHead(t('配置导入导出')),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                t('把当前 18 项参数保存为 TXT（人可读、程序可解析），'
                    '或导入已有配置快速恢复，适合批量生产与售后维护。'
                    '导入后的变更项会立即下发到终端。'),
                style: AppText.meta,
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : () => _saveTxt(context, c),
                      icon: const Icon(Icons.save_alt, size: 16),
                      label: Text(t('保存 TXT')),
                      style: _btnStyle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : () => _importTxt(context, c),
                      icon: const Icon(Icons.file_open_outlined, size: 16),
                      label: Text(t('导入 TXT')),
                      style: _btnStyle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : () => _shareTxt(context, c),
                      icon: const Icon(Icons.share_outlined, size: 16),
                      label: Text(t('分享 TXT')),
                      style: _btnStyle,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 三枚按钮统一压紧，250~360 dp 宽度下「保存 TXT」也不会折行
  static final ButtonStyle _btnStyle = OutlinedButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 11),
    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
  );

  Future<void> _saveTxt(BuildContext context, AppController c) async {
    if (_busy) return;
    setState(() => _busy = true);
    final path = await c.exportParams();
    if (mounted) setState(() => _busy = false);
    if (!context.mounted) return;
    showToast(
      context,
      path == null
          ? c.t('保存失败，请检查存储权限')
          : c.t('已保存：{p}', <String, String>{'p': path}),
      error: path == null,
    );
  }

  Future<void> _shareTxt(BuildContext context, AppController c) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await c.shareParams();
    if (mounted) setState(() => _busy = false);
    if (!context.mounted || ok) return;
    showToast(context, c.t('分享失败，请改用「保存 TXT」'), error: true);
  }

  Future<void> _importTxt(BuildContext context, AppController c) async {
    if (_busy) return;
    setState(() => _busy = true);
    ParamsImportResult? r;
    try {
      r = await c.importParamsFromFile();
    } catch (e) {
      r = ParamsImportResult(
        applied: 0,
        errors: <String>['$e'],
      );
    }
    // 导入后界面值已变化：已连接且存在变更项时立即逐项下发（一帧一项）
    var pushErr = '';
    final didPush = r != null && c.link.handshaked && c.hasDirty;
    if (didPush) {
      pushErr = await c.pushDirtyParams() ?? '';
    }
    if (mounted) setState(() => _busy = false);
    if (!context.mounted || r == null) return; // null = 用户取消选择

    // 数字框是缓存了 controller 的，导入后必须手动同步文本，否则界面还显示旧值
    _syncControllers(c);

    if (r.ok && r.errors.isEmpty && r.unknownKeys.isEmpty) {
      if (pushErr.isNotEmpty) {
        showToast(context, pushErr, error: true);
      } else if (didPush) {
        showToast(
          context,
          c.t('已导入 {n} 项并下发', <String, String>{'n': '${r.applied}'}),
        );
      } else if (c.link.handshaked) {
        showToast(
          context,
          c.t('已导入 {n} 项', <String, String>{'n': '${r.applied}'}),
        );
      } else {
        showToast(
          context,
          c.t('已导入 {n} 项（未连接终端，暂未下发）',
              <String, String>{'n': '${r.applied}'}),
        );
      }
      return;
    }
    if (pushErr.isNotEmpty) {
      showToast(context, pushErr, error: true);
    }
    await showInfoDialog(
      context,
      title: c.t('导入结果'),
      content: _importSummary(c, r,
          sent: c.link.handshaked && pushErr.isEmpty),
    );
  }

  /// 把导入结果整理成逐条可读文本
  String _importSummary(AppController c, ParamsImportResult r,
      {bool sent = false}) {
    final t = c.t;
    final b = StringBuffer();
    b.writeln(t('已应用 {n} 项（界面值已更新）',
        <String, String>{'n': '${r.applied}'}));
    if (r.skipped > 0) {
      b.writeln(t('另有 {n} 项被拒绝', <String, String>{'n': '${r.skipped}'}));
    }
    if (r.errors.isNotEmpty) {
      b.writeln();
      r.errors.forEach((e) => b.writeln('· $e'));
    }
    if (r.unknownKeys.isNotEmpty) {
      b.writeln();
      b.writeln(t('文件中含协议未定义的编号：{k}',
          <String, String>{'k': r.unknownKeys.join('、')}));
    }
    if (r.applied == 0) {
      b.writeln();
      b.writeln(t('未做任何修改，原有参数保持不变。'));
    } else {
      b.writeln();
      b.writeln(sent
          ? t('变更项已逐项下发到终端。')
          : t('变更项暂未下发。'));
    }
    return b.toString().trimRight();
  }

  void _syncControllers(AppController c) {
    for (final def in ParamCatalog.all) {
      final ctrl = _ctrls[def.code];
      if (ctrl == null) continue;
      final text = _text(def, c.valueOf(def.code));
      if (ctrl.text == text) continue;
      ctrl.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _errors.remove(def.code);
    }
  }

  Widget _group(BuildContext context, AppController c, String group) {
    final items = ParamCatalog.byGroup(group);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SectionHead(group),
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            children: <Widget>[
              for (var i = 0; i < items.length; i++) ...<Widget>[
                if (i > 0) const Divider(height: 1, color: AppColors.line2),
                _row(context, c, items[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, AppController c, ParamDef def) {
    final value = c.valueOf(def.code);
    final changed = c.dirtyCodes.contains(def.code);
    final hint = ParamCatalog.hintOf(c.params, def.code);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: RichText(
                  text: TextSpan(
                    style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: AppColors.ink1),
                    children: <TextSpan>[
                      TextSpan(text: def.name),
                      TextSpan(
                        text: '  ${def.code}',
                        style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.ink3,
                            fontWeight: FontWeight.w400),
                      ),
                    ],
                  ),
                ),
              ),
              if (changed)
                Tag(T('已修改'), tone: TagTone.brand)
              else
                Text(def.format(value), style: AppText.meta),
            ],
          ),
          const SizedBox(height: 8),
          _control(context, c, def, value),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(hint,
                  style: const TextStyle(fontSize: 11, color: AppColors.warn)),
            ),
          if (def.note != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(def.note!, style: AppText.meta),
            ),
          if (_errors[def.code] != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_errors[def.code]!,
                  style:
                      const TextStyle(fontSize: 11, color: AppColors.danger)),
            ),
        ],
      ),
    );
  }

  Widget _control(
      BuildContext context, AppController c, ParamDef def, num value) {
    switch (def.kind) {
      case ParamKind.segmented:
        var idx = def.options.indexWhere((o) => o.value == value);
        if (idx < 0) idx = 0;
        return SegBar(
          dense: true,
          items: def.options.map((o) => o.label).toList(),
          index: idx,
          onChanged: (i) {
            _apply(c, def, def.options[i].value);
          },
        );
      case ParamKind.toggle:
        return SwitchRow(
          title: value == 0 ? T('关闭') : T('开启'),
          value: value != 0,
          onChanged: (v) => _apply(c, def, v ? 1 : 0),
        );
      case ParamKind.number:
        return Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                // 便于自动化测试按参数编号定位输入框
                key: ValueKey<String>('param_${def.code}'),
                controller: _ctrlOf(def, value),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                decoration: InputDecoration(
                  isDense: true,
                  suffixText: def.unit.isEmpty ? null : def.unit,
                ),
                onChanged: (s) {
                  final v = double.tryParse(s);
                  if (v == null) {
                    setState(() => _errors[def.code] = T('请输入数字'));
                    return;
                  }
                  _apply(c, def, v);
                },
              ),
            ),
            const SizedBox(width: 8),
            Text('${def.min} ~ ${def.max}',
                style: const TextStyle(fontSize: 11, color: AppColors.ink3)),
          ],
        );
    }
  }

  /// 修改单项参数：立即下发对应协议帧（协议 V1.5 3.2.1.5 一帧一项）
  Future<void> _apply(AppController c, ParamDef def, num v) async {
    final err = await c.applyParam(def.code, v);
    if (!mounted) return;
    final offline = err == AppController.offlineParamMsg;
    setState(() {
      if (err == null || offline) {
        _errors.remove(def.code);
      } else {
        _errors[def.code] = err;
      }
    });
    if (err != null) showToast(context, err, error: !offline);
  }

  Future<void> _save(BuildContext context, AppController c) async {
    final count = c.dirtyCodes.length;
    final err = await c.saveParams();
    if (!context.mounted) return;
    showToast(
        context,
        err.isEmpty ? T('已保存 {n} 项参数', <String, String>{'n': '$count'}) : err,
        error: err.isNotEmpty);
  }
}
