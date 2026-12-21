import { FlutterEngine, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import picker from '@ohos.file.picker';
import hilog from '@ohos.hilog';

/**
 * 导入文件读取桥。
 *
 * 用途：书签 HTML / 密码 CSV 的导入在鸿蒙端没有可用的文件选择插件，
 * 这里直接用系统 DocumentViewPicker 选一个文件并把文本内容回传给 Dart。
 * 通道名与 Dart 侧 `lib/core/platform/import_file_picker.dart` 对应。
 */

const DOMAIN: number = 0x5005;
const TAG: string = 'LivePoolFileImport';
const CHANNEL_NAME: string = 'livepool/file_import';

interface PickTextRequest {
  extensions: string[];
}

export class FileImportBridge {
  private static instance: FileImportBridge | null = null;
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;

  static getInstance(): FileImportBridge {
    if (FileImportBridge.instance === null) {
      FileImportBridge.instance = new FileImportBridge();
    }
    return FileImportBridge.instance;
  }

  attach(engine: FlutterEngine, context: common.UIAbilityContext): void {
    this.context = context;
    if (this.channel !== null) return;
    this.channel = new MethodChannel(engine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method === 'pickText') {
          this.handlePick(call.args as string, result, false);
          return;
        }
        if (call.method === 'pickFile') {
          this.handlePick(call.args as string, result, true);
          return;
        }
        result.notImplemented();
      }
    });
  }

  private async handlePick(raw: string, result: MethodResult, returnPath: boolean): Promise<void> {
    try {
      const request = JSON.parse(raw) as PickTextRequest;
      const context = this.context;
      if (context === null) throw new Error('文件选择器尚未初始化');

      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const extensions = request.extensions
        .map((extension: string): string => extension.replace(/^\./, '').trim().toLowerCase())
        .filter((extension: string): boolean => extension.length > 0);
      if (extensions.length > 0) {
        options.fileSuffixFilters = [`导入文件|${extensions.map((extension: string): string => `.${extension}`).join(',')}`];
      }

      const uris = await new picker.DocumentViewPicker(context).select(options);
      if (uris.length === 0) {
        result.success('');
        return;
      }

      // 选择器返回的是 URI，先复制到缓存目录再读取。
      const suffix = returnPath ? 'zip' : 'txt';
      const temp = `${context.cacheDir}/import_${Date.now()}.${suffix}`;
      const input = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      try {
        fs.copyFileSync(input.fd, temp, 0);
      } finally {
        fs.closeSync(input);
      }
      // 二进制文件（插件 ZIP）把缓存路径直接交给 Dart，由它自己解压读取。
      if (returnPath) {
        result.success(temp);
        return;
      }
      let content = '';
      try {
        content = fs.readTextSync(temp);
      } finally {
        try {
          fs.unlinkSync(temp);
        } catch (_) {
          // 缓存文件清理失败不影响导入结果。
        }
      }
      result.success(content);
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      hilog.error(DOMAIN, TAG, 'pick failed: %{public}s', message);
      result.error('FILE_PICK_FAILED', message, null);
    }
  }
}
