import { FlutterEngine, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import picker from '@ohos.file.picker';
import hilog from '@ohos.hilog';

const DOMAIN: number = 0x5004;
const TAG: string = 'LivePoolVideoFilePicker';
const CHANNEL_NAME: string = 'livepool/video_file_picker';

interface PickFilesRequest {
  extensions: string[];
  maxFiles: number;
  sourceId: string;
}

export class VideoFilePickerBridge {
  private static instance: VideoFilePickerBridge | null = null;
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;

  static getInstance(): VideoFilePickerBridge {
    if (VideoFilePickerBridge.instance === null) {
      VideoFilePickerBridge.instance = new VideoFilePickerBridge();
    }
    return VideoFilePickerBridge.instance;
  }

  attach(engine: FlutterEngine, context: common.UIAbilityContext): void {
    this.context = context;
    if (this.channel !== null) return;
    this.channel = new MethodChannel(engine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method !== 'pickFiles') {
          result.notImplemented();
          return;
        }
        this.handlePick(call.args as string, result);
      }
    });
  }

  private async handlePick(raw: string, result: MethodResult): Promise<void> {
    try {
      const request = JSON.parse(raw) as PickFilesRequest;
      const context = this.context;
      if (context === null) throw new Error('文件选择器尚未初始化');

      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = Math.max(1, Math.min(request.maxFiles, 20));
      const extensions = request.extensions
        .map((extension: string): string => extension.replace(/^\./, '').trim().toLowerCase())
        .filter((extension: string): boolean => extension.length > 0);
      if (extensions.length > 0) {
        options.fileSuffixFilters = [`视频来源文件|${extensions.map((extension: string): string => `.${extension}`).join(',')}`];
      }

      const pickerView = new picker.DocumentViewPicker(context);
      const uris = await pickerView.select(options);
      if (uris.length === 0) {
        result.success('[]');
        return;
      }

      const sourceFolder = `${context.filesDir}/video_sources/${this.safeSegment(request.sourceId)}`;
      try {
        fs.mkdirSync(sourceFolder, true);
      } catch (error) {
        if (!fs.accessSync(sourceFolder)) throw new Error(String(error));
      }

      const paths: string[] = [];
      for (let index = 0; index < uris.length; index++) {
        const uri = uris[index];
        const name = this.fileNameFromUri(uri, index);
        const destination = `${sourceFolder}/${name}`;
        const input = fs.openSync(uri, fs.OpenMode.READ_ONLY);
        try {
          fs.copyFileSync(input.fd, destination, 0);
        } finally {
          fs.closeSync(input);
        }
        paths.push(destination);
      }
      result.success(JSON.stringify(paths));
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      hilog.error(DOMAIN, TAG, 'file import failed: %{public}s', message);
      result.error('FILE_PICK_FAILED', message, null);
    }
  }

  private safeSegment(value: string): string {
    const safe = value.replace(/[^a-zA-Z0-9_-]/g, '_');
    return safe.length > 0 ? safe : 'source';
  }

  private fileNameFromUri(uri: string, index: number): string {
    const withoutQuery = uri.split('?')[0].split('#')[0];
    const encoded = withoutQuery.substring(withoutQuery.lastIndexOf('/') + 1);
    let decoded = encoded;
    try {
      decoded = decodeURIComponent(encoded);
    } catch (_) {
      decoded = encoded;
    }
    const safe = decoded.replace(/[^a-zA-Z0-9._-]/g, '_');
    return `${index + 1}_${safe.length > 0 ? safe : 'plugin.js'}`;
  }
}
