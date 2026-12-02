# The original Talk Report identity is shared by local installs and release builds.
# This fingerprint is public. The encrypted key and its password live outside the checkout.
fingerprint="690EF432A572D728493CAF036A6A05455DC44598"
requirement="identifier \"io.github.hoonably.talk-report\" and certificate root = H\"$(printf '%s' "$fingerprint" | tr 'A-F' 'a-f')\""

verify_talk_report_signature() {
    local app="$1"
    local architectures arch requirements
    codesign --verify --all-architectures --deep --strict -R "=$requirement" "$app" || return 1
    architectures="$(lipo -archs "$app/Contents/MacOS/TalkReport")" || return 1
    for arch in $architectures; do
        requirements="$(codesign -d -r- --arch "$arch" "$app" 2>&1)" || return 1
        if [[ "${requirements##*$'\n'}" != "designated => $requirement" ]]; then
            printf 'Talk Report 고정 서명이 일치하지 않습니다 (%s).\n' "$arch" >&2
            return 1
        fi
    done
}
