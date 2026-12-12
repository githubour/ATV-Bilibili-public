#!/bin/bash
# ATV-Bilibili 单测唯一入口。
#
# 设备纪律：先记录目标模拟器在开工前是否已 Booted；测试由本脚本启动时，
# 无论成功、失败、Ctrl-C 或 TERM，都用 trap 在退出时 shutdown 这一台。
# 开工前已经 Booted 的设备视为别人的，复用但保持原状。
#
# 直接跑 `xcodebuild test` 会绕过这套收尾；命令行测试请只用本入口。

set -euo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [ -z "$ROOT" ]; then
  echo "✗ 必须在 ATV-Bilibili Git 工作树内运行" >&2
  exit 1
fi
cd "$ROOT"

. ./atv-env.sh
atv_env_load || exit 1
if ! atv_require ATV_TEST_SIMULATOR_ID "tvOS 测试模拟器的 UDID"; then
  echo "  修复: 在 $(atv_env_path) 里补一行 ATV_TEST_SIMULATOR_ID=\"<UDID>\"" >&2
  echo "  UDID 查法: xcrun simctl list devices" >&2
  exit 1
fi
SIMULATOR_ID="$ATV_TEST_SIMULATOR_ID"

QUIET=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --quiet)
      QUIET=1
      shift
      ;;
    --)
      shift
      break
      ;;
    *)
      break
      ;;
  esac
done

read_sim_meta() {
  local json
  json="$(xcrun simctl list -j devices available 2>/dev/null)" || return 1
  printf '%s' "$json" | ATV_UDID="$SIMULATOR_ID" python3 -c '
import json, os, sys

want = os.environ["ATV_UDID"].strip().upper()
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)

for devices in data.get("devices", {}).values():
    for dev in devices:
        if str(dev.get("udid", "")).upper() == want:
            print(dev.get("name", "?"), dev.get("state", "?"), sep="\t")
            sys.exit(0)
sys.exit(1)
'
}

SIM_META="$(read_sim_meta)" || {
  echo "✗ 测试设备 UDID 不可用：$SIMULATOR_ID" >&2
  echo "  它必须出现在 xcrun simctl list devices available 里；不回退到别的设备。" >&2
  exit 1
}
IFS=$'\t' read -r SIM_NAME SIM_STATE <<< "$SIM_META"

case "$SIM_STATE" in
  Booted)
    WAS_BOOTED=1
    ;;
  Shutdown)
    WAS_BOOTED=0
    ;;
  *)
    echo "✗ 测试设备当前状态为 $SIM_STATE，暂不启动测试：$SIMULATOR_ID" >&2
    exit 1
    ;;
esac

cleanup() {
  local status=$?
  local current_meta current_state

  trap - EXIT INT TERM
  if [ "$WAS_BOOTED" -eq 0 ]; then
    if current_meta="$(read_sim_meta)"; then
      IFS=$'\t' read -r _ current_state <<< "$current_meta"
      if [ "$current_state" = "Booted" ] || [ "$current_state" = "Booting" ]; then
        echo "[test] 关闭本次测试拉起的模拟器：$SIMULATOR_ID"
        xcrun simctl shutdown "$SIMULATOR_ID" >/dev/null 2>&1 || true
      fi
    else
      echo "[test] 警告：无法确认模拟器状态，未自动 shutdown：$SIMULATOR_ID" >&2
    fi
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [ "$WAS_BOOTED" -eq 1 ]; then
  echo "[test] 复用启动前已 Booted 的模拟器：${SIM_NAME} / ${SIMULATOR_ID}（结束后保持原状）"
else
  echo "[test] 使用测试前为 Shutdown 的模拟器：${SIM_NAME} / ${SIMULATOR_ID}（结束后自动关闭）"
fi

TEST_DD="${ATV_TEST_DERIVED_DATA:-.build/DerivedData-ATV-Bilibili}"
SPM_CACHE="${ATV_TEST_SPM_CACHE:-}"
DD_ROOT="$HOME/Library/Developer/Xcode/DerivedData"
if [ -L "$DD_ROOT" ]; then
  DD_ROOT="$(readlink "$DD_ROOT")"
fi
if [ -z "$SPM_CACHE" ] && [ -d "$DD_ROOT" ]; then
  SPM_CACHE="$(python3 - "$DD_ROOT" <<'PY'
import os, sys

root = sys.argv[1]
try:
    for name in os.listdir(root):
        if "ATV-Bilibili-" not in name:
            continue
        candidate = os.path.join(root, name, "SourcePackages")
        if os.path.isdir(candidate):
            print(candidate)
            break
except OSError:
    pass
PY
)"
fi

xcodebuild_args=(
  test
  -project ATV-Bilibili.xcodeproj
  -scheme ATV-Bilibili
  -destination "platform=tvOS Simulator,id=${SIMULATOR_ID}"
  -destination-timeout 60
  -derivedDataPath "$TEST_DD"
)
if [ -n "$SPM_CACHE" ] && [ -d "$SPM_CACHE" ]; then
  xcodebuild_args+=(
    -clonedSourcePackagesDirPath "$SPM_CACHE"
    -disableAutomaticPackageResolution
  )
fi
if [ "$QUIET" -eq 1 ]; then
  xcodebuild_args+=(-quiet)
fi
xcodebuild_args+=("$@")

xcodebuild "${xcodebuild_args[@]}"
