#!/bin/bash
set -euo pipefail

# 构建 Wayfinder.app 并打包标准可拖拽安装的 macOS DMG 镜像

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
VERSION="0.1.0"
ARCH="$(uname -m)"
BUILD_DIR="${PROJECT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/Wayfinder.app"
STAGING_DIR="${PROJECT_DIR}/tmp/dmg_staging_${VERSION}_$(date +%Y%m%d_%H%M%S)"
DMG_PATH="${BUILD_DIR}/Wayfinder-${VERSION}-${ARCH}.dmg"

export TMPDIR="${PROJECT_DIR}/tmp"
export TMP="${PROJECT_DIR}/tmp"
export TEMP="${PROJECT_DIR}/tmp"

echo "==> 1/3 构建最新 Release Wayfinder.app"
"${PROJECT_DIR}/scripts/build_app.sh"

echo "==> 2/3 准备 DMG 安装目录（含 Wayfinder.app 与 Applications 快捷方式）"
mkdir -p "${STAGING_DIR}"
ditto "${APP_BUNDLE}" "${STAGING_DIR}/Wayfinder.app"
ln -s /Applications "${STAGING_DIR}/Applications"

echo "==> 3/3 生成压缩只读 DMG 镜像"
# 若已有同名旧 DMG，先归档带时间戳备份而不静默覆盖或删除
if [[ -f "${DMG_PATH}" ]]; then
    BACKUP_DIR="${BUILD_DIR}/archive_$(date +%Y%m%d_%H%M%S)"
    mkdir -p "${BACKUP_DIR}"
    mv -n "${DMG_PATH}" "${BACKUP_DIR}/"
fi

hdiutil create \
    -volname "Wayfinder ${VERSION}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "${DMG_PATH}"

echo "==> 校验 DMG 完整性与双哈希"
hdiutil verify "${DMG_PATH}"
ls -lh "${DMG_PATH}"
md5 "${DMG_PATH}"
shasum -a 256 "${DMG_PATH}"
echo "DONE: ${DMG_PATH}"
