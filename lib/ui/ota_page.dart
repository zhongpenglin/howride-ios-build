/// P05 软件升级：选择升级包 → 七项校验 → 四阶段下发
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../app.dart';
import '../core/i18n/i18n.dart';
import '../core/model/link_state.dart';
import '../core/model/ota_package.dart';
import '../core/service/app_controller.dart';
import '../core/service/ota_service.dart';
import 'theme.dart';
import 'widgets.dart';

class OtaPage extends StatelessWidget {
  const OtaPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(T('软件升级'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: <Widget>[
          PageHead(
            title: T('软件升级'),
            sub: T('导入升级包并校验，按阶段下发固件块。'),
          ),
          _deviceCard(c),
          const SizedBox(height: 12),
          _fileCard(context, c),
          if (c.pkg != null) ...<Widget>[
            SectionHead(T('包校验')),
            _checks(c),
            const SizedBox(height: 12),
            _agreeBox(context, c),
          ],
          const SizedBox(height: 12),
          FilledButton(
            onPressed: c.otaReady ? () => _start(context, c) : null,
            child: Text(c.otaRunning ? T('升级中…') : T('开始升级')),
          ),
          if (!c.otaReady && !c.otaRunning && c.otaBlockReason.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 2),
              child: Text(c.otaBlockReason, style: AppText.meta),
            ),
          if (c.otaRunning || c.progress.percent > 0) ...<Widget>[
            const SizedBox(height: 16),
            _progressCard(context, c),
          ],
          if (c.otaResult != null) ...<Widget>[
            const SizedBox(height: 12),
            _resultCard(context, c),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 14, left: 2, right: 2),
            child: Text(
              T('升级过程中请保持连接与电量，勿退出 APP、勿断电；' '异常退出可能导致终端不可用。'),
              style: AppText.meta,
            ),
          ),
        ],
      ),
    );
  }

  Widget _deviceCard(AppController c) {
    final ready = c.link.state.ready;
    return AppCard(
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(c.link.device?.displayName ?? T('未连接'),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(
                  T('当前版本 {v} · MTU {m}', <String, String>{
                    'v': c.link.version.isEmpty ? '--' : c.link.version,
                    'm': ready ? '${c.link.mtu}' : '--',
                  }),
                  style: AppText.meta,
                ),
              ],
            ),
          ),
          Tag(ready ? T('已连接') : T('未连接'), tone: ready ? TagTone.ok : TagTone.gray),
        ],
      ),
    );
  }

  Widget _fileCard(BuildContext context, AppController c) {
    final p = c.pkg;
    if (p == null) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.line),
        ),
        child: Column(
          children: <Widget>[
            Text(T('未选择升级包'),
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(T('支持 .bin / .hex / .fot，单包不超过 512 KB'), style: AppText.meta),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => _pick(context, c),
              style: OutlinedButton.styleFrom(minimumSize: const Size(140, 38)),
              child: Text(T('选择文件')),
            ),
          ],
        ),
      );
    }
    final fail = c.checks.where((x) => x.blocking).length;
    return AppCard(
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(p.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 3),
                    Text(
                      '${p.version ?? '版本未知'} · ${p.sizeText}',
                      style: AppText.meta,
                    ),
                  ],
                ),
              ),
              Tag(fail == 0 ? T('校验通过') : T('不匹配'),
                  tone: fail == 0 ? TagTone.ok : TagTone.err),
            ],
          ),
          const Divider(height: 20),
          KvLine('CRC32', p.crc, mono: true),
          KvLine('MD5', p.md5, mono: true),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _pick(context, c),
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(38)),
                  child: Text(T('重新选择')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  onPressed: c.otaRunning ? null : c.clearPackage,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(38),
                    foregroundColor: AppColors.danger,
                  ),
                  child: Text(T('移除')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _checks(AppController c) {
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        children: <Widget>[
          for (var i = 0; i < c.checks.length; i++) ...<Widget>[
            if (i > 0) const Divider(height: 1, color: AppColors.line2),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 78,
                    child: Text(c.checks[i].name,
                        style: const TextStyle(fontSize: 12.5)),
                  ),
                  Expanded(
                    child: Text(
                      c.checks[i].detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.meta,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Tag(
                    c.checks[i].state.label,
                    tone: c.checks[i].state == CheckState.pass
                        ? TagTone.ok
                        : (c.checks[i].state == CheckState.fail
                            ? TagTone.err
                            : TagTone.gray),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _agreeBox(BuildContext context, AppController c) {
    return GestureDetector(
      onTap: c.toggleAgree,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
        decoration: BoxDecoration(
          color: c.otaAgree ? AppColors.brandTint : AppColors.surface2,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(
              color: c.otaAgree ? AppColors.brandTint2 : AppColors.line),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              c.otaAgree ? Icons.check_box : Icons.check_box_outline_blank,
              size: 18,
              color: c.otaAgree ? AppColors.brand : AppColors.ink3,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                T('我已了解：升级过程保持连接与电量，勿退出 APP、勿断电，' '异常退出可能导致终端不可用。'),
                style: const TextStyle(fontSize: 12, height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _progressCard(BuildContext context, AppController c) {
    final p = c.progress;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(T('阶段：{s}', <String, String>{'s': T(p.stage.label)}),
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
              const Spacer(),
              Text('${p.percent}%',
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.brand)),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: p.percent / 100,
              minHeight: 6,
              backgroundColor: AppColors.surface3,
              valueColor: const AlwaysStoppedAnimation<Color>(AppColors.brand),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            p.message.isEmpty
                ? T('已传 {a} / {b} 字节', <String, String>{
                    'a': '${p.sentBytes}',
                    'b': '${p.totalBytes}',
                  })
                : p.message,
            style: AppText.meta,
          ),
          if (c.otaRunning) ...<Widget>[
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: c.abortOta,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(38),
                foregroundColor: AppColors.danger,
              ),
              child: Text(T('中止升级')),
            ),
          ],
        ],
      ),
    );
  }

  Widget _resultCard(BuildContext context, AppController c) {
    final r = c.otaResult!;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: r.ok ? AppColors.okTint : AppColors.dangerTint,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
            color: (r.ok ? AppColors.ok : AppColors.danger)
                .withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(r.ok ? T('升级成功') : T('升级失败'),
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: r.ok ? AppColors.ok : AppColors.danger)),
          const SizedBox(height: 6),
          Text(r.message, style: const TextStyle(fontSize: 12.5, height: 1.5)),
          if (!r.ok)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextButton(
                onPressed: () async {
                  final path = await c.exportLogs();
                  if (!context.mounted) return;
                  showToast(
                      context,
                      path == null
                          ? T('导出失败，请检查存储权限')
                          : T('升级日志已导出：{p}', <String, String>{'p': path}),
                      error: path == null);
                },
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                child: Text(T('导出升级日志')),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _pick(BuildContext context, AppController c) async {
    final err = await c.pickPackage();
    if (!context.mounted) return;
    if (err != null) showToast(context, err, error: true);
  }

  Future<void> _start(BuildContext context, AppController c) async {
    final ok = await confirmDialog(
      context,
      title: T('开始升级？'),
      content: T('升级期间请勿退出 APP 或断开连接，终端会自动重启。'),
      confirmText: T('开始'),
    );
    if (!ok) return;
    await c.startOta();
  }
}
