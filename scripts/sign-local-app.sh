#!/bin/bash
set -euo pipefail
umask 077

source "$(dirname "$0")/signing-requirement.sh"

app="$1"
support="$HOME/Library/Application Support/Talk Report"
identity="${TALK_REPORT_SIGNING_P12_FILE:-$support/Signing/identity.p12}"
password_file="${TALK_REPORT_SIGNING_PASSWORD_FILE:-}"
service="io.github.hoonably.talk-report.local-signing"
login="$HOME/Library/Keychains/login.keychain-db"
if [[ ! -s "$identity" ]]; then
    echo "기존 Talk Report 고정 서명 파일을 복원해 주세요." >&2
    exit 1
fi
if [[ -n "${TALK_REPORT_SIGNING_P12_FILE:-}" && ! -s "$password_file" ]]; then
    echo "서명 인증서의 비밀번호 파일을 지정해 주세요." >&2
    exit 1
fi

lock=""
if [[ -z "${TALK_REPORT_SIGNING_P12_FILE:-}" ]]; then
    lock="$support/.signing-lock"
    if ! mkdir "$lock" 2>/dev/null; then
        echo "Talk Report 서명이 이미 진행 중입니다." >&2
        exit 1
    fi
fi
work=""
chain=""
cleanup() {
    if [[ -e "$chain" ]]; then security delete-keychain "$chain" >/dev/null 2>&1 || true; fi
    if [[ -n "$work" ]]; then rm -rf "$work"; fi
    if [[ -n "$lock" ]]; then rmdir "$lock"; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
work="$(mktemp -d "${TMPDIR:-/tmp}/talk-report-signing.XXXXXX")"
chain="$work/signing.keychain-db"
if [[ -n "${TALK_REPORT_SIGNING_P12_FILE:-}" ]]; then
    password="$(cat "$password_file")"
elif ! password="$(security find-generic-password -a "$USER" -s "$service" -w "$login")"; then
    echo "로그인 키체인의 Talk Report 서명 암호를 확인해 주세요." >&2
    exit 1
fi

chain_password="$(openssl rand -hex 32)"
security create-keychain -p "$chain_password" "$chain"
security unlock-keychain -p "$chain_password" "$chain"
security import "$identity" -k "$chain" -P "$password" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$chain_password" "$chain" >/dev/null
unset password chain_password

codesign --force --sign "$fingerprint" --keychain "$chain" --timestamp=none \
    --requirements "=designated => $requirement" "$app"
verify_talk_report_signature "$app"
