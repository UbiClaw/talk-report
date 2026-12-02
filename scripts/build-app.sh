#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/shared/updates/link-macos-sdk.sh"
candidate="$1"
scratch="$2"
mode="${3:-native}"

if [[ -e "$candidate" || ( "$mode" != "native" && "$mode" != "universal" ) ]]; then
    echo "Talk Report 앱 빌드 위치 또는 빌드 방식이 올바르지 않습니다." >&2
    exit 1
fi

build_slice() {
    local build_path="$1"
    shift
    swift build --package-path "$root" --scratch-path "$build_path" -c release \
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks "${macos_sdk_link_flags[@]}" "$@" >&2 || return
    local bin
    bin="$(swift build --package-path "$root" --scratch-path "$build_path" -c release "$@" --show-bin-path)"
    printf '%s\n' "$bin/TalkReport"
}

mkdir -p "$candidate/Contents/"{MacOS,Resources,Frameworks}
executable="$candidate/Contents/MacOS/TalkReport"
if [[ "$mode" == "universal" ]]; then
    arm="$(build_slice "$scratch/arm" --triple arm64-apple-macosx14.0)"
    intel="$(build_slice "$scratch/intel" --triple x86_64-apple-macosx14.0)"
    lipo -create "$arm" "$intel" -output "$executable"
    lipo "$executable" -verify_arch arm64 x86_64
else
    native="$(build_slice "$scratch/native")"
    cp "$native" "$executable"
fi
sparkle="$(find "$scratch" -path '*/macos-arm64_x86_64/Sparkle.framework' -type d -print -quit)"
[[ -n "$sparkle" ]] || { echo "Sparkle.framework을 찾지 못했습니다." >&2; exit 1; }
ditto "$sparkle" "$candidate/Contents/Frameworks/Sparkle.framework"
cp "$sparkle/../../../LICENSE" "$candidate/Contents/Resources/Sparkle-LICENSE"
cp "$root/LICENSE" "$candidate/Contents/Resources/LICENSE"
codesign --verify --deep --strict "$candidate/Contents/Frameworks/Sparkle.framework"
cp "$root/scripts/Info.plist" "$candidate/Contents/"
/usr/libexec/PlistBuddy -c "Add SUPublicEDKey string $(cat "$root/scripts/UpdatePublicKey.txt")" "$candidate/Contents/Info.plist"
swift "$root/shared/icons/render-app-icon.swift" \
    "$root/website/assets/product-icon.svg" "$scratch/TalkReport.iconset"
iconutil -c icns "$scratch/TalkReport.iconset" -o "$candidate/Contents/Resources/TalkReport.icns"
/bin/bash "$root/scripts/sign-local-app.sh" "$candidate"
