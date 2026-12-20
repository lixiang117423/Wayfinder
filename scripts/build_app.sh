#!/bin/bash
set -euo pipefail

# 构建并打包原生 Wayfinder.app（含 Info.plist、.icns 图标与 ad-hoc 本地签名）

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_ROOT="${PROJECT_DIR}/build"
APP_BUNDLE="${BUILD_ROOT}/Wayfinder.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
WORK_TMP="${PROJECT_DIR}/tmp/icon_build"

export TMPDIR="${PROJECT_DIR}/tmp"
export TMP="${PROJECT_DIR}/tmp"
export TEMP="${PROJECT_DIR}/tmp"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}" "${WORK_TMP}"

echo "==> 1/4 编译 Release 二进制"
cd "${PROJECT_DIR}"
swift build -c release

BIN_PATH="${PROJECT_DIR}/.build/release/Wayfinder"
if [[ ! -x "${BIN_PATH}" ]]; then
    echo "ERROR: Release binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> 2/4 生成应用图标 (.icns)"
ICON_PNG="${WORK_TMP}/AppIcon_1024.png"
ICONSET_DIR="${WORK_TMP}/AppIcon.iconset"
MASTER_ICON="${PROJECT_DIR}/assets/icon/Wayfinder-icon-1024.png"
mkdir -p "${ICONSET_DIR}"
if [[ -f "${MASTER_ICON}" ]]; then
    cp -f "${MASTER_ICON}" "${ICON_PNG}"
    echo "Using master icon PNG: ${MASTER_ICON}"
else
    swift "${PROJECT_DIR}/scripts/generate_icon.swift" "${ICON_PNG}"
fi

for sz in 16 32 128 256 512; do
    sips -z "${sz}" "${sz}" "${ICON_PNG}" --out "${ICONSET_DIR}/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z "${sz2}" "${sz2}" "${ICON_PNG}" --out "${ICONSET_DIR}/icon_${sz}x${sz}@2x.png" >/dev/null
done

iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"

echo "==> 3/4 组装 Wayfinder.app 包"
cp -f "${BIN_PATH}" "${MACOS_DIR}/Wayfinder"
chmod +x "${MACOS_DIR}/Wayfinder"

cat > "${CONTENTS_DIR}/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Wayfinder</string>
    <key>CFBundleExecutable</key>
    <string>Wayfinder</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.lixiang.wayfinder</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Wayfinder</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Folder</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.folder</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

echo "==> 4/4 执行本地 ad-hoc 签名"
codesign --force --deep --sign - "${APP_BUNDLE}"

echo "DONE: ${APP_BUNDLE}"
