#!/bin/zsh
# 从源码构建 Freshen.app，产物在 dist/Freshen.app。
# Build Freshen.app from source. Output: dist/Freshen.app
#
# 需要：macOS 14 或更新、Xcode 或 Command Line Tools（含 Swift 5.9+）。不需要联网拉依赖。
#
# 可用的环境变量（都可以不设）：
#   FRESHEN_VERSION / FRESHEN_BUILD        版本号与构建号
#   FRESHEN_TELEMETRY_HOST 和 FRESHEN_TELEMETRY_KEY
#                                          匿名统计的接收地址（https）与写入 key；两个都设了才会发统计，默认不发
#
# 这个脚本不会安装到 /Applications、不会结束任何进程、不做公证、不上传任何东西。
set -euo pipefail
ROOT=${0:A:h}
VERSION=${FRESHEN_VERSION:-0.7.3}
BUILD=${FRESHEN_BUILD:-23}
BUNDLE_ID=dev.local.freshen

cd "$ROOT/App"
echo "▶ 1/3 编译（Release）"
swift build -c release --product Upkeep
swift build -c release --product upk

echo "▶ 2/3 组装 Freshen.app"
OUT="$ROOT/dist/Freshen.app"
rm -rf "$OUT"; mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp .build/release/Upkeep "$OUT/Contents/MacOS/Upkeep"
cp .build/release/upk "$OUT/Contents/Resources/upk"
cp Resources/AppIcon.icns "$OUT/Contents/Resources/"
cp -R Resources/Family "$OUT/Contents/Resources/Family"
cp -R Resources/Picks "$OUT/Contents/Resources/Picks"
mkdir -p "$OUT/Contents/Resources/zh-Hans.lproj" "$OUT/Contents/Resources/en.lproj"
print -r -- '"CFBundleDisplayName" = "常新";
"CFBundleName" = "常新";' > "$OUT/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
print -r -- '"CFBundleDisplayName" = "Freshen";
"CFBundleName" = "Freshen";' > "$OUT/Contents/Resources/en.lproj/InfoPlist.strings"

TELEMETRY=""
if [[ -n "${FRESHEN_TELEMETRY_HOST:-}" && -n "${FRESHEN_TELEMETRY_KEY:-}" ]]; then
  TELEMETRY="<key>FreshenTelemetryHost</key><string>${FRESHEN_TELEMETRY_HOST}</string>
<key>FreshenTelemetryKey</key><string>${FRESHEN_TELEMETRY_KEY}</string>"
  echo "  已写入统计地址"
else
  echo "  未同时设置 FRESHEN_TELEMETRY_HOST / FRESHEN_TELEMETRY_KEY：不发送任何统计"
fi
cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
<key>CFBundleName</key><string>Freshen</string>
<key>CFBundleDisplayName</key><string>Freshen</string>
<key>LSHasLocalizedDisplayName</key><true/>
<key>CFBundleExecutable</key><string>Upkeep</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${VERSION}</string>
<key>CFBundleVersion</key><string>${BUILD}</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>en</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHumanReadableCopyright</key><string>© 2026 Gatheon · MIT</string>
<key>NSHighResolutionCapable</key><true/>
${TELEMETRY}
</dict></plist>
PLIST

echo "▶ 3/3 ad-hoc 签名并校验"
codesign --force --sign - "$OUT/Contents/Resources/upk"
codesign --force --sign - "$OUT"
codesign --verify --deep --strict "$OUT"
echo "✓ 已构建 $OUT（$VERSION/$BUILD，ad-hoc 签名，Bundle ID $BUNDLE_ID）"
echo "  首次打开如被拦截：右键 → 打开，或 xattr -dr com.apple.quarantine dist/Freshen.app"
