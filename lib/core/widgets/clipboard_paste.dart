import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:livepool/core/utils/i18n.dart';
import 'package:livepool/core/widgets/toast_util.dart';

/// 把剪贴板文本粘贴到 [controller] 的光标处：有选区就替换选区，否则追加到末尾。
///
/// 鸿蒙上弹窗里的 TextField 长按唤不出系统的选择菜单，剪贴板里的内容贴不进去，
/// 所以需要填链接/名称的输入框都配一个显式的粘贴按钮。
Future<void> pasteFromClipboard(TextEditingController controller, {ValueChanged<String>? onChanged}) async {
  final data = await Clipboard.getData(Clipboard.kTextPlain);
  final text = data?.text?.trim();
  if (text == null || text.isEmpty) {
    ToastUtil.show(i18n('clipboard_empty'));
    return;
  }
  final current = controller.text;
  final selection = controller.selection;
  final start = selection.isValid ? selection.start : current.length;
  final end = selection.isValid ? selection.end : current.length;
  final next = current.replaceRange(start, end, text);
  controller.value = TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: start + text.length),
  );
  onChanged?.call(next);
}

/// 输入框右侧的粘贴按钮（配合 [pasteFromClipboard] 使用）。
Widget pasteButton(TextEditingController controller, {ValueChanged<String>? onChanged}) {
  return IconButton(
    tooltip: i18n('paste'),
    icon: const Icon(Icons.content_paste_rounded, size: 18),
    onPressed: () => pasteFromClipboard(controller, onChanged: onChanged),
  );
}
