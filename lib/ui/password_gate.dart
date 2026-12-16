/// 工厂模式入口密码校验
///
/// 工厂模式会直接收发原始帧、改协议参数，属于**风险操作**，因此入口加一道
/// 本地口令校验：密码固定为 [kVendorPassword]，点击入口弹框输入，密码正确才放行，
/// 错误时当场给出明确提示（「密码错误，请重新输入」），不关闭弹框方便重试。
///
/// 说明：这是**防误触**而非安全边界——密码硬编码在客户端，只能拦住普通用户，
/// 不能抵抗逆向。若后续需要真正的权限控制，应改为服务端下发的一次性口令或设备侧
/// 授权，见《交付说明》3.13。
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/i18n/i18n.dart';
import 'theme.dart';

/// 工厂模式入口密码（固定在客户端，仅用于防误触）
const String kVendorPassword = '1206';

/// 弹出密码框；密码正确返回 true，取消或错误返回 false
Future<bool> showPasswordGate(
  BuildContext context, {
  required String title,
  String? summary,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _PasswordGateDialog(title: title, summary: summary),
  );
  return ok ?? false;
}

class _PasswordGateDialog extends StatefulWidget {
  const _PasswordGateDialog({required this.title, this.summary});

  final String title;
  final String? summary;

  @override
  State<_PasswordGateDialog> createState() => _PasswordGateDialogState();
}

class _PasswordGateDialogState extends State<_PasswordGateDialog> {
  final TextEditingController _ctl = TextEditingController();
  bool _error = false;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _submit() {
    if (_ctl.text.trim() == kVendorPassword) {
      Navigator.of(context).pop(true);
      return;
    }
    // 密码错误：给出明确提示并清空输入，弹框不关闭，允许重试
    setState(() => _error = true);
    _ctl.clear();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Row(
        children: <Widget>[
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: AppColors.brandTint,
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
            child: const Icon(Icons.lock_outline, size: 16, color: AppColors.brand),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(widget.title, style: const TextStyle(fontSize: 16)),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            widget.summary ?? T('该模块用于协议级调试，请输入密码后进入。'),
            style: AppText.meta,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctl,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
            ],
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_error) setState(() => _error = false);
            },
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: T('密码'),
              hintText: T('请输入密码'),
              isDense: true,
              errorText: _error ? T('密码错误，请重新输入') : null,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(T('取消')),
        ),
        TextButton(
          onPressed: _submit,
          style: TextButton.styleFrom(foregroundColor: AppColors.brand),
          child: Text(T('进入')),
        ),
      ],
    );
  }
}
