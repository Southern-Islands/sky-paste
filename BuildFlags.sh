# Sourced by the Bash build and fixture scripts.
swift_flags=(-target "$(uname -m)-apple-macosx26.0" -swift-version 5 -parse-as-library)

configure_swift() {
    if [[ $# -gt 1 ]]; then return 64; fi
    mode=${1-debug}
    case "$mode" in
        debug)   flags=("${swift_flags[@]}" -Onone -g -DDEBUG) ;;
        release) flags=("${swift_flags[@]}" -O -whole-module-optimization -g) ;;
        *) echo "Expected debug or release" >&2; return 64 ;;
    esac
}

# Each run owns its executables, symbols and temporary files. Share only the module cache.
fixture_output() {
    root=$PWD
    local parent="$root/.build/$mode/$1"
    mkdir -p "$parent"
    out=$(mktemp -d "$parent/run.XXXXXXXX")
    export TMPDIR="$out/" CLANG_MODULE_CACHE_PATH="$root/.build/modules"
}

# swiftc -g can emit module sidecars in its working directory.
# Use absolute inputs and return to the project root to run fixtures.
compile() (
    cd "$out"
    xcrun swiftc "${flags[@]}" "$@"
)
