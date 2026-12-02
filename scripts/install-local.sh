#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/signing-requirement.sh"

destination="/Applications/Talk Report.app"
incoming=""
launch=false
if [[ "${1:-}" == "--from-app" && $# -ge 2 && -d "$2" ]]; then
    incoming="$2"
    shift 2
fi
if [[ "${1:-}" == "--open" ]]; then
    launch=true
    shift
fi
if [[ $# -ne 0 ]]; then
    echo "사용법: ./scripts/install-local.sh [--from-app <앱 번들>] [--open]" >&2
    exit 1
fi
scratch="$(mktemp -d "${TMPDIR:-/tmp}/talk-report-build.XXXXXX")"
stage=""
cleanup() {
    rm -rf "$scratch"
    if [[ -n "$stage" && ! -e "$stage/previous.app" ]]; then
        rm -rf "$stage"
    fi
}
trap cleanup EXIT

trap 'exit 130' INT
trap 'exit 143' TERM
candidate="${incoming:-$scratch/Talk Report.app}"
if [[ -z "$incoming" ]]; then
    /bin/bash "$root/scripts/build-app.sh" "$candidate" "$scratch/swift"
fi

if pgrep -qfx "$destination/Contents/MacOS/TalkReport"; then
    echo "Talk Report를 정상 종료한 뒤 다시 실행해 주세요." >&2
    exit 1
fi
if [[ -L "$destination" ]]; then
    echo "설치 위치가 심볼릭 링크입니다. 위치를 확인해 주세요." >&2
    exit 1
fi
stage="$(mktemp -d /Applications/.talk-report-install.XXXXXX)"
ditto --noextattr --norsrc "$candidate" "$stage/incoming.app"
verify_talk_report_signature "$stage/incoming.app"
if [[ -e "$destination" ]]; then mv "$destination" "$stage/previous.app"; fi
if mv "$stage/incoming.app" "$destination" && verify_talk_report_signature "$destination"; then
    rm -rf "$stage/previous.app"
else
    if [[ -e "$destination" ]]; then mv "$destination" "$stage/rejected.app"; fi
    if [[ -e "$stage/previous.app" ]]; then mv "$stage/previous.app" "$destination"; fi
    exit 1
fi
printf '설치 완료: %s\n' "$destination"
if "$launch"; then open "$destination"; fi
