#!/usr/bin/env bash
#
# 把 SwiftPM 可执行产物打成 Developer ID 签名的 VibeCleaner.app,可选公证 + DMG。
#
# 用法:
#   scripts/package.sh                     # 通用二进制 + 组包 + 签名
#   scripts/package.sh --notarize          # 追加公证 + 装订(需先存好凭据,见下)
#   scripts/package.sh --notarize --dmg    # 再打一个签名 + 公证过的 DMG
#   scripts/package.sh --arch arm64        # 只出 Apple Silicon,构建快一半
#
# 首次公证前存一次凭据(存在钥匙串,之后不用再输):
#   xcrun notarytool store-credentials <凭据名> \
#     --apple-id <你的 Apple ID> --team-id <Team ID> --password <App 专用密码>
#   之后用 NOTARY_PROFILE=<凭据名> 指向它。
#   App 专用密码在 https://account.apple.com 「登录与安全 → App 专用密码」生成。
#
# 环境变量覆盖:
#   SIGN_IDENTITY   签名身份,默认自动挑第一张 Developer ID Application
#   BUNDLE_ID       默认 com.xx.vibecleaner
#   NOTARY_PROFILE  notarytool 钥匙串凭据名,默认 claudecodex-notary(维护者自己的)
#   VERSION         版本号,默认 1.0.0

set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"

APP_NAME="VibeCleaner"
EXECUTABLE="VibeCleaner"
BUNDLE_ID="${BUNDLE_ID:-com.xx.vibecleaner}"
NOTARY_PROFILE="${NOTARY_PROFILE:-claudecodex-notary}"
VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
MIN_MACOS="15.0"

DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

ARCHS=(arm64 x86_64)
DO_NOTARIZE=0
DO_DMG=0

while [ $# -gt 0 ]; do
    case "$1" in
        --notarize) DO_NOTARIZE=1 ;;
        --dmg)      DO_DMG=1 ;;
        --arch)     ARCHS=("$2"); shift ;;
        -h|--help)  sed -n '2,25p' "$0"; exit 0 ;;
        *)          echo "未知参数:$1" >&2; exit 2 ;;
    esac
    shift
done

step() { printf '\n\033[1;36m▸ %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

# ── 1. 签名身份 ────────────────────────────────────────────────────────────
if [ -z "${SIGN_IDENTITY:-}" ]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning \
        | grep 'Developer ID Application' | head -1 \
        | sed -E 's/.*"(.*)"/\1/')"
fi
[ -n "$SIGN_IDENTITY" ] || die "钥匙串里没有 Developer ID Application 证书,先去 developer.apple.com 申请并下载"
TEAM_ID="$(printf '%s' "$SIGN_IDENTITY" | sed -E 's/.*\(([A-Z0-9]+)\)$/\1/')"
echo "签名身份:$SIGN_IDENTITY(Team $TEAM_ID)"

# ── 2. 构建 ────────────────────────────────────────────────────────────────
step "构建 release(${ARCHS[*]})"
ARCH_FLAGS=()
for a in "${ARCHS[@]}"; do ARCH_FLAGS+=(--arch "$a"); done
swift build -c release "${ARCH_FLAGS[@]}"
BIN_PATH="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"
[ -x "$BIN_PATH/$EXECUTABLE" ] || die "没找到可执行文件:$BIN_PATH/$EXECUTABLE"

# ── 3. 组 .app ─────────────────────────────────────────────────────────────
step "组装 $APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_PATH/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
# SwiftPM 给每个带资源的 target 各生成一个 包名_目标名.bundle,一个都不能漏,
# 少拷任何一个,对应 target 的 Bundle.module 都会 fatalError 闪退。
# Bundle.module 的查找顺序里第一项是 Bundle.main.resourceURL,所以放 Resources 下。
RESOURCE_BUNDLES=("$BIN_PATH"/*.bundle)
[ -d "${RESOURCE_BUNDLES[0]}" ] || die "在 $BIN_PATH 没找到任何资源包(Bundle.module 会 fatalError)"
for b in "${RESOURCE_BUNDLES[@]}"; do
    echo "资源包:$(basename "$b")"
    cp -R "$b" "$APP/Contents/Resources/"
done

# ── Sparkle.framework 内嵌 ────────────────────────────────────────────────
step "内嵌 Sparkle.framework"
SPARKLE_DIR="$ROOT/.build/artifacts/sparkle/Sparkle"
SPARKLE_FW="$SPARKLE_DIR/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
[ -d "$SPARKLE_FW" ] || die "没找到 Sparkle.framework,先跑一次 swift build 拉取依赖"
mkdir -p "$APP/Contents/Frameworks"
cp -R "$SPARKLE_FW" "$APP/Contents/Frameworks/"
# SwiftPM 链接的是 @rpath/Sparkle.framework/...,裸二进制的 rpath 指向本机
# 构建目录,用户机器上解析不到;补一条指向 .app 内 Frameworks 的。
install_name_tool -add_rpath "@executable_path/../Frameworks" \
    "$APP/Contents/MacOS/$EXECUTABLE"

# 图标:优先现成的 icns,其次用 1024×1024 的 PNG 现生成一套
ICON_ENTRY=""
if [ -f "$ROOT/assets/AppIcon.icns" ]; then
    cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    ICON_ENTRY="AppIcon"
elif [ -f "$ROOT/assets/AppIcon.png" ]; then
    ICONSET="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for size in 16 32 128 256 512; do
        sips -z $size $size          "$ROOT/assets/AppIcon.png" --out "$ICONSET/icon_${size}x${size}.png"      >/dev/null
        sips -z $((size*2)) $((size*2)) "$ROOT/assets/AppIcon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
    ICON_ENTRY="AppIcon"
else
    echo "⚠️  assets/AppIcon.png 不存在,先用系统默认图标"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>                  <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>           <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>            <string>$EXECUTABLE</string>
    <key>CFBundleIdentifier</key>            <string>$BUNDLE_ID</string>
    <key>CFBundlePackageType</key>           <string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key> <string>6.0</string>
    <!-- 主 bundle 必须声明本地化集合。CFBundle 给嵌套资源 bundle
         (VibeCleaner_*.bundle) 算语言搜索顺序时要看主 bundle 声明了哪些语言;
         主 bundle 不声明的话,嵌套 bundle 会完全无视系统设置里的「单 App 语言」,
         中文系统的用户会看到英文界面。实测确认过。 -->
    <key>CFBundleDevelopmentRegion</key>     <string>zh-Hans</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
        <string>en</string>
    </array>
    <key>CFBundleShortVersionString</key>    <string>$VERSION</string>
    <key>CFBundleVersion</key>               <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>        <string>$MIN_MACOS</string>
    <key>LSApplicationCategoryType</key>     <string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key>       <true/>
    <key>NSHumanReadableCopyright</key>      <string>Copyright © 2026 wishworldbetter. Licensed under GPL-3.0.</string>
${ICON_ENTRY:+    <key>CFBundleIconFile</key>              <string>$ICON_ENTRY</string>}
    <!-- Sparkle 自动更新:feed 与 EdDSA 公钥(私钥在钥匙串 account=VibeCleaner) -->
    <key>SUFeedURL</key>                     <string>https://vibecleaner.app/appcast.xml</string>
    <key>SUPublicEDKey</key>                 <string>ZdDncXD7yZ8rUuBeBTZCTet1R9wGhsoQLKsKZwITBp8=</string>
    <key>SUEnableAutomaticChecks</key>       <true/>
    <key>NSDesktopFolderUsageDescription</key>   <string>扫描并清理桌面下的开发缓存与 worktree。</string>
    <key>NSDocumentsFolderUsageDescription</key> <string>扫描并清理「文稿」下的开发缓存与 worktree。</string>
    <key>NSDownloadsFolderUsageDescription</key> <string>扫描并清理「下载」下的开发缓存。</string>
</dict>
</plist>
PLIST

plutil -lint "$APP/Contents/Info.plist" >/dev/null || die "Info.plist 格式错了"

# ── 4. 签名 ────────────────────────────────────────────────────────────────
# 由内到外:嵌套的资源包先签,最后签 .app 本身。
# --options runtime 打开 Hardened Runtime(公证的硬性要求),
# --timestamp 打安全时间戳(证书过期后签名仍有效,同样是公证要求)。
step "Developer ID 签名"
# Sparkle 内嵌的更新器组件必须逐个补签(Sparkle 官方分发的签名过不了公证):
# XPC 服务 → Autoupdate/Updater.app → 框架本体,由内到外。
FW="$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --options runtime --timestamp \
    --sign "$SIGN_IDENTITY" "$FW/Versions/B/XPCServices/Installer.xpc"
# Downloader 带沙箱 entitlements,重签时要保留
codesign --force --options runtime --timestamp --preserve-metadata=entitlements \
    --sign "$SIGN_IDENTITY" "$FW/Versions/B/XPCServices/Downloader.xpc"
codesign --force --options runtime --timestamp \
    --sign "$SIGN_IDENTITY" "$FW/Versions/B/Autoupdate"
codesign --force --options runtime --timestamp \
    --sign "$SIGN_IDENTITY" "$FW/Versions/B/Updater.app"
codesign --force --options runtime --timestamp \
    --sign "$SIGN_IDENTITY" "$FW"

for b in "$APP/Contents/Resources/"*.bundle; do
    codesign --force --options runtime --timestamp \
        --sign "$SIGN_IDENTITY" "$b"
done
codesign --force --options runtime --timestamp \
    --sign "$SIGN_IDENTITY" "$APP"

codesign --verify --strict --deep --verbose=2 "$APP"
echo "── 签名详情 ──"
codesign -dv --verbose=4 "$APP" 2>&1 | grep -E 'Authority|TeamIdentifier|Runtime|Identifier'

# ── 5. 公证 ────────────────────────────────────────────────────────────────
if [ "$DO_NOTARIZE" = 1 ]; then
    step "提交公证(几分钟,--wait 会一直等)"
    ZIP="$DIST/$APP_NAME-$VERSION.zip"
    # 必须用 ditto,zip 命令会丢掉符号链接和扩展属性,导致公证失败
    ditto -c -k --keepParent "$APP" "$ZIP"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait \
        || die "公证失败。看详情:xcrun notarytool log <submission-id> --keychain-profile $NOTARY_PROFILE"

    step "装订公证票据"
    xcrun stapler staple "$APP"
    rm -f "$ZIP"
    # 重新打一份带票据的 zip,给直接下载 zip 的用户(也是 Sparkle 的更新包)
    ditto -c -k --keepParent "$APP" "$ZIP"
    echo "→ $ZIP"

    # ── Sparkle appcast ───────────────────────────────────────────────────
    # dist/updates 存历代更新 zip,generate_appcast 给每个包算 EdDSA 签名,
    # 写出 appcast.xml;发版时把新 zip + appcast.xml 一起拷进 website/ 部署。
    # 私钥优先读本地密钥文件(generate_keys -x 导出的,免得每次发版都弹
    # 钥匙串授权框);文件不在了回退钥匙串(account=VibeCleaner)。
    step "生成 appcast"
    UPDATES="$DIST/updates"
    mkdir -p "$UPDATES"
    cp -f "$ZIP" "$UPDATES/"
    ED_KEY_FILE="${ED_KEY_FILE:-$HOME/.config/vibecleaner/sparkle_eddsa_key}"
    if [ -f "$ED_KEY_FILE" ]; then
        KEY_ARGS=(--ed-key-file "$ED_KEY_FILE")
    else
        echo "⚠️  没找到 $ED_KEY_FILE,回退钥匙串(会弹授权框)"
        KEY_ARGS=(--account VibeCleaner)
    fi
    "$SPARKLE_DIR/bin/generate_appcast" \
        "${KEY_ARGS[@]}" \
        --download-url-prefix "https://vibecleaner.app/" \
        "$UPDATES"
    echo "→ $UPDATES/appcast.xml"
fi

# ── 6. DMG ─────────────────────────────────────────────────────────────────
if [ "$DO_DMG" = 1 ]; then
    step "打 DMG"
    DMG="$DIST/$APP_NAME-$VERSION.dmg"
    STAGE="$(mktemp -d)/$APP_NAME"
    mkdir -p "$STAGE"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    rm -f "$DMG"
    hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" \
        -ov -format UDZO "$DMG" >/dev/null

    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    if [ "$DO_NOTARIZE" = 1 ]; then
        xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait \
            || die "DMG 公证失败"
        xcrun stapler staple "$DMG"
    fi
    echo "→ $DMG"
fi

# ── 7. 收尾自检 ────────────────────────────────────────────────────────────
step "Gatekeeper 自检"
# 未公证时这里必然报 "Unnotarized Developer ID",属预期
spctl -a -vvv -t install "$APP" 2>&1 || true
echo
echo "产物:$APP"
lipo -archs "$APP/Contents/MacOS/$EXECUTABLE" | sed 's/^/架构:/'
