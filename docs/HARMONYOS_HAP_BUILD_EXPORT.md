# HarmonyOS HAP 打包与导出指南

> 适用对象：本仓库（`LivePool`）的鸿蒙 NEXT 移植分支。
> 目标：从一台已装好工具链的机器上，把应用打成 `.hap`，导出到任意位置，并安装验证。

## 0. 五分钟快速版

```bash
cd /Users/2y/Desktop/AI/LivePool

# 打包（debug 自测；对外分发换 release）
BUILD_MODE=debug bash tool/build_hap.sh

# 导出到桌面，带时间戳避免覆盖
cp build/ohos/hap/entry-default-signed.hap ~/Desktop/livepool-$(date +%Y%m%d-%H%M).hap

# 安装（先 hdc list targets 确认设备）
/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc \
  -t 127.0.0.1:5555 install -r build/ohos/hap/entry-default-signed.hap
```

下面是要点展开。

---

## 1. 前置条件

| 依赖 | 说明 | 本机位置 / 检查方式 |
| --- | --- | --- |
| Flutter-OH | 鸿蒙适配版 Flutter（不是官方 flutter） | `../flutter_flutter_ohos/bin/flutter`，脚本里由 `FLUTTER_OHOS_ROOT` 指定 |
| DevEco Studio | 提供 HarmonyOS SDK、JBR、hvigor、hdc | `/Applications/DevEco-Studio.app/Contents` |
| HarmonyOS SDK | 编译与签名所需 | `.../Contents/sdk`（`DEVECO_SDK_HOME` / `HOS_SDK_HOME`） |
| JDK | 用 DevEco 自带 JBR 最稳 | `.../Contents/jbr/Contents/Home` |
| ohpm | 包管理器，脚本用 `ohpmBin` 指定 | `.../Contents/tools/ohpm/bin/ohpm` |
| 签名材料 | 默认调试签名由 DevEco 生成 | `~/.ohos/config/`（`*.p12` / `*.cer` / `*.p7b`） |
| 设备 | 真机开启开发者模式，或本地模拟器 | `hdc list targets` 能看到序列号 |

这些路径都集中在 [tool/env.sh](../tool/env.sh) 里，换机器只改这一个文件或导出同名环境变量即可：

```bash
export FLUTTER_OHOS_ROOT="/path/to/flutter_flutter_ohos"
export DEVECO_SDK_HOME="/path/to/DevEco Studio/Contents/sdk"
export HOS_SDK_HOME="$DEVECO_SDK_HOME"
export JAVA_HOME="/path/to/DevEco Studio/Contents/jbr/Contents/Home"
export ohpmBin="/path/to/ohpm"
```

环境自检：

```bash
source tool/env.sh
which flutter   # 必须是 flutter_flutter_ohos/bin/flutter
which java      # 必须是 DevEco 的 jbr
which node      # DevEco 自带 node
```

---

## 2. 打包

### 2.1 用仓库脚本（推荐）

```bash
cd /Users/2y/Desktop/AI/LivePool

BUILD_MODE=debug   bash tool/build_hap.sh    # 日常自测
BUILD_MODE=profile bash tool/build_hap.sh    # AOT 编译，接近 release 速度，保留 DevTools
BUILD_MODE=release bash tool/build_hap.sh    # 正式分发
```

要点：

- 不传 `BUILD_MODE` 时默认 `debug`；也可直接加 `--release` / `--profile` / `--debug`，显式参数优先。
- 脚本会把额外参数透传给 `flutter build hap`，例如：

  ```bash
  BUILD_MODE=profile bash tool/build_hap.sh --dart-define=PL_TRACE=true
  ```

  其中 `PL_TRACE=true` 打开内部诊断日志，排查播放/网络问题时可临时使用。

- 脚本内部做了几件“少记一堆环境变量”的事（见 [tool/build_hap.sh](../tool/build_hap.sh)）：
  1. `source tool/env.sh` 配好 Flutter-OH、DevEco SDK、JBR、ohpm、国内镜像；
  2. 清掉宿主机注入的 `NODE_OPTIONS`，并从 `PATH` 里剔除会拖慢 hvigor 的 shim 目录；
  3. 保证 `java` 既在 `JAVA_HOME` 也在 `PATH`（否则 PackageHap 阶段报 `spawn java ENOENT`）；
  4. 最后执行 `flutter build hap --<mode> "$@"`。

### 2.2 三种模式怎么选

| 模式 | 编译方式 | 典型体积 | 适用场景 | 能否 DevTools |
| --- | --- | --- | --- | --- |
| `debug` | JIT + 全部断言 | ~250–290 MB | 改代码后本机自测 | 可以 |
| `profile` | AOT | 明显更小 | 验证滚动/播放性能，保留诊断能力 | 可以 |
| `release` | AOT + 混淆裁剪 | 最小 | 对外分发、上架 | 不可以 |

> debug 包体积大且带 JIT，滑动列表可能明显偏慢；这是包本身的性质，不是应用性能问题。要看真实性能请用 `profile` 或 `release`。

### 2.3 等价的手动命令

不想用脚本时：

```bash
cd /Users/2y/Desktop/AI/LivePool
source tool/env.sh
flutter build hap --release
```

前提是 `env.sh` 里的路径与你的机器一致，并且 `PATH` 里有 `java`、`node`、`ohpm`。手工执行时若遇到 `No Hmos SDK found`，就是 `HOS_SDK_HOME` 没设置：

```bash
HOS_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk \
  ../flutter_flutter_ohos/bin/flutter build hap --release
```

### 2.4 Windows 下的辅助脚本

仓库还保留了 Windows 场景的批处理（路径为原作者机器示例，使用前先改）：

- `build_hap.cmd [debug|release|profile|verbose]`：带 `pause`，适合双击；
- `build_now.cmd [profile|debug|release] [trace]`：无交互，日志写入 `build_now.log`，默认 `profile`。

---

## 3. 产物在哪里

一次构建会产生两份同名 HAP：

| 路径 | 说明 |
| --- | --- |
| `build/ohos/hap/entry-default-signed.hap` | **Flutter 汇总产物，导出/安装用这个** |
| `ohos/entry/build/default/outputs/default/entry-default-signed.hap` | hvigor 原始产物（更大，含中间内容） |
| `ohos/entry/build/default/outputs/default/entry-default-unsigned.hap` | 未签名包，仅用于二次签名 |
| `ohos/entry/build/default/outputs/default/*.hqf` | 快速修复（quickfix）产物，一般用不到 |

确认产物：

```bash
ls -lh build/ohos/hap/
# -rw-r--r--  ...  entry-default-signed.hap
```

**注意**：debug / profile / release 都输出到同一个文件名，后一次构建会覆盖前一次。打完一个先改名保存，或立刻导出。

---

## 4. 导出

### 4.1 复制到桌面（带时间戳，避免覆盖）

```bash
cd /Users/2y/Desktop/AI/LivePool

STAMP=$(date +%Y%m%d-%H%M)
cp build/ohos/hap/entry-default-signed.hap ~/Desktop/livepool-${STAMP}.hap
```

### 4.2 生成校验值并压缩分发

```bash
cd ~/Desktop
shasum -a 256 livepool-${STAMP}.hap > livepool-${STAMP}.hap.sha256
zip -q livepool-${STAMP}.zip livepool-${STAMP}.hap livepool-${STAMP}.hap.sha256
```

对方拿到后校验：

```bash
shasum -a 256 -c livepool-20261211-1500.hap.sha256
```

### 4.3 直接从 Finder 取

产物就是普通文件，也可以在 Finder 中打开 `build/ohos/hap/` 直接拖走。`.hap` 本质是 zip 结构，必要时可解压查看内部 `module.json`、`resources.index` 与 `libs/`：

```bash
unzip -l build/ohos/hap/entry-default-signed.hap | head -30
```

---

## 5. 安装、启动与日志

本机 hdc 路径：

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
```

| 操作 | 命令 |
| --- | --- |
| 查看设备 | `$HDC list targets` |
| 安装/覆盖安装 | `$HDC -t <设备> install -r build/ohos/hap/entry-default-signed.hap` |
| 卸载 | `$HDC -t <设备> uninstall com.purelive.pure_live` |
| 启动 | `$HDC -t <设备> shell aa start -b com.purelive.pure_live -a EntryAbility` |
| 停止 | `$HDC -t <设备> shell aa force-stop com.purelive.pure_live` |
| 确认已安装版本 | `$HDC -t <设备> shell bm dump -n com.purelive.pure_live | grep version` |
| 看日志 | `$HDC hilog | grep -i livepool` |

设备号可以是 `127.0.0.1:5555` 这样的模拟器地址，也可以是真机序列号；只有一台设备时可省略 `-t`。

---

## 6. 改版本号再打包

鸿蒙包的版本在 [ohos/AppScope/app.json5](../ohos/AppScope/app.json5)：

```json5
{
  "app": {
    "bundleName": "com.purelive.pure_live",
    "versionCode": 1200000,   // 整数，升级判断用，必须递增
    "versionName": "1.2.0"    // 展示给用户看的版本号
  }
}
```

构建时 Flutter 会把这些值写进 `ohos/local.properties`（`flutter.versionName` / `flutter.versionCode`），并同步到 `pubspec.yaml` 对应的版本体系。发布前建议：

1. 同时递增 `versionCode` 与 `versionName`；
2. 同步 `pubspec.yaml` 的 `version:`、`assets/version.json` 与 Release Notes；
3. 重新打包并用 `bm dump` 核对设备上装的是新版本。

---

## 7. 签名

### 7.1 当前状态

`ohos/build-profile.json5` 里 `signingConfig: 'default'` 没有在仓库内配置具体证书，实际依赖 DevEco 在本机生成的**默认调试签名**（材料在 `~/.ohos/config/`）。因此：

- 打出来的 `entry-default-signed.hap` 能直接装到**本机已授权的调试设备**；
- 拷到别的设备/别人的机器上，通常会被拒装。

### 7.2 配置正式签名

1. 打开 DevEco Studio → `File > Open` 选择 `LivePool/ohos`；
2. `File > Project Structure > Signing Configs`，勾选 `Automatically generate signature` 或手工填入：
   - `.p12` 密钥库 + 密码/别名；
   - `.cer` 证书；
   - `.p7b` Profile。
3. 保存后 `ohos/build-profile.json5` 会写入 `signingConfigs` 段（含 `material` 路径），该文件与证书属于私密材料，**不要提交到仓库**。
4. 重新执行 `BUILD_MODE=release bash tool/build_hap.sh`。

正式包还需要在 AGC（AppGallery Connect）创建应用并申请发布证书；调试证书只能用于调试设备。

### 7.3 签名相关常见报错

| 报错 | 原因 | 处理 |
| --- | --- | --- |
| `9568289 ... install failed due to grant request permissions failed` | 设备未授权或证书与设备不匹配 | 用 DevEco 重新自动生成调试签名，或登记设备 UDID |
| `failed to verify signature` / `code: 9568320` | HAP 签名与安装设备不匹配 | 换成对应设备的签名材料重打 |
| `The signing profile is invalid` | `.p7b` 过期或包名不一致 | 重新申请 Profile，确认 `bundleName` 一致 |

---

## 8. 用 DevEco Studio 出包（不用命令行）

1. DevEco 打开 `LivePool/ohos` 工程；
2. 先让 Flutter 侧生成资源（否则 `flutter_assets` 可能是旧的）：在 `LivePool` 下执行一次 `BUILD_MODE=release bash tool/build_hap.sh`，或 `flutter build hap --release`；
3. DevEco 菜单 `Build > Build Hap(s)/APP(s) > Build Hap(s)`；
4. 产物在 `ohos/entry/build/default/outputs/default/`。

> 只走 DevEco 而不先跑 Flutter 构建，打出来的包可能缺少最新的 Dart 代码或 `flutter_assets`，因此推荐以 `tool/build_hap.sh` 为准。

---

## 9. 常见问题排查

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| `[!] No Hmos SDK found` | `HOS_SDK_HOME` 未设置 | `export HOS_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk`，或直接用 `tool/build_hap.sh` |
| `command not found: flutter` | PATH 里是官方 flutter 或没有 Flutter-OH | `source tool/env.sh` 后再执行；确认 `which flutter` 指向 `flutter_flutter_ohos` |
| `spawn java ENOENT` | `java` 只在 `JAVA_HOME`，不在 `PATH` | `export PATH="$JAVA_HOME/bin:$PATH"` |
| hvigor 卡住并在 `genie-trash` / 临时清理上超时 | 继承了宿主注入的 `NODE_OPTIONS` 与安全删除 shim | 用 `tool/build_hap.sh`（它会清掉），或手动 `unset NODE_OPTIONS` 并剔除对应 PATH 项 |
| 构建成功但界面还是旧代码 | 只跑了 DevEco 的 assembleHap，没跑 Flutter 构建 | 先 `bash tool/build_hap.sh` 生成新的 `flutter_assets` |
| 包体积特别大（200 MB+） | debug 包带 JIT 和未裁剪资源 | 换 `profile` / `release` |
| 安装报“签名不一致” | 设备上已装同包名的不同签名版本 | 先 `uninstall com.purelive.pure_live` 再装 |
| 构建中途被中断后报奇怪错误 | hvigor 增量状态损坏 | 删除 `ohos/entry/build` 与 `ohos/.hvigor` 后重试（不要随手 `flutter clean` 整个工程） |

日志定位：构建失败时按输出提示加 `-v`：

```bash
BUILD_MODE=debug bash tool/build_hap.sh -v 2>&1 | tee /tmp/hap-build.log
```

---

## 10. 发布前检查清单

- [ ] `git status` 干净，或明确记录本次未提交改动；
- [ ] `versionCode` / `versionName` 已递增，`pubspec.yaml`、`assets/version.json`、Release Notes 同步；
- [ ] `flutter analyze` 与受影响测试通过；
- [ ] 用 `release`（或 `profile`）模式构建，而非 debug；
- [ ] HAP 已导出到独立目录，并生成 `.sha256`；
- [ ] 在目标设备上 `install -r` 后能启动、首页正常、播放与站点图标库等本次改动点可用；
- [ ] 记录产物绝对路径、大小与 SHA-256，便于回溯。

---

## 附：关键路径速查

```
tool/env.sh                              构建环境变量（换机器只改这里）
tool/build_hap.sh                        打包入口（debug/profile/release）
build/ohos/hap/entry-default-signed.hap  导出/安装用的 HAP
ohos/AppScope/app.json5                  bundleName / versionCode / versionName
ohos/build-profile.json5                 SDK 版本、buildModeSet、签名配置
ohos/local.properties                    Flutter 构建写入的本地路径与版本
```
