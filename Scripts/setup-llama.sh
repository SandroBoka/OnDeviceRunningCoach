#!/bin/bash
# b13368's release zip omits the simulator. Build both slices from the same commit.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
cd .build
revision=7b923e60af99239b876f33c192b736623ab573cf
sha=f9de435f3b356d0be32198a3db551c100dcf2f6a4c85afb9c0f69a986a422fc0
archive=llama-source.tar.gz

verify_slices() {
    for slice in ios-arm64 ios-arm64-simulator; do
        local framework="$1/$slice/llama.framework"
        [[ -s "$framework/Headers/llama.h" && -s "$framework/Modules/module.modulemap" ]] || return 1
        xcrun lipo "$framework/llama" -verify_arch arm64 || return 1
    done
}
if [[ -f llama.version && "$(cat llama.version)" == "$revision" ]] && verify_slices llama.xcframework; then
    echo "llama.cpp b13368 is ready."
    exit 0
fi

if ! command -v cmake >/dev/null; then
    # Keep optional build tools local to this checkout.
    export PATH="$PWD/tools/cmake/data/bin:$PATH"
    if ! command -v cmake >/dev/null; then
        python3 -m pip install --no-cache-dir --target tools 'cmake==3.31.6'
    fi
fi
stage=$(mktemp -d "$PWD/llama.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
checksum() {
    printf '%s  %s\n' "$sha" "$1" | shasum -a 256 -c - >/dev/null 2>&1
}
if ! checksum "$archive"; then
    curl -fsSL --retry 3 "https://codeload.github.com/ggml-org/llama.cpp/tar.gz/$revision" -o "$stage/$archive"
    checksum "$stage/$archive" || { echo "Unexpected llama.cpp source checksum" >&2; exit 1; }
    mv "$stage/$archive" "$archive"
fi
tar -xzf "$archive" -C "$stage" --strip-components=1
(
    cd "$stage"
    # This project only targets Apple Silicon simulators. Keep upstream's embedded Metal library.
    sed -i '' -e 's/arm64;x86_64/arm64/g' -e 's/arm64 x86_64/arm64/g' build-xcframework.sh
    bash build-xcframework.sh ios-sim ios-device
)
framework="$stage/build-apple/llama.xcframework"
verify_slices "$framework" || { echo "Missing iOS slices" >&2; exit 1; }
if [[ -d llama.xcframework ]]; then mv llama.xcframework "$stage/old"; fi
mv "$framework" llama.xcframework
echo "$revision" > llama.version
echo "Prepared llama.cpp b13368."
