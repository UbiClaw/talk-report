#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/signing-requirement.sh"

if [[ $# -ne 2 || ! -d "$1" || ! -s "$2" ]]; then
    echo "사용법: ./scripts/package-release.sh <출력 폴더> <릴리스 노트 Markdown>" >&2
    exit 1
fi
output="$(cd "$1" && pwd)"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$root/scripts/Info.plist")"
build="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$root/scripts/Info.plist")"
filename="Talk-Report-v${version}.dmg"
for file in "$filename" appcast.xml release.json; do
    if [[ -e "$output/$file" || -L "$output/$file" ]]; then
        echo "배포 파일이 출력 폴더에 이미 있습니다: $file" >&2
        exit 1
    fi
done

scratch="$(mktemp -d "${TMPDIR:-/tmp}/talk-report-package.XXXXXX")"
stage=""
mount=""
cleanup() {
    if [[ -n "$mount" ]] && ! hdiutil detach "$mount" >/dev/null 2>&1; then
        printf '디스크 이미지가 사용 중입니다. 마운트 위치: %s\n' "$mount" >&2
        return
    fi
    rm -rf "$scratch"
    if [[ -n "$stage" ]]; then rm -rf "$stage"; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

stage="$(mktemp -d "$output/.talk-report-dmg.XXXXXX")"
mkdir "$scratch/image" "$scratch/mount"
candidate="$scratch/image/Talk Report.app"
/bin/bash "$root/scripts/build-app.sh" "$candidate" "$scratch/swift" universal
background="$scratch/background.tiff"
xcrun swift "$root/shared/dmg/background.swift" "$background" talk-report
export UV_PROJECT_ENVIRONMENT="$scratch/venv"
packager=(uv run --project "$root" --locked --python 3.12 python "$root/scripts/build-dmg.py")
dmg="$stage/$filename"
"${packager[@]}" build "$candidate" "$background" "$dmg"
hdiutil verify "$dmg"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$scratch/mount" "$dmg" >/dev/null
mount="$scratch/mount"
app="$mount/Talk Report.app"
[[ "$(readlink "$mount/Applications")" == "/Applications" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$version" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$app/Contents/Info.plist")" == "$build" ]]
lipo "$app/Contents/MacOS/TalkReport" -verify_arch arm64 x86_64
verify_talk_report_signature "$app"
"${packager[@]}" verify "$mount" "$background"
hdiutil detach "$mount" >/dev/null
mount=""

tool="$(find "$scratch/swift" -path '*/bin/generate_appcast' -type f -print -quit)"
[[ -n "$tool" ]] || { echo "Sparkle 서명 도구를 찾지 못했습니다." >&2; exit 1; }
public_key="$root/scripts/UpdatePublicKey.txt"
swift "$root/scripts/update-key.swift" export "$public_key" "$scratch/sparkle-key"
site="https://ubiclaw.pages.dev/app/talk-report/"
download_prefix="https://github.com/UbiClaw/talk-report/releases/download/v$version/"
cp "$2" "$stage/${filename%.dmg}.md"
"$tool" --ed-key-file "$scratch/sparkle-key" --download-url-prefix "$download_prefix" \
    --embed-release-notes --link "$site" --maximum-versions 1 --maximum-deltas 0 \
    -o "$stage/appcast.xml" "$stage"
rm "$scratch/sparkle-key"
swift "$root/scripts/verify-update.swift" "$public_key" "$stage/appcast.xml" "$dmg" "$download_prefix$filename"

digest="$(shasum -a 256 "$dmg" | cut -d ' ' -f 1)"
printf '{"version":"%s","build":%s,"sha256":"%s"}\n' "$version" "$build" "$digest" > "$stage/release.json"
ln "$dmg" "$output/$filename"
ln "$stage/appcast.xml" "$output/appcast.xml"
ln "$stage/release.json" "$output/release.json"
shasum -a 256 "$output/$filename"
