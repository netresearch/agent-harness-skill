#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: Lufox Digital GmbH
# tests/fast-check-parity-checkpoint.sh — run checkpoint AH-36 against fixtures.
#
# AH-36 is a multi-line pattern, run by the assessment runner as
# `bash <file>` from the assessed repository: exit 0 is a pass, anything else
# a fail. It passes when no CI file names a fast-check command, or when a hook
# config names one too. This test runs the pattern from checkpoints.yaml the
# same way.
#
# The fixtures hold no word of the command list other than the one a case is
# about.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
CHECKPOINTS="$ROOT/skills/agent-harness/checkpoints.yaml"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# yq reads the pattern. Missing it locally is a skip; in CI it is a failure,
# so the checkpoint is never left untested without a red job saying so.
if ! command -v yq >/dev/null 2>&1; then
    if [[ "${CI:-}" == "true" ]]; then
        echo "FAIL: yq not installed, AH-36 not tested"
        exit 1
    fi
    echo "SKIP: yq not installed"
    exit 0
fi

PATTERN="$WORK/ah36.sh"
yq -r '.mechanical[] | select(.id == "AH-36") | .pattern' "$CHECKPOINTS" > "$PATTERN"
if [[ ! -s "$PATTERN" ]] || ! grep -q '^K1=' "$PATTERN"; then
    echo "FAIL: AH-36 pattern not found in $CHECKPOINTS"
    exit 1
fi

fail=0
check() { # check <name> <expected> <actual>
    local name="$1" expected="$2" actual="$3"
    if [[ "$expected" == "$actual" ]]; then
        echo "  ok   $name"
    else
        echo "  FAIL $name: expected '$expected', got '$actual'"
        fail=1
    fi
}

# ah36 <file> <content> [<file> <content> ...] -> pass|fail
ah36() {
    local d file content
    d=$(mktemp -d "$WORK/repo.XXXXXX")
    while [[ $# -ge 2 ]]; do
        file="$1"
        content="$2"
        mkdir -p "$(dirname "$d/$file")"
        printf '%s\n' "$content" > "$d/$file"
        shift 2
    done
    if ( cd "$d" && "$BASH" "$PATTERN" ) >/dev/null 2>&1; then
        echo pass
    else
        echo fail
    fi
}

CI_FILE=.github/workflows/ci.yml
HOOK_FILE=.pre-commit-config.yaml
CI_TY='jobs:
  types:
    runs-on: ubuntu-latest
    steps:
      - run: uvx ty check'

echo "AH-36 (CI/hook fast-check parity):"

# Controls the ty cases are measured against.
check "nothing configured passes" pass "$(ah36 README.md 'hello')"
check "CI with mypy and no hook fails" fail "$(ah36 "$CI_FILE" '      - run: mypy src')"

# ty is recognised by its command, `ty check`.
check "CI with uvx ty check and no hook fails" fail "$(ah36 "$CI_FILE" "$CI_TY")"
check "CI and hook both with ty check pass" pass \
    "$(ah36 "$CI_FILE" "$CI_TY" "$HOOK_FILE" '        entry: uv run ty check')"
check "hook with ty check at the start of a line passes" pass \
    "$(ah36 "$CI_FILE" "$CI_TY" .githooks/pre-commit 'ty check src')"

# Words that end in "ty" are not the command.
check "CI with only pretty check passes (no fast-check command)" pass \
    "$(ah36 "$CI_FILE" '      - run: echo pretty check')"
check "CI with only type check passes (no fast-check command)" pass \
    "$(ah36 "$CI_FILE" '      - name: type check')"
check "CI with only safety check passes (no fast-check command)" pass \
    "$(ah36 "$CI_FILE" '      - run: safety check')"
check "hook with only pretty check does not count for CI's ty check" fail \
    "$(ah36 "$CI_FILE" "$CI_TY" "$HOOK_FILE" '        entry: echo pretty check')"

# pyright is a command; the same letters inside "Copyright" are not.
check "CI with pyright and no hook fails" fail "$(ah36 "$CI_FILE" '      - run: pyright src')"
check "CI with only an SPDX Copyright header passes (no fast-check command)" pass \
    "$(ah36 "$CI_FILE" '# SPDX-FileCopyrightText: Example')"
check "hook with only an SPDX Copyright header does not count for CI's ty check" fail \
    "$(ah36 "$CI_FILE" "$CI_TY" "$HOOK_FILE" '# SPDX-FileCopyrightText: Example')"

echo
if [[ "$fail" -eq 0 ]]; then
    echo "All AH-36 tests passed"
else
    echo "Some AH-36 tests FAILED"
fi
exit "$fail"
