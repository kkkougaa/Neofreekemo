#!/usr/bin/env bash
# Builds and runs the unified merge arithmetic tests (plain C, any OS).
set -Eeuo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)/merge_core_test"
cc -std=c11 -Wall -Wextra -Werror -Isrc -x c src/Core/NFBMergeCore.m -x c tests/merge_core_test.c -o "$out"
"$out"
