# Sourced by build.sh and test.sh from the repository root.
mkdir -p build/ModuleCache
swift_flags=(
    -target "$(uname -m)-apple-macosx13.0"
    -module-cache-path "$PWD/build/ModuleCache"
    -O
)

# The app and offline tests share everything except their entry points.
control_sources=()
for source in Sources/BoseControl/*.swift; do
    if [[ "$source" != Sources/BoseControl/BoseControlApp.swift ]]; then
        control_sources+=("$source")
    fi
done
