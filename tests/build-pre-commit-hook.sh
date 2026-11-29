#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: Netresearch DTT GmbH
# tests/build-pre-commit-hook.sh — Build/hooks/pre-commit must enforce the
# SKILL.md limit that validate-skill.sh enforces, not a stricter one.
#
# The hook counted 500 WORDS over the body while validate-skill.sh (from
# netresearch/skill-repo-skill) allows 500 LINES. With a 558-word SKILL.md
# the hook exited 1 on main although every CI gate passed.
#
# The hook must also reject staged changes that `git diff --cached --check`
# reports (trailing whitespace, leftover conflict markers).

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
HOOK="$ROOT/Build/hooks/pre-commit"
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

mk_skill() { # mk_skill <name> <body-lines> <words-per-line>
    local name="$1" body_lines="$2" words_per_line="$3"
    local d="$WORK/$name" i
    mkdir -p "$d/skills/agent-harness"
    git init -q "$d"
    {
        printf -- '---\nname: agent-harness\ndescription: fixture\n---\n'
        for ((i = 0; i < body_lines; i++)); do
            printf 'word%.0s ' $(seq "$words_per_line")
            printf '\n'
        done
    } > "$d/skills/agent-harness/SKILL.md"
    printf '%s\n' "$d"
}

run_hook() { # run_hook <repo-dir> -> exit code
    local dir="$1"
    ( cd "$dir" && bash "$HOOK" >/dev/null 2>&1 )
    echo $?
}

echo "Build/hooks/pre-commit:"

r=$(mk_skill many-words 100 10)
check "a 100-line body with 1000 words passes" 0 "$(run_hook "$r")"

r=$(mk_skill at-limit 500 1)
check "a 500-line body passes" 0 "$(run_hook "$r")"

r=$(mk_skill over-limit 501 1)
check "a 501-line body fails" 1 "$(run_hook "$r")"
check "and says why" "ERROR: SKILL.md body exceeds 500 lines (501 lines)" \
    "$( cd "$r" && bash "$HOOK" 2>&1 | head -1 )"

# In a fixture repository, not in $ROOT: the hook also checks the staged
# index, and a developer's own staged work must not decide this case.
r=$(mk_skill own-skill 0 0)
cp "$ROOT/skills/agent-harness/SKILL.md" "$r/skills/agent-harness/SKILL.md"
check "this repository's own SKILL.md passes" 0 "$(run_hook "$r")"

# The whitespace check sat in an if-block with an empty body, so a staged
# line with trailing whitespace passed.
r=$(mk_skill staged-clean 10 1)
printf 'clean line\n' > "$r/notes.txt"
git -C "$r" add notes.txt
check "a staged file without whitespace errors passes" 0 "$(run_hook "$r")"

r=$(mk_skill staged-trailing 10 1)
printf 'trailing space \n' > "$r/notes.txt"
git -C "$r" add notes.txt
check "a staged line with trailing whitespace fails" 1 "$(run_hook "$r")"
check "and says why" "ERROR: staged changes contain whitespace errors (listed above)" \
    "$( cd "$r" && bash "$HOOK" 2>&1 | tail -1 )"

echo
if [[ "$fail" -eq 0 ]]; then
    echo "All pre-commit hook tests passed"
else
    echo "Some pre-commit hook tests FAILED"
fi
exit "$fail"
