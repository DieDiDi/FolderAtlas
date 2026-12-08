#!/bin/zsh
set -eu
cd "$(dirname "$0")"

if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--gui" ) ]]; then
    print -u2 "Usage: $0 [--gui]"
    exit 2
fi

test_dir="$(mktemp -d "${TMPDIR:-/tmp}/FolderAtlasTests.XXXXXX")"
trap 'rm -rf -- "$test_dir"' EXIT
target="$(uname -m)-apple-macos14.0"
cache_dir="${TMPDIR:-/tmp}/FolderAtlasSwiftCache"

swiftc -swift-version 5 -target "$target" -module-cache-path "$cache_dir" \
    Sources/Library.swift Tests/LibraryChecks.swift -o "$test_dir/library-checks"
"$test_dir/library-checks"

if [[ ${1:-} == "--gui" ]]; then
    program_sources=()
    for source in Sources/*.swift; do
        if [[ "$source" != "Sources/App.swift" ]]; then
            program_sources+=("$source")
        fi
    done
    swiftc -swift-version 5 -target "$target" -module-cache-path "$cache_dir" \
        "${program_sources[@]}" Tests/BrowserChecks.swift -o "$test_dir/browser-checks"
    "$test_dir/browser-checks"
fi
