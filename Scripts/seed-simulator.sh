#!/bin/bash
set -euo pipefail
source_file=${1:-${MODEL_PATH:-}}
udid=${2:-${SIMULATOR_UDID:-}}
bundle=${BUNDLE_ID:-org.example.PrivateRunningCoach}
if [[ ! -f "$source_file" || -z "$udid" ]]; then
    echo "Usage: $0 /path/to/Qwen3.5-4B-Q4_K_M.gguf SIMULATOR_UDID" >&2
    exit 2
fi
expected=00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4
verify() {
    [[ "$(shasum -a 256 < "$1" | awk '{print $1}')" == "$expected" ]]
}
container=$(xcrun simctl get_app_container "$udid" "$bundle" data)
[[ -n "$container" && -d "$container" ]]
directory="$container/Library/Application Support/Models"
target="$directory/Qwen3.5-4B-Q4_K_M.gguf"
mkdir -p "$directory"
if [[ -e "$target" || -L "$target" ]]; then
    if [[ -f "$target" && ! -L "$target" ]] && verify "$target"; then
        echo "Verified local model already present."
        exit 0
    fi
    echo "Refusing to overwrite an existing file." >&2
    exit 1
fi
verify "$source_file" || { echo "Source checksum mismatch." >&2; exit 1; }
stage=$(mktemp "$directory/.seed.XXXXXXXX")
trap 'rm -f "$stage"' EXIT
cp "$source_file" "$stage"
verify "$stage" || { echo "Copy checksum mismatch." >&2; exit 1; }
# Atomic publication without replacing a file created concurrently.
ln "$stage" "$target"
echo "Seeded verified model. Relaunch the app and tap Load."
