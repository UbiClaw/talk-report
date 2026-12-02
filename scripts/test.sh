#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/talk-report-tests.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 6 -parse-as-library \
    "$root/Sources/TalkReport/ChatTranscript.swift" "$root/Sources/TalkReport/ChatPDF.swift" \
    "$root/Sources/TalkReport/ChatAttachment.swift" "$root/Sources/TalkReport/ChatExport.swift" \
    "$root/Sources/TalkReport/RoomAttachmentFolder.swift" \
    "$root/Sources/TalkReport/PhotoDownloadOrder.swift" \
    "$root/Sources/TalkReport/SavedTranscript.swift" "$root/Sources/TalkReport/SavedRoom.swift" \
    "$root/Tests/TranscriptTests.swift" -o "$scratch/transcript-tests"
"$scratch/transcript-tests"
