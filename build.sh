#!/bin/zsh
# Snapbox.app 을 만든다.
#   ./build.sh            내 맥에서 쓸 빌드 (Snapbox.app)
#   배포용은 ./release.sh 를 쓴다. 아래 환경 변수는 release.sh 가 넘긴다.
#     OUT=폴더        앱을 만들 폴더 (기본: 여기)
#     UNIVERSAL=1     애플 실리콘 + 인텔 겸용으로 빌드
#     SIGN_ID=해시    서명할 인증서 (기본: Apple Development)
#     HARDENED=1      공증에 필요한 hardened runtime + 타임스탬프
set -e
cd "$(dirname "$0")"

VERSION="1.1"
BUILD="2"
COPYRIGHT="Copyright © 2026 rooftop-space. MIT License."
MIN_OS="13.0"
OUT="${OUT:-.}"
# 개발용 빌드는 식별자를 따로 쓴다. 배포용과 같으면 서명이 달라 손쉬운 사용 권한이 서로 꼬인다.
BUNDLE_ID="com.rooftopspace.snapbox"
[ -z "$HARDENED" ] && BUNDLE_ID="$BUNDLE_ID.dev"
APP="$OUT/Snapbox.app"
BIN="$APP/Contents/MacOS/Snapbox"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp AppIcon.icns "$APP/Contents/Resources/"   # swift make_icon.swift 로 다시 만든다

if [ -n "$UNIVERSAL" ]; then
    TMP=$(mktemp -d)
    for ARCH in arm64 x86_64; do
        swiftc -O -swift-version 5 -target "$ARCH-apple-macos$MIN_OS" Sources/main.swift -o "$TMP/$ARCH"
    done
    lipo -create "$TMP/arm64" "$TMP/x86_64" -output "$BIN"
    rm -rf "$TMP"
else
    swiftc -O -swift-version 5 Sources/main.swift -o "$BIN"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>Snapbox</string>
    <key>CFBundleExecutable</key><string>Snapbox</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>NSHumanReadableCopyright</key><string>$COPYRIGHT</string>
    <key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

# 같은 인증서로 서명해야 다시 빌드해도 손쉬운 사용 권한이 유지된다.
if [ -z "$SIGN_ID" ]; then
    SIGN_ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
fi
if [ -n "$SIGN_ID" ]; then
    OPTS=()
    [ -n "$HARDENED" ] && OPTS=(--options runtime --timestamp)
    codesign --force "${OPTS[@]}" --sign "$SIGN_ID" "$APP"
else
    codesign --force --sign - "$APP"
    echo "개발 인증서가 없어 임시 서명했다. 다시 빌드하면 권한을 새로 켜야 한다."
fi
echo "완성: $APP ($VERSION)"
