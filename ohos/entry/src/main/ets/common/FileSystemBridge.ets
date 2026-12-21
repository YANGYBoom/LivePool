import { FlutterEngine, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import common from '@ohos.app.ability.common';
import Want from '@ohos.app.ability.Want';
import wantConstant from '@ohos.app.ability.wantConstant';
import fileUri from '@ohos.file.fileuri';
import fs from '@ohos.file.fs';
import fileShare from '@ohos.fileshare';
import picker from '@ohos.file.picker';
import hilog from '@ohos.hilog';

/**
 * 鸿蒙文件系统桥。
 *
 * file_picker / open_filex 都没有鸿蒙实现，导致「备份目录」「打开日志目录」
 * 点击后无响应。这里用系统 DocumentViewPicker 选目录、用文件 URI 打开
 * 系统文件管理器，并支持向选择器返回的目录 URI 写入备份文本。
 *
 * 通道名与 Dart 侧 `lib/core/platform/file_system_bridge.dart` 对应。
 */

const DOMAIN: number = 0x5006;
const TAG: string = 'LivePoolFileSystem';
const CHANNEL_NAME: string = 'livepool/file_system';

interface WriteTextRequest {
  directory: string;
  fileName: string;
  content: string;
}

export class FileSystemBridge {
  private static instance: FileSystemBridge | null = null;
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;

  static getInstance(): FileSystemBridge {
    if (FileSystemBridge.instance === null) {
      FileSystemBridge.instance = new FileSystemBridge();
    }
    return FileSystemBridge.instance;
  }

  attach(engine: FlutterEngine, context: common.UIAbilityContext): void {
    this.context = context;
    if (this.channel !== null) return;
    this.channel = new MethodChannel(engine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method === 'pickDirectory') {
          this.handlePickDirectory(result);
          return;
        }
        if (call.method === 'writeText') {
          this.handleWriteText(call.args as string, result);
          return;
        }
        if (call.method === 'openDirectory') {
          this.handleOpenDirectory(call.args as string, result);
          return;
        }
        result.notImplemented();
      }
    });
  }

  private async handlePickDirectory(result: MethodResult): Promise<void> {
    try {
      const context = this.context;
      if (context === null) throw new Error('目录选择器尚未初始化');

      const options = new picker.DocumentSelectOptions();
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      options.maxSelectNumber = 1;

      const uris = await new picker.DocumentViewPicker(context).select(options);
      if (uris.length === 0) {
        result.success('');
        return;
      }

      const uri = uris[0];
      try {
        await fileShare.persistPermission([{
          uri,
          operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
        }]);
      } catch (error) {
        // 持久授权失败不影响本次会话内使用。
        hilog.warn(DOMAIN, TAG, 'persist permission failed: %{public}s', (error as Error).message);
      }
      result.success(uri);
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      hilog.error(DOMAIN, TAG, 'pick folder failed: %{public}s', message);
      result.success('');
    }
  }

  private async handleWriteText(raw: string, result: MethodResult): Promise<void> {
    try {
      const request = JSON.parse(raw) as WriteTextRequest;
      const target = this.joinTarget(request.directory, request.fileName);
      const file = fs.openSync(
        target,
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC
      );
      try {
        fs.writeSync(file.fd, request.content);
      } finally {
        fs.closeSync(file);
      }
      result.success(true);
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      hilog.error(DOMAIN, TAG, 'write text failed: %{public}s', message);
      result.error('WRITE_TEXT_FAILED', message, null);
    }
  }

  private async handleOpenDirectory(path: string, result: MethodResult): Promise<void> {
    try {
      const context = this.context;
      if (context === null) {
        result.success(false);
        return;
      }
      const uri = path.startsWith('file://') ? path : fileUri.getUriFromPath(path);
      const flags = wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION |
        wantConstant.Flags.FLAG_AUTH_WRITE_URI_PERMISSION;
      const wants: Array<Want> = [
        { action: 'ohos.want.action.viewData', uri, type: 'resource/folder', flags },
        { action: 'ohos.want.action.viewData', uri, type: 'inode/directory', flags },
        { action: 'ohos.want.action.viewData', uri, flags }
      ];
      for (let index = 0; index < wants.length; index++) {
        try {
          await context.startAbility(wants[index]);
          result.success(true);
          return;
        } catch (error) {
          hilog.warn(DOMAIN, TAG, 'open dir attempt %{public}d failed: %{public}s', index, (error as Error).message);
        }
      }
      result.success(false);
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      hilog.error(DOMAIN, TAG, 'open dir failed: %{public}s', message);
      result.success(false);
    }
  }

  private joinTarget(directory: string, fileName: string): string {
    const base = directory.endsWith('/') ? directory.substring(0, directory.length - 1) : directory;
    return `${base}/${fileName}`;
  }
}