import 'dart:io';

import 'package:bike_app/core/i18n/i18n.dart';
import 'package:flutter_test/flutter_test.dart';

/// 词表完整性守卫
///
/// 做法：扫描 `lib/` 下的源码，抓出所有 `T('中文')` / `.t('中文')` 调用里的
/// 中文原文，逐条确认英文词表里有对应译文。新增界面忘记补词时，这个测试会失败，
/// 避免"切了英文还残留中文"这种线上才被发现的问题。
///
/// 少数词条是运行时拼出来的（如 `T(link.state.label)`），扫描不到，
/// 由 [kMustTranslateRuntimeKeys] 显式列出并单独断言。
const List<String> kMustTranslateRuntimeKeys = <String>[
  '未连接',
  '扫描中',
  '连接中',
  '握手中',
  '已连接',
  '断开中',
  // 日志来源与模块（LogSource / log() 里的 module）
  '终端上行',
  '蓝牙',
  'APP',
  '连接',
  '扫描',
  '按键',
  '设置',
  '升级',
  '故障',
  '协议',
  '存储',
  '系统',
  '工厂模式',
  // 故障等级（FaultSeverity.label）
  '严重',
  '一般',
  '提示',
  // 升级阶段（OtaStage.label）与包校验结果（CheckState.label）
  '准备',
  '传输',
  '校验',
  '激活',
  '完成',
  '失败',
  '通过',
  '跳过',
];

/// 本身就是技术术语/协议字段或产品名，无需翻译
const Set<String> kAllowSame = <String>{
  'CRC32',
  'MD5',
  'MTU',
  'SEQ',
  'HEX',
  'FF21',
  'APP',
};

void main() {
  test('语言列表覆盖 16 种且代码唯一', () {
    expect(kAppLangs.length, 16);
    final codes = kAppLangs.map((l) => l.code).toSet();
    expect(codes.length, 16);
    expect(codes.contains('zh-CN'), isTrue);
    expect(codes.contains('en-US'), isTrue);
  });

  test('源码中出现的文案都有英文译文', () {
    final dir = Directory('lib');
    expect(dir.existsSync(), isTrue, reason: '测试需在工程根目录运行');

    // 覆盖三种写法：T('…')、c.t('…')、以及 `final t = c.t;` 之后的裸 t('…')。
    // 最后一种最容易被漏掉，V2.1 前正则只匹配前两种，导致大量文案没被守卫。
    final calls = RegExp(r"(?:\b[Tt]|\.t)\(\s*'((?:[^'\\]|\\.)*)'");
    final keys = <String>{};
    for (final f in dir.listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      // Dart 允许相邻字面量自动拼接（长文案为了排版常这么写），
      // 运行时是一整个 key，扫描时必须先合并，否则会误报「缺少译文」。
      final src = _mergeAdjacentLiterals(f.readAsStringSync());
      for (final m in calls.allMatches(src)) {
        final k = m.group(1)!;
        if (RegExp(r'[\u4e00-\u9fa5]').hasMatch(k)) keys.add(k);
      }
    }
    // 运行时拼接的词条
    keys.addAll(kMustTranslateRuntimeKeys);

    final missing = <String>[];
    for (final k in keys) {
      if (kAllowSame.contains(k)) continue;
      final en = translate('en-US', k);
      if (en == k) missing.add(k);
    }
    expect(missing, isEmpty,
        reason: '以下文案缺少英文译文（i18n.dart 的 _en 表）：\n${missing.join('\n')}');
  });

  test('非中文语言不会回退到中文', () {
    // 若英文表缺失，其它语言会退到中文——这里用一条必然存在的文案验证层级
    expect(translate('de-DE', '系统设置'), 'Einstellungen');
    expect(translate('ja-JP', '系统设置'), '設定');
    // 日语未覆盖的长句应回退英文而非中文
    final long = translate('ja-JP', '通用偏好、数据导出、调试选项与权限管理，全部保存在本机。');
    expect(RegExp(r'[\u4e00-\u9fa5]').hasMatch(long), isFalse);
  });

  test('占位符替换与未知 key 兜底', () {
    expect(
      translate('en-US', '已发现 {n} 台 · 已用时 {s}s / {t}s',
          <String, String>{'n': '3', 's': '6', 't': '15'}),
      '3 found · 6s / 15s elapsed',
    );
    expect(translate('en-US', '一个还没翻译的新词'), '一个还没翻译的新词');
    // 简体中文原样返回
    expect(translate('zh-CN', '系统设置'), '系统设置');
    // 繁体：核心词走繁体表，其余回退简体
    expect(translate('zh-TW', '系统设置'), '系統設定');
    expect(translate('zh-TW', '电压'), '電壓');
  });

  test('全局 T() 跟随 currentLangCode', () {
    currentLangCode = 'en-US';
    expect(T('主页'), 'Home');
    currentLangCode = 'zh-CN';
    expect(T('主页'), '主页');
  });
}

/// 把源码里相邻的 `'a'  'b'` 合并成 `'ab'`，直到不再变化
String _mergeAdjacentLiterals(String src) {
  final re = RegExp(r"'((?:[^'\\]|\\.)*)'\s*'((?:[^'\\]|\\.)*)'");
  var prev = src;
  for (var i = 0; i < 12; i++) {
    final next = prev.replaceAllMapped(re, (m) => "'${m[1]}${m[2]}'");
    if (next == prev) break;
    prev = next;
  }
  return prev;
}
