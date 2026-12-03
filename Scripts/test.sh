#!/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
TEST_ROOT="$(mktemp -d /private/tmp/eggime-tests.XXXXXX)"
trap 'rm -rf "$TEST_ROOT"' EXIT
export CLANG_MODULE_CACHE_PATH="$TEST_ROOT/clang-modules"
export SWIFT_MODULECACHE_PATH="$TEST_ROOT/swift-modules"
OPTIONS=(--package-path "$PROJECT_ROOT" --disable-sandbox --disable-xctest --manifest-cache none --scratch-path "$TEST_ROOT/build" --cache-path "$TEST_ROOT/cache" --config-path "$TEST_ROOT/config" --security-path "$TEST_ROOT/security")
CLT_FRAMEWORKS='/Library/Developer/CommandLineTools/Library/Developer/Frameworks'
CLT_LIBRARIES='/Library/Developer/CommandLineTools/Library/Developer/usr/lib'
if [[ -d "$CLT_FRAMEWORKS/Testing.framework" ]]; then
    OPTIONS+=(-Xswiftc -F -Xswiftc "$CLT_FRAMEWORKS" -Xlinker -rpath -Xlinker "$CLT_FRAMEWORKS" -Xlinker -rpath -Xlinker "$CLT_LIBRARIES")
fi
swift test "${OPTIONS[@]}" "$@"
