#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mkdir -p "$ROOT/.dist/tests"
xcrun clang++ -std=c++17 -fsanitize=undefined -g "$ROOT/Tests/USBTransportTests/UVCAssemblerTests.cpp" -o "$ROOT/.dist/tests/uvc-assembler-tests"
"$ROOT/.dist/tests/uvc-assembler-tests"
xcrun clang++ -std=c++17 -fsanitize=undefined -g "$ROOT/Tests/USBTransportTests/CommandPlanTests.cpp" -o "$ROOT/.dist/tests/command-plan-tests"
"$ROOT/.dist/tests/command-plan-tests"
