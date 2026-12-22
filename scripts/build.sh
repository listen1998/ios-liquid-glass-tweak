#!/usr/bin/env bash
set -euo pipefail

TWEAK_NAME="${TWEAK_NAME:-LiquidGlassTweak}"
MIN_IOS="${MIN_IOS:-26.0}"
ARCH="${ARCH:-arm64}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_DIR="${ROOT_DIR}/build"
DIST_DIR="${ROOT_DIR}/dist"
OUT_DYLIB="${DIST_DIR}/${TWEAK_NAME}.dylib"

rm -rf "${BUILD_DIR}" "${DIST_DIR}"
mkdir -p "${BUILD_DIR}" "${DIST_DIR}"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "错误：本地编译 iOS dylib 需要 macOS + Xcode。"
  echo "提示：请在 macOS 上运行，或直接使用 GitHub Actions 云端构建。"
  exit 1
fi

SDK_PATH="$(xcrun -sdk iphoneos --show-sdk-path)"
SDK_VER="$(xcrun -sdk iphoneos --show-sdk-version)"
echo "==> Xcode SDK: ${SDK_VER} (${SDK_PATH})"

# 若当前环境 SDK 低于目标 MIN_IOS，自动提示并降级部署目标以便仍可通过编译验证
EFFECTIVE_MIN_IOS="${MIN_IOS}"
SDK_MAJOR="${SDK_VER%%.*}"
MIN_MAJOR="${MIN_IOS%%.*}"
if [[ "${SDK_MAJOR}" -lt "${MIN_MAJOR}" ]]; then
  echo "::warning::当前 SDK 版本 (${SDK_VER}) 低于目标 MIN_IOS (${MIN_IOS})，临时以 ${SDK_VER} 作为部署目标编译（运行时仍会通过 NSClassFromString 调用 UIGlassEffect）。"
  EFFECTIVE_MIN_IOS="${SDK_VER}"
fi

SOURCES=(
  "${ROOT_DIR}/src/SwizzleHelper.m"
  "${ROOT_DIR}/src/HotConfig.m"
  "${ROOT_DIR}/src/FloatingGlassTabBar.m"
  "${ROOT_DIR}/src/GlassNavBar.m"
  "${ROOT_DIR}/src/AppBarHooks.m"
  "${ROOT_DIR}/src/HotScriptEngine.m"
  "${ROOT_DIR}/src/DebugOverlay.m"
  "${ROOT_DIR}/src/Tweak.m"
)

echo "==> 编译 ${TWEAK_NAME}.dylib (arch=${ARCH}, min-ios=${EFFECTIVE_MIN_IOS})"
xcrun -sdk iphoneos clang -dynamiclib \
  -isysroot "${SDK_PATH}" \
  -arch "${ARCH}" \
  -miphoneos-version-min="${EFFECTIVE_MIN_IOS}" \
  -fobjc-arc \
  -Os \
  -Wall -Wextra \
  -framework Foundation \
  -framework UIKit \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework JavaScriptCore \
  -install_name "@rpath/${TWEAK_NAME}.dylib" \
  -o "${OUT_DYLIB}" \
  "${SOURCES[@]}"

echo "==> 移除多余本地调试符号 (strip -x)"
strip -x "${OUT_DYLIB}"

echo "==> 检查二进制信息与动态库依赖"
file "${OUT_DYLIB}"
ls -lh "${OUT_DYLIB}"
otool -L "${OUT_DYLIB}"

# 校验零外部第三方依赖：除自身 install_name 外只允许 /System/Library/ 与 /usr/lib/
BAD_DEPS="$(otool -L "${OUT_DYLIB}" | tail -n +3 | awk '{print $1}' | grep -vE '^(/System/Library/|/usr/lib/)' || true)"
if [[ -n "${BAD_DEPS}" ]]; then
  echo "错误：检测到非系统外部依赖："
  echo "${BAD_DEPS}"
  exit 1
fi

echo "==> 构建成功（零外部依赖）: ${OUT_DYLIB}"
