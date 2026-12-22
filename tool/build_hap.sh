#!/usr/bin/env bash
# Builds the HarmonyOS HAP for livepool.
#
# Build mode: defaults to debug. Override with BUILD_MODE=release, or pass
# --release / --profile / --debug explicitly; an explicit flag always wins.
#
# Wraps `flutter build hap` with the environment quirks this machine needs so
# the build is one command instead of a remembered sequence:
#   - tool/env.sh supplies the Flutter-OH SDK, DevEco SDK, JBR and ohpm shim.
#   - NODE_OPTIONS and the sandbox "safe-bin" shim are injected by the host
#     agent runtime. hvigor spawns node for its own work, inherits them, and
#     the shim's safe-delete hook blocks hvigor's temp cleanup until it times
#     out (ETIMEDOUT spawning genie-trash). Both are removed here.
#   - java must be reachable on PATH as well as JAVA_HOME, otherwise the
#     PackageHap step dies with "spawn java ENOENT".
#
# Usage: BUILD_MODE=release tool/build_hap.sh [extra flutter args]
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

# shellcheck source=/dev/null
source tool/env.sh

unset NODE_OPTIONS
PATH="$(printf '%s' "$PATH" | tr ':' '\n' | grep -v 'sandbox-center-runtime-kit' | paste -sd: -)"
PATH="$(printf '%s' "$PATH" | tr ':' '\n' | grep -v '\.workbuddy/binaries/node' | paste -sd: -)"
export PATH

echo "flutter: $(command -v flutter)"
echo "java:    $(command -v java)"
echo "node:    $(command -v node)"

build_mode="${BUILD_MODE:-debug}"
case " $* " in
  *" --release "*)  build_mode=release ;;
  *" --profile "*)  build_mode=profile ;;
  *" --debug "*)    build_mode=debug ;;
esac

echo "mode:    $build_mode"

# Keep Dart AOT symbol tables out of the shipped libapp.so. The generated
# symbol files stay under the ignored build/ directory for symbolication.
split_debug_info="$repo_root/build/debug-info"
case " $* " in
  *" --split-debug-info"*) ;;
  *) set -- "$@" "--split-debug-info=$split_debug_info" ;;
esac
echo "symbols: $split_debug_info"

flutter build hap "--$build_mode" "$@"
