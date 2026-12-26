#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/build-common.sh

swiftc "${swift_flags[@]}" -warnings-as-errors -parse-as-library \
    "${control_sources[@]}" Sources/BoseCLI/Command.swift Tests/Evals.swift \
    -o build/evals
clang -Wall -Wextra -Werror -O2 Tests/idle.c -o build/idle
build/evals "$@"
