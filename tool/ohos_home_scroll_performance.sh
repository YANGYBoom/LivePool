#!/usr/bin/env bash
# 鸿蒙首页滚动性能基线（#7）：hdc + hilog 采集冷启动首屏耗时与 PLFRAME 掉帧率。
#
# 默认流程：
#   1. 以 --dart-define=PL_FRAME_STATS=true 构建 release HAP（可用 --skip-build 跳过）
#   2. 覆盖安装并冷启动应用，解析 hilog 的进程创建 → first-frame fired 首屏耗时
#   3. 在首页网格执行上下滑手势，采集 [PLFRAME] 每 90 帧窗口的 build/raster/jank
#   4. 输出 report.json + report.md 到 build/perf/ohos-home-scroll-*，可用
#      --docs-report <path> 归档一份 Markdown 报告到 docs/
#
# 注意：FrameStats 只在编译期开关 PL_FRAME_STATS=true 时输出日志；正式发布包
# 不包含该开关。模拟器固定 60 Hz，结果只作为回归基线，不等同于真机 LTPO 结论。
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HDC="${HDC:-/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc}"
PACKAGE="com.livepool.live_pool"
ABILITY="EntryAbility"
TARGET="${TARGET:-}"
SWIPES=12
SKIP_BUILD=0
OUT_DIR=""
DOCS_REPORT=""
SCREEN_WIDTH=1320
SCREEN_HEIGHT=2856
HAP=""

usage() {
  sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  cat <<'EOF'

选项:
  --target <id>           hdc 目标（默认优先 127.0.0.1:5555，否则取第一个在线设备）
  --swipes <n>            首页滚动手势次数（默认 12，上下交替）
  --skip-build            跳过构建，直接使用现有 HAP
  --hap <path>            指定 HAP 路径（默认 build/ohos/hap/entry-default-signed.hap）
  --out-dir <dir>         原始日志与 JSON 输出目录（默认 build/perf/ohos-home-scroll-<时间>）
  --docs-report <path>    归档 Markdown 报告路径（相对仓库根或绝对路径），如 docs/24-xxx.md
  --screen-width <px>     设备逻辑屏宽（默认 1320，按实际屏幕调整）
  --screen-height <px>    设备逻辑屏高（默认 2856，按实际屏幕调整）
  -h, --help              显示本帮助
EOF
}

die() { echo "错误: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target) TARGET="${2:-}"; shift 2 ;;
    --swipes) SWIPES="${2:-}"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --hap) HAP="${2:-}"; shift 2 ;;
    --out-dir) OUT_DIR="${2:-}"; shift 2 ;;
    --docs-report) DOCS_REPORT="${2:-}"; shift 2 ;;
    --screen-width) SCREEN_WIDTH="${2:-}"; shift 2 ;;
    --screen-height) SCREEN_HEIGHT="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数: $1（--help 查看用法）" ;;
  esac
done

[[ -x "$HDC" ]] || die "找不到可执行 hdc：$HDC（可用 HDC=... 指定）"
[[ "$SWIPES" =~ ^[0-9]+$ && "$SWIPES" -gt 0 ]] || die "--swipes 需要正整数"
[[ "$SCREEN_WIDTH" =~ ^[0-9]+$ && "$SCREEN_HEIGHT" =~ ^[0-9]+$ ]] || die "屏幕尺寸需要正整数"

if [[ -z "$TARGET" ]]; then
  targets="$("$HDC" list targets 2>/dev/null | tr -d '\r' | grep -v '^\[Empty\]$' | awk 'NF {print $1}')"
  [[ -n "$targets" ]] || die "没有在线 hdc 目标；请先启动模拟器/连接真机（hdc list targets）"
  if printf '%s\n' "$targets" | grep -qx '127.0.0.1:5555'; then
    TARGET='127.0.0.1:5555'
  else
    TARGET="$(printf '%s\n' "$targets" | head -n 1)"
  fi
fi

if [[ -z "$OUT_DIR" ]]; then
  OUT_DIR="$repo_root/build/perf/ohos-home-scroll-$(date +%Y%m%d-%H%M%S)"
fi
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
[[ -n "$HAP" ]] || HAP="$repo_root/build/ohos/hap/entry-default-signed.hap"

hdc_shell() { "$HDC" -t "$TARGET" shell "$1"; }

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "[1/5] 构建 release HAP（PL_FRAME_STATS=true）..."
  (
    cd "$repo_root"
    env -u NODE_OPTIONS BUILD_MODE=release bash tool/build_hap.sh --dart-define=PL_FRAME_STATS=true
  ) > "$OUT_DIR/build.log" 2>&1 || {
    tail -n 60 "$OUT_DIR/build.log" >&2 || true
    die "构建失败，日志: $OUT_DIR/build.log"
  }
else
  echo "[1/5] 跳过构建（使用现有 HAP）"
fi
[[ -f "$HAP" ]] || die "找不到 HAP：$HAP"

echo "[2/5] 安装 HAP 到 $TARGET ..."
"$HDC" -t "$TARGET" install -r "$HAP" > "$OUT_DIR/install.txt" 2>&1 || {
  cat "$OUT_DIR/install.txt" >&2 || true
  die "安装失败"
}
if ! grep -qi 'success' "$OUT_DIR/install.txt"; then
  cat "$OUT_DIR/install.txt" >&2 || true
  die "安装输出未包含 success"
fi

hap_sha256="$(shasum -a 256 "$HAP" 2>/dev/null | awk '{print $1}' || sha256sum "$HAP" | awk '{print $1}')"
hap_bytes="$(stat -f%z "$HAP" 2>/dev/null || stat -c%s "$HAP")"
year="$(hdc_shell 'date +%Y' | tr -d '\r')"
{
  echo "captured_at_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "repo_commit=$(git -C "$repo_root" rev-parse --short HEAD)"
  echo "hap=$HAP"
  echo "hap_sha256=$hap_sha256"
  echo "hap_bytes=$hap_bytes"
  echo "target=$TARGET"
  echo "model=$(hdc_shell 'param get const.product.model' | tr -d '\r')"
  echo "product=$(hdc_shell 'param get const.product.name' | tr -d '\r')"
  echo "os=$(hdc_shell 'param get const.ohos.fullname' | tr -d '\r')"
  echo "software=$(hdc_shell 'param get const.product.software.version' | tr -d '\r')"
  echo "screen=${SCREEN_WIDTH}x${SCREEN_HEIGHT}"
  echo "swipes=$SWIPES"
  echo "flutter_define=PL_FRAME_STATS=true"
} > "$OUT_DIR/device.txt"

echo "[3/5] 冷启动并在首页采集 hilog ..."
hdc_shell "aa force-stop $PACKAGE" >/dev/null 2>&1 || true
hdc_shell "hilog -r" >/dev/null 2>&1 || true
sleep 0.8

raw_log="$OUT_DIR/hilog.raw.log"
log_file="$OUT_DIR/hilog.filtered.log"
: > "$raw_log"
: > "$log_file"
# 直接后台运行 hdc（不套管道），清理时只需终止单个子进程；
# 抓完整 hdc 输出，结束后再在主机侧 grep 关键 tag，避免 DGLES 噪声进入仓库。
"$HDC" -t "$TARGET" shell hilog > "$raw_log" 2>/dev/null &
capture_pid=$!
stop_capture() {
  trap - EXIT INT TERM
  kill "$capture_pid" 2>/dev/null || true
  sleep 0.3
  kill -9 "$capture_pid" 2>/dev/null || true
  wait "$capture_pid" 2>/dev/null || true
  pkill -f "hdc -t $TARGET shell hilog" 2>/dev/null || true
}
trap stop_capture EXIT INT TERM
sleep 1.2
base_bytes="$(wc -c < "$raw_log" | tr -d ' ')"

launch_at="$(hdc_shell "date '+%m-%d %H:%M:%S'" | tr -d '\r')"
hdc_shell "aa start -a $ABILITY -b $PACKAGE" > "$OUT_DIR/launch.txt" 2>&1 || {
  cat "$OUT_DIR/launch.txt" >&2 || true
  die "启动应用失败"
}

# 等首帧日志出现（最多 15 秒），再给首页数据加载留出稳定时间。
first_frame_seen=0
for _ in $(seq 1 30); do
  # 不用 tail | grep -q：pipefail 下 grep 提前退出会让 tail 收到 SIGPIPE 误判失败。
  if tail -c "+$((base_bytes + 1))" "$raw_log" > "$OUT_DIR/wait.log" 2>/dev/null \
    && grep -q 'first-frame fired' "$OUT_DIR/wait.log"; then
    first_frame_seen=1
    break
  fi
  sleep 0.5
done
rm -f "$OUT_DIR/wait.log"
sleep 2.5
if [[ "$first_frame_seen" -eq 0 ]]; then
  echo "警告: 15 秒内未在 hilog 看到 first-frame fired，继续采集滚动样本" >&2
fi

# 首页网格中心区域上下交替滑动，坐标按逻辑屏比例计算。
x=$((SCREEN_WIDTH / 2))
y_far=$((SCREEN_HEIGHT * 42 / 100))
y_near=$((SCREEN_HEIGHT * 76 / 100))
: > "$OUT_DIR/swipes.txt"
for i in $(seq 1 "$SWIPES"); do
  if ((i % 2 == 1)); then
    y1="$y_near"; y2="$y_far"; direction="up"
  else
    y1="$y_far"; y2="$y_near"; direction="down"
  fi
  echo "$i $direction $x $y1 $x $y2 velocity=1200" >> "$OUT_DIR/swipes.txt"
  hdc_shell "uitest uiInput swipe $x $y1 $x $y2 1200" >/dev/null 2>&1 || true
  sleep 0.65
done
sleep 2.5

stop_capture
grep -E '\[PLFRAME\]|first-frame fired|first-frame callback|LivePoolLaunch|HitraceOption: FilterAppTrace com\.livepool\.live_pool|AppSpawnChild id' "$raw_log" > "$log_file" || true
echo "[4/5] 解析日志并生成报告 ..."

OUT_DIR="$OUT_DIR" \
LOG_FILE="$log_file" \
DOCS_REPORT="$DOCS_REPORT" \
REPO_ROOT="$repo_root" \
DEVICE_YEAR="$year" \
LAUNCH_AT="$launch_at" \
python3 - <<'PY'
import datetime as dt
import json
import os
import re
import shutil
from pathlib import Path

out_dir = Path(os.environ["OUT_DIR"])
log_path = Path(os.environ["LOG_FILE"])
repo_root = Path(os.environ["REPO_ROOT"])
docs_report = os.environ.get("DOCS_REPORT", "").strip()
year = int(os.environ["DEVICE_YEAR"] or dt.datetime.now().year)
launch_at = os.environ["LAUNCH_AT"].strip()

device = {}
for line in (out_dir / "device.txt").read_text(encoding="utf-8").splitlines():
    if "=" in line:
        k, v = line.split("=", 1)
        device[k] = v.strip()

try:
    launch_dt = dt.datetime.strptime(f"{year}-{launch_at}", "%Y-%m-%d %H:%M:%S")
except ValueError:
    launch_dt = dt.datetime.now().replace(microsecond=0)
threshold = launch_dt - dt.timedelta(milliseconds=300)

line_re = re.compile(r"^(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})\.(\d{3})\s+(\d+)\s+(\d+)\s+(\w)\s+(\S+):\s*(.*)$")
plframe_re = re.compile(
    r"\[PLFRAME\] frames=(\d+) "
    r"build avg=([\d.]+) p90=([\d.]+) max=([\d.]+) \| "
    r"raster avg=([\d.]+) p90=([\d.]+) max=([\d.]+) \| "
    r"span avg=([\d.]+) \| "
    r"jank=(\d+) \(([\d.]+)%\)"
)

def parse_line(raw):
    m = line_re.match(raw.rstrip("\r\n"))
    if not m:
        return None
    mo, da, hh, mm, ss, ms, pid, tid, level, tag, msg = m.groups()
    try:
        ts = dt.datetime(year, int(mo), int(da), int(hh), int(mm), int(ss), int(ms) * 1000)
    except ValueError:
        return None
    if ts < threshold:
        return None
    return {"ts": ts, "pid": int(pid), "tid": int(tid), "level": level, "tag": tag, "msg": msg}

records = []
for raw in log_path.read_text(encoding="utf-8", errors="replace").splitlines():
    rec = parse_line(raw)
    if rec:
        records.append(rec)
records.sort(key=lambda r: r["ts"])

# 1) 冷启动首屏：取应用主进程的 HitraceOption 作为进程创建起点。
process_start = None
app_pid = None
for rec in records:
    if "HitraceOption" in rec["tag"] and "FilterAppTrace com.livepool.live_pool " in rec["msg"]:
        process_start = rec
        app_pid = rec["pid"]
        break
if process_start is None:
    for rec in records:
        if "AppSpawnChild id" in rec["msg"] and "/appspawn/" in rec["tag"]:
            process_start = rec
            break

def rel_ms(ts):
    if process_start is None:
        return None
    return round((ts - process_start["ts"]).total_seconds() * 1000.0, 1)

launch_marks = []
if process_start is not None:
    for rec in records:
        if app_pid is not None and rec["pid"] != app_pid and "first-frame" in rec["msg"]:
            continue
        if "first-frame fired" in rec["msg"]:
            key = "first-frame fired"
        elif "first-frame callback" in rec["msg"]:
            key = "first-frame callback"
        elif "LivePoolLaunch: channel ready" in rec["msg"]:
            key = "channel ready"
        elif "LivePoolLaunch: dismiss received" in rec["msg"]:
            key = "dismiss received"
        else:
            continue
        if not any(m["stage"] == key for m in launch_marks):
            launch_marks.append({"stage": key, "offset_ms": rel_ms(rec["ts"])})

def stage_ms(stage):
    for m in launch_marks:
        if m["stage"] == stage:
            return m["offset_ms"]
    return None

first_frame_ms = stage_ms("first-frame fired")
if first_frame_ms is None:
    first_frame_ms = stage_ms("first-frame callback")

# 2) PLFRAME 窗口
started = False
windows = []
for rec in records:
    if "sampling started" in rec["msg"] and "[PLFRAME]" in rec["msg"]:
        started = True
        continue
    if "[PLFRAME]" not in rec["msg"]:
        continue
    m = plframe_re.search(rec["msg"])
    if not m:
        continue
    frames, b_avg, b_p90, b_max, r_avg, r_p90, r_max, s_avg, jank, jank_pct = m.groups()
    windows.append({
        "time": rec["ts"].strftime("%m-%d %H:%M:%S.%f")[:-3],
        "pid": rec["pid"],
        "frames": int(frames),
        "build_avg_ms": float(b_avg),
        "build_p90_ms": float(b_p90),
        "build_max_ms": float(b_max),
        "raster_avg_ms": float(r_avg),
        "raster_p90_ms": float(r_p90),
        "raster_max_ms": float(r_max),
        "span_avg_ms": float(s_avg),
        "jank": int(jank),
        "jank_pct": float(jank_pct),
    })

summary = None
excluded_first_window = len(windows) > 1
scroll_windows = windows[1:] if excluded_first_window else windows
if scroll_windows:
    total_frames = sum(w["frames"] for w in scroll_windows)
    total_jank = sum(w["jank"] for w in scroll_windows)
    def wavg(field):
        return round(sum(w[field] * w["frames"] for w in scroll_windows) / total_frames, 2)
    summary = {
        "windows": len(scroll_windows),
        "all_windows": len(windows),
        "excluded_first_window": excluded_first_window,
        "frames": total_frames,
        "build_avg_ms": wavg("build_avg_ms"),
        "build_p90_worst_ms": max(w["build_p90_ms"] for w in scroll_windows),
        "build_max_ms": max(w["build_max_ms"] for w in scroll_windows),
        "raster_avg_ms": wavg("raster_avg_ms"),
        "raster_p90_worst_ms": max(w["raster_p90_ms"] for w in scroll_windows),
        "raster_max_ms": max(w["raster_max_ms"] for w in scroll_windows),
        "span_avg_ms": wavg("span_avg_ms"),
        "jank": total_jank,
        "jank_pct": round(total_jank * 100.0 / total_frames, 2),
        "jank_budget_ms": 18.0,
        "sampling_started": started,
    }
    if excluded_first_window:
        first = windows[0]
        summary["first_window"] = {
            "frames": first["frames"],
            "build_avg_ms": first["build_avg_ms"],
            "raster_avg_ms": first["raster_avg_ms"],
            "jank": first["jank"],
            "jank_pct": first["jank_pct"],
        }

payload = {
    "device": device,
    "launch": {
        "process_start": process_start["ts"].strftime("%m-%d %H:%M:%S.%f")[:-3] if process_start else None,
        "app_pid": app_pid,
        "first_frame_ms": first_frame_ms,
        "marks": launch_marks,
    },
    "plframe": {"summary": summary, "windows": windows},
    "swipes": (out_dir / "swipes.txt").read_text(encoding="utf-8").splitlines(),
}
(out_dir / "report.json").write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

commit = device.get("repo_commit", "")
captured = device.get("captured_at_utc", "")
model = device.get("model", "")
os_name = device.get("os", "")
software = device.get("software", "")
screen = device.get("screen", "")
swipes = device.get("swipes", "")
hap_bytes = int(device.get("hap_bytes", "0") or 0)

md = []
md.append("# 鸿蒙首页滚动性能基线报告（#7）")
md.append("")
md.append(f"- 采集时间（UTC）：`{captured}`")
md.append(f"- 应用提交：`{commit}`（采集时 HEAD）")
md.append(f"- HAP：`{device.get('hap_sha256', '')}`，{hap_bytes / (1024 * 1024):.2f} MiB（`--dart-define=PL_FRAME_STATS=true` release）")
md.append(f"- 设备：`{model}` / `{os_name}` / `{software}`（target `{device.get('target', '')}`）")
md.append(f"- 逻辑屏：`{screen}`（模拟器固定 60 Hz，非真机 LTPO 结论）")
md.append(f"- 采集链路：`tool/ohos_home_scroll_performance.sh`（`hdc` + `hilog`）")
md.append("")
md.append("## 冷启动首屏耗时")
md.append("")
md.append("| 阶段 | 相对进程创建 |")
md.append("| --- | ---: |")
if process_start is not None:
    md.append(f"| 进程创建（`HitraceOption: FilterAppTrace com.livepool.live_pool`，PID {app_pid}） | 0 ms |")
else:
    md.append("| 进程创建 | 未采集到 |")
for mark in launch_marks:
    label = {
        "channel ready": "`LivePoolLaunch: channel ready`",
        "first-frame callback": "`XComFlutterOHOS_Native: first-frame callback`",
        "first-frame fired": "`XComFlutterOHOS_Native: first-frame fired`",
        "dismiss received": "`LivePoolLaunch: dismiss received`",
    }.get(mark["stage"], mark["stage"])
    md.append(f"| {label} | {mark['offset_ms']} ms |")
md.append("")
if first_frame_ms is not None:
    md.append(f"**首屏耗时（进程创建 → first-frame fired）：`{first_frame_ms} ms`。**")
else:
    md.append("**首屏耗时：本次未采集到 `first-frame fired` 日志。**")
md.append("")
md.append("> 口径：以 hilog 中应用主进程的 `HitraceOption: FilterAppTrace` 行为起点，到 `XComFlutterOHOS_Native: first-frame fired` 为终点；未计入 `aa start` 命令本身与进程启动前的系统耗时。")
md.append("")
md.append("## 首页滚动帧统计（`PLFRAME`，每 90 帧窗口）")
md.append("")
if windows:
    md.append("| 窗口 | 时间 | frames | build avg / p90 / max (ms) | raster avg / p90 / max (ms) | span avg (ms) | jank |")
    md.append("| ---: | --- | ---: | --- | --- | ---: | ---: |")
    for idx, w in enumerate(windows, 1):
        mark = "*" if idx == 1 and summary["excluded_first_window"] else ""
        md.append(
            f"| {idx}{mark} | {w['time']} | {w['frames']} | "
            f"{w['build_avg_ms']:.1f} / {w['build_p90_ms']:.1f} / {w['build_max_ms']:.1f} | "
            f"{w['raster_avg_ms']:.1f} / {w['raster_p90_ms']:.1f} / {w['raster_max_ms']:.1f} | "
            f"{w['span_avg_ms']:.1f} | {w['jank']} ({w['jank_pct']:.1f}%) |"
        )
    md.append("")
    if summary["excluded_first_window"]:
        fw = summary["first_window"]
        md.append(
            f"> 窗口 1（*）与冷启动/首页首屏加载帧重叠（build avg {fw['build_avg_ms']:.1f} ms，"
            f"raster avg {fw['raster_avg_ms']:.1f} ms，jank {fw['jank']} / {fw['frames']}），"
            "不计入下方首页滚动稳态汇总。"
        )
        md.append("")
    md.append("### 汇总（build / raster / jank）")
    md.append("")
    if summary["excluded_first_window"]:
        md.append(f"统计范围：窗口 2～{summary['all_windows']}（已剔除含启动帧的窗口 1）")
        md.append("")
    md.append(f"- 窗口数：`{summary['windows']}`，采样帧数：`{summary['frames']}`")
    md.append(f"- **build**：加权平均 `{summary['build_avg_ms']} ms`，最差窗口 p90 `{summary['build_p90_worst_ms']} ms`，单帧最大 `{summary['build_max_ms']} ms`")
    md.append(f"- **raster**：加权平均 `{summary['raster_avg_ms']} ms`，最差窗口 p90 `{summary['raster_p90_worst_ms']} ms`，单帧最大 `{summary['raster_max_ms']} ms`")
    md.append(f"- **span**：加权平均 `{summary['span_avg_ms']} ms`")
    md.append(f"- **jank**：`{summary['jank']} / {summary['frames']}`（`{summary['jank_pct']}%`），判定口径 `build + raster > {summary['jank_budget_ms']:.1f} ms`")
    md.append("")
    dominant = "build" if summary["build_avg_ms"] >= summary["raster_avg_ms"] else "raster"
    md.append(f"- 当前基线主导项：**{dominant}**（按加权平均耗时比较）；后续 01-12 弹幕层优化可复用本脚本以相同手势复测对照。")
else:
    md.append("未采集到 `[PLFRAME]` 窗口。请确认：")
    md.append("")
    md.append("1. HAP 使用 `--dart-define=PL_FRAME_STATS=true` 构建（不要加 `--skip-build` 使用普通 release HAP）；")
    md.append("2. 首页滚动期间确实产生了至少 90 帧；")
    md.append("3. 设备 hilog 能输出应用 `debugPrint` 日志。")
md.append("")
md.append("## 方法与限制")
md.append("")
md.append("- 手势：首页网格中心区域上下交替滑动（屏幕逻辑宽度 50%，纵向 76% ↔ 42%，velocity=1200），每次间隔约 0.65 s。")
md.append("- `FrameStats` 仅在 `PL_FRAME_STATS=true` 时编译进来，按 90 帧窗口统计；正式 release 包不含该开关，无运行时开销。")
md.append("- 首屏耗时为单次冷启动样本（`aa force-stop` 后 `aa start`）；模拟器冷启动波动较大，需多次采样时重复执行脚本对比。")
md.append("- 模拟器固定 60 Hz，不能代表真机 90/120 Hz 或温控降频场景；本报告用于同一设备/同一手势下的前后对照。")
md.append("- 原始报告 JSON 与过滤后的 hilog 位于构建目录 `build/perf/ohos-home-scroll-*/`（不纳入 Git）。")
md.append("")

report_md = "\n".join(md) + "\n"
(out_dir / "report.md").write_text(report_md, encoding="utf-8")

if docs_report:
    target = Path(docs_report)
    if not target.is_absolute():
        target = repo_root / target
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(report_md, encoding="utf-8")
    print(f"已归档 Markdown 报告: {target}")

print(f"报告目录: {out_dir}")
print(f"首屏耗时: {first_frame_ms} ms" if first_frame_ms is not None else "首屏耗时: 未采集到")
if summary:
    print(
        "PLFRAME: windows={windows} frames={frames} "
        "build avg={build_avg_ms}ms p90(worst)={build_p90_worst_ms}ms max={build_max_ms}ms | "
        "raster avg={raster_avg_ms}ms p90(worst)={raster_p90_worst_ms}ms max={raster_max_ms}ms | "
        "jank={jank} ({jank_pct}%)".format(**summary)
    )
else:
    print("PLFRAME: 未采集到窗口（检查是否使用 PL_FRAME_STATS=true 构建）")
    raise SystemExit(2)
PY
echo "[5/5] 完成"