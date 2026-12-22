#!/usr/bin/env bash
# 提交暂存区改动到仓库，并按需交互式修改版本号、构建并发布鸿蒙 Release 包。
#
# 用法：
#   tool/commit_and_release.sh                 # 交互式
#   tool/commit_and_release.sh "提交说明"      # 直接使用给定提交说明
#
# 说明：
#   - 只提交暂存区（git add 过）的改动，不会自动 add 未暂存文件。
#   - 版本号会同步更新 pubspec.yaml、ohos/AppScope/app.json5 与关于页兜底版本常量。
#   - Release 包统一使用 `BUILD_MODE=release` 构建，上传未签名 HAP 资产。
#   - 依赖：git、gh（已登录且有 repo 权限）、Flutter-OH SDK（见 tool/env.sh）。
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

say() { printf '%s\n' "$*"; }
die() { printf '错误：%s\n' "$*" >&2; exit 1; }

# confirm "提示" [默认值 N|Y]
confirm() {
  local prompt="$1" default="${2:-N}" hint ans
  if [ "$default" = "Y" ]; then hint="[Y/n]"; else hint="[y/N]"; fi
  while true; do
    read -r -p "$prompt $hint " ans || ans=""
    ans="${ans:-$default}"
    case "$ans" in
      y|Y|yes|YES) return 0 ;;
      n|N|no|NO) return 1 ;;
      *) say "请输入 y 或 n。" ;;
    esac
  done
}

push_current() {
  local branch
  branch="$(git rev-parse --abbrev-ref HEAD)"
  say "推送到 origin/$branch ..."
  if ! git push origin HEAD; then
    say "普通推送失败，尝试 HTTP/1.1 重试..."
    git -c http.version=HTTP/1.1 push origin HEAD
  fi
}

# 从 RELEASE_NOTES_OHOS.md 提取指定版本的段落（到下一个 "## v" 之前）
extract_notes() {
  local ver="$1"
  awk -v ver="$ver" '
    BEGIN { target = "## v" ver }
    {
      if (substr($0, 1, length(target)) == target) {
        c = substr($0, length(target) + 1, 1)
        if (c == "" || c !~ /[0-9.]/) found = 1
      } else if (found && substr($0, 1, 4) == "## v") {
        exit
      }
      if (found) print
    }
  ' RELEASE_NOTES_OHOS.md
}

# ---------------------------------------------------------------- 1. 提交暂存区
if git diff --cached --quiet; then
  say "暂存区没有待提交的改动。"
  git status -sb | head -20
  exit 0
fi

say "即将提交以下暂存区改动："
git diff --cached --stat
say ""

commit_msg="${1:-}"
if [ -z "$commit_msg" ]; then
  read -r -p "请输入提交说明: " commit_msg || true
fi
[ -n "$commit_msg" ] || die "提交说明不能为空。"

git commit -m "$commit_msg"
push_current

if ! git diff --quiet || [ -n "$(git ls-files --others --exclude-standard)" ]; then
  say "提示：工作区还有未暂存的改动，本次未提交："
  git status -s | head -10
fi

# ---------------------------------------------------------------- 2. 读取当前版本
pubspec_version="$(awk '/^version:[[:space:]]*/{print $2; exit}' pubspec.yaml)"
cur_name="${pubspec_version%%+*}"
cur_build=""
case "$pubspec_version" in
  *+*) cur_build="${pubspec_version#*+}" ;;
esac
app_name="$(sed -n 's/.*"versionName"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' ohos/AppScope/app.json5 | head -1)"
app_code="$(sed -n 's/.*"versionCode"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' ohos/AppScope/app.json5 | head -1)"
[ -n "$cur_name" ] || die "无法从 pubspec.yaml 读取版本号。"
[ -n "$cur_build" ] || cur_build="${app_code:-1}"

version_changed=0
new_name="$cur_name"
new_build="$cur_build"

# ---------------------------------------------------------------- 3. 询问改版本
if confirm "当前版本为 ${cur_name}（versionCode ${cur_build}），是否需要修改版本号？" N; then
  IFS=. read -r v_major v_minor v_patch <<< "$cur_name"
  v_major="${v_major:-1}"; v_minor="${v_minor:-0}"; v_patch="${v_patch:-0}"
  suggested="${v_major}.${v_minor}.$((v_patch + 1))"
  next_code=$((cur_build + 1))

  while true; do
    read -r -p "请输入新版本号（x.y.z，直接回车使用 ${suggested}）: " new_name || true
    new_name="${new_name:-$suggested}"
    if printf '%s' "$new_name" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(\+[0-9]+)?$'; then
      break
    fi
    say "版本号格式不正确，示例：${suggested}"
  done

  case "$new_name" in
    *+*)
      new_build="${new_name#*+}"
      new_name="${new_name%%+*}"
      ;;
    *)
      new_build="$next_code"
      ;;
  esac

  if [ "$new_name" = "$cur_name" ] && [ "$new_build" = "$cur_build" ]; then
    say "版本号未变化，跳过版本提交。"
  else
    sed -i.bak "s/^version:.*/version: ${new_name}+${new_build}/" pubspec.yaml
    rm -f pubspec.yaml.bak
    sed -i.bak -E "s/(\"versionCode\"[[:space:]]*:[[:space:]]*)[0-9]+/\1${new_build}/" ohos/AppScope/app.json5
    sed -i.bak -E "s/(\"versionName\"[[:space:]]*:[[:space:]]*\")[^\"]*\"/\1${new_name}\"/" ohos/AppScope/app.json5
    rm -f ohos/AppScope/app.json5.bak
    sed -i.bak -E "s/(static const String harmonyVersion = ')[^']*'/\1${new_name}'/" lib/core/release/version_util.dart
    sed -i.bak -E "s/(static const int harmonyBuildNumber = )[0-9]+/\1${new_build}/" lib/core/release/version_util.dart
    rm -f lib/core/release/version_util.dart.bak

    say "版本已更新为 ${new_name}（versionCode ${new_build}）。"
    git add pubspec.yaml ohos/AppScope/app.json5 lib/core/release/version_util.dart
    git commit -m "chore: 发布 v${new_name}"
    version_changed=1
    push_current
  fi
fi

# ---------------------------------------------------------------- 4. 询问发 Release
if ! confirm "是否构建并发布 v${new_name} 的 Release 包（BUILD_MODE=release）？" N; then
  say "已跳过 Release 发布。"
  exit 0
fi

work_dir="$(mktemp -d)"
cleanup() { rm -rf "$work_dir"; }
trap cleanup EXIT

# ---------------------------------------------------------------- 5. 准备更新说明
section_file="$work_dir/release_section.md"
notes_file="$work_dir/release_body.md"
extract_notes "$new_name" > "$section_file"

if [ ! -s "$section_file" ]; then
  say "RELEASE_NOTES_OHOS.md 中还没有 v${new_name} 的更新说明。"
  say "请输入本次更新要点（每行一条，直接回车结束；留空则使用默认说明）："
  notes_lines=""
  while IFS= read -r line; do
    [ -z "$line" ] && break
    case "$line" in
      -*) notes_lines="${notes_lines}${line}"$'\n' ;;
      *) notes_lines="${notes_lines}- ${line}"$'\n' ;;
    esac
  done
  [ -n "$notes_lines" ] || notes_lines=$'- 更新内容详见提交记录\n'

  {
    printf '## v%s（%s）\n\n' "$new_name" "$(date +%F)"
    printf '### 变更\n\n'
    printf '%s' "$notes_lines"
  } > "$section_file"

  notes_file_tmp="$work_dir/RELEASE_NOTES_OHOS.md"
  awk -v secfile="$section_file" '
    BEGIN { inserted = 0 }
    {
      if (!inserted && $0 ~ /^## v/) {
        while ((getline l < secfile) > 0) print l
        print ""
        inserted = 1
      }
      print
    }
    END {
      if (!inserted) {
        print ""
        while ((getline l < secfile) > 0) print l
      }
    }
  ' RELEASE_NOTES_OHOS.md > "$notes_file_tmp"
  mv "$notes_file_tmp" RELEASE_NOTES_OHOS.md

  git add RELEASE_NOTES_OHOS.md
  git commit -m "docs: 补充 v${new_name} 更新说明"
  push_current
fi

cp "$section_file" "$notes_file"
if grep -qi 'angel' "$notes_file"; then
  die "更新说明包含内部插件相关条目，请先从 RELEASE_NOTES_OHOS.md 中移除后再发布。"
fi
if ! grep -q '未签名' "$notes_file"; then
  {
    printf '\n> 本 Release 提供的 HAP 为未签名包（release 模式构建），下载后需自行签名再安装。\n'
  } >> "$notes_file"
fi

# ---------------------------------------------------------------- 6. 构建 release HAP
say ""
say "开始构建 release HAP：BUILD_MODE=release bash tool/build_hap.sh"
dirty_before="$work_dir/dirty_before.txt"
git diff --name-only > "$dirty_before"

BUILD_MODE=release bash tool/build_hap.sh

# 还原构建过程改动、但构建前并未修改的已跟踪文件（如 pubspec.lock、vendor/*）
while IFS= read -r f; do
  [ -z "$f" ] && continue
  if ! grep -qxF "$f" "$dirty_before"; then
    say "还原构建副作用文件：$f"
    git checkout -- "$f"
  fi
done < <(git diff --name-only)

hap_src="ohos/entry/build/default/outputs/default/entry-default-unsigned.hap"
if [ ! -f "$hap_src" ]; then
  hap_src="$(find ohos/entry/build -name 'entry-default-unsigned.hap' -print -quit 2>/dev/null || true)"
fi
[ -n "$hap_src" ] && [ -f "$hap_src" ] || die "未找到未签名 HAP 构建产物，构建可能失败。"

asset_name="LivePool-${new_name}-unsigned.hap"
asset_path="$work_dir/$asset_name"
cp "$hap_src" "$asset_path"
asset_size="$(du -h "$asset_path" | awk '{print $1}')"
say "构建产物：$asset_name（$asset_size）"

# ---------------------------------------------------------------- 7. 创建/更新 GitHub Release
tag="v${new_name}"
if gh release view "$tag" >/dev/null 2>&1; then
  if ! confirm "Release ${tag} 已存在，是否覆盖上传安装包并更新说明？" N; then
    mkdir -p build/release_assets
    cp "$asset_path" "build/release_assets/$asset_name"
    say "已跳过发布，构建产物已保留：build/release_assets/$asset_name"
    exit 0
  fi
  gh release upload "$tag" "$asset_path" --clobber
  gh release edit "$tag" --notes-file "$notes_file"
else
  if git rev-parse -q --verify "refs/tags/${tag}" >/dev/null 2>&1; then
    say "标签 ${tag} 已存在，指向 $(git rev-parse --short "${tag}^{commit}")。"
  else
    git tag -a "$tag" -m "LivePool ${new_name}"
  fi
  say "推送标签 ${tag} ..."
  if ! git push origin "refs/tags/${tag}"; then
    git -c http.version=HTTP/1.1 push origin "refs/tags/${tag}"
  fi
  gh release create "$tag" "$asset_path" --verify-tag \
    --title "LivePool ${new_name}" --notes-file "$notes_file"
fi

release_url="$(gh release view "$tag" --json url -q .url 2>/dev/null || true)"
say ""
say "发布完成：${release_url:-https://github.com/YANGYBoom/LivePool/releases/tag/${tag}}"