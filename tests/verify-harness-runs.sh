#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: Netresearch DTT GmbH
# tests/verify-harness-runs.sh — the verifier must produce a report.
#
# It ran under `set -euo pipefail` with an unguarded `git remote get-url
# origin | sed` in the PR-template check. Without an origin remote the
# pipeline exits non-zero and set -e kills the script there — before anything
# is rendered, with git's message swallowed by 2>/dev/null. The observable
# result was zero bytes and exit 2, which reads as a broken harness.
#
# That is the first state of the skill's own headline use case: a repository
# being made agent-ready has a git repo and usually no remote yet. So the
# property under test is not a message, it is that the verifier speaks at all.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
VERIFY="$ROOT/skills/agent-harness/scripts/verify-harness.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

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

mk_repo() { # mk_repo <name> <with-origin: y|n>
    local name="$1" with_origin="$2"
    local d="$WORK/$name"
    mkdir -p "$d/.github/workflows" "$d/docs"
    printf '# %s\n' "$name" > "$d/AGENTS.md"
    git init -q "$d"
    [[ "$with_origin" == y ]] && git -C "$d" remote add origin https://github.com/example/fixture.git
    printf '%s\n' "$d"
}

# Reports something, whatever the verdict: a verifier that renders nothing
# cannot be acted on, and its exit code alone does not say whether it judged
# the repository or died before looking at it.
speaks() { # speaks <repo-dir> -> "yes"/"no"
    local dir="$1" out
    out=$( cd "$dir" && PLATFORM=github bash "$VERIFY" --format=text 2>&1 )
    [[ -n "$out" ]] && echo yes || echo no
}

echo "verify-harness:"

r=$(mk_repo with-origin y)
check "a repository with an origin remote gets a report" yes "$(speaks "$r")"

# The regression. Same fixture, one difference.
r=$(mk_repo no-origin n)
check "a repository WITHOUT an origin remote gets one too" yes "$(speaks "$r")"

# Both must reach the same verdict — the remote is not an input to any check
# this fixture exercises, so a difference would mean the fix changed behaviour
# rather than stopping an abort.
verdict() {
    local dir="$1"
    ( cd "$dir" && PLATFORM=github bash "$VERIFY" --format=text 2>&1 ) | grep -c '^Summary:'
}
check "and the report is a complete one" "1" "$(verdict "$(mk_repo no-origin-2 n)")"

# captainhook/hook-installer activates the hooks as a composer plugin, with no
# post-install-cmd. Only an enabled plugin counts: requiring the package or
# listing it as `false` under allow-plugins activates nothing.
hooks_via() { # hooks_via <name> <composer.json content> -> "<exit code>|<hooks line>"
    local name="$1" content="$2" d out rc=0
    d=$(mk_repo "hooks-$name" y)
    # Otherwise complete at every level, so the hooks check alone decides the
    # exit code: 0 when it passes, 2 when its warning is the only finding.
    printf '# %s\n\n## Commands\n' "$name" > "$d/AGENTS.md"
    printf '# Architecture\n' > "$d/docs/ARCHITECTURE.md"
    printf 'name: h\n' > "$d/.github/workflows/harness-verify.yml"
    printf 'jobs:\n  cp:\n    steps:\n      - run: bash run-shipped-checkpoints.sh\n' \
        > "$d/.github/workflows/harness-checkpoints.yml"
    printf '## Summary\n' > "$d/.github/pull_request_template.md"
    mkdir -p "$d/.harness" && printf 'skills: []\n' > "$d/.harness/checkpoints.yml"
    printf '%s\n' "$content" > "$d/composer.json"
    out=$( cd "$d" && PLATFORM=github bash "$VERIFY" --format=text 2>&1 ) || rc=$?
    printf '%s|%s\n' "$rc" "$(grep -i 'git hooks auto-setup' <<<"$out")"
}
check "an enabled hook-installer plugin counts as hook auto-setup" \
    "0|  ✓ Git hooks auto-setup via captainhook/hook-installer (composer plugin)" \
    "$(hooks_via enabled '{"config": {"allow-plugins": {"captainhook/hook-installer": true}}}')"
check "a disabled hook-installer plugin does not" \
    "2|  ! No git hooks auto-setup detected (.envrc hooksPath, .husky/, a composer plugin installer, or composer.json post-install-cmd)" \
    "$(hooks_via disabled '{"config": {"allow-plugins": {"captainhook/hook-installer": false}}}')"
check "nor does requiring the package without enabling it" \
    "2|  ! No git hooks auto-setup detected (.envrc hooksPath, .husky/, a composer plugin installer, or composer.json post-install-cmd)" \
    "$(hooks_via required '{"require-dev": {"captainhook/hook-installer": "^1.0"}}')"
check "nor does the plugin name with true inside another string" \
    "2|  ! No git hooks auto-setup detected (.envrc hooksPath, .husky/, a composer plugin installer, or composer.json post-install-cmd)" \
    "$(hooks_via in-string '{"description": "captainhook/hook-installer: true", "config": {"allow-plugins": {"captainhook/hook-installer": false}}}')"

echo
if [[ "$fail" -eq 0 ]]; then
    echo "All verify-harness tests passed"
else
    echo "Some verify-harness tests FAILED"
fi
exit "$fail"
