#!/bin/zsh
# 남에게 줄 수 있는 Snapbox DMG 를 만든다: 유니버설 빌드 → Developer ID 서명 → Apple 공증 → DMG.
#   ./release.sh          공증까지
#   ./release.sh --dry    공증 없이 빌드와 DMG 만 (인증서 없을 때 시험용, 배포 금지)
#
# 처음 한 번 준비할 것
#   1) Developer ID Application 인증서
#      Xcode > Settings > Accounts > 팀 선택 > Manage Certificates > + > Developer ID Application
#   2) 공증 계정을 키체인에 저장 (앱 암호는 account.apple.com > 로그인 및 보안 > 앱 암호)
#      xcrun notarytool store-credentials snapkeys-notary --apple-id <애플 계정> --team-id <팀 ID>
set -e
cd "$(dirname "$0")"

PROFILE="${NOTARY_PROFILE:-snapkeys-notary}"   # 키체인에 저장한 공증 계정 이름
DIST="dist"
DRY=""
[ "$1" = "--dry" ] && DRY=1

VERSION=$(awk -F'"' '/^VERSION=/ {print $2}' build.sh)
DMG="$DIST/Snapbox-$VERSION.dmg"

if [ -z "$DRY" ]; then
    ID=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')
    if [ -z "$ID" ]; then
        echo "Developer ID Application 인증서가 없다. 이 파일 맨 위 '준비할 것 1)' 을 먼저 한다."
        exit 1
    fi
    if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
        echo "공증 계정이 저장돼 있지 않다. 이 파일 맨 위 '준비할 것 2)' 를 먼저 한다."
        exit 1
    fi
fi

rm -rf "$DIST"
mkdir -p "$DIST"

if [ -n "$DRY" ]; then
    OUT="$DIST" UNIVERSAL=1 ./build.sh
else
    OUT="$DIST" UNIVERSAL=1 HARDENED=1 SIGN_ID="$ID" ./build.sh
    codesign --verify --strict --verbose=2 "$DIST/Snapbox.app"
fi

# DMG: 앱 + 응용 프로그램 폴더 바로가기
STAGE=$(mktemp -d)
cp -R "$DIST/Snapbox.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
# 볼륨을 마운트하지 않고 만든다 (같은 이름의 볼륨을 열어 본 뒤에는 마운트 방식이 막힐 때가 있다)
RAW=$(mktemp -d)/raw.dmg
hdiutil makehybrid -hfs -hfs-volume-name "Snapbox" -o "$RAW" "$STAGE" >/dev/null
hdiutil convert "$RAW" -format UDZO -ov -o "$DMG" >/dev/null
rm -rf "$STAGE" "$(dirname "$RAW")"

if [ -n "$DRY" ]; then
    echo "시험용 DMG: $DMG  (공증 안 됨 — 남에게 주지 말 것)"
    exit 0
fi

codesign --force --timestamp --sign "$ID" "$DMG"
echo "Apple 에 올려 공증을 기다린다 (보통 몇 분)…"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
echo "배포용 완성: $PWD/$DMG"
