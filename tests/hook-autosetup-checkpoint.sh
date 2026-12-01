#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: Netresearch DTT GmbH
# tests/hook-autosetup-checkpoint.sh — run checkpoint AH-21 against fixtures.
#
# AH-21 is a multi-line pattern. The assessment runner screens such a body as
# a script, writes it to a temp file and runs `bash <file>`: exit 0 is a pass,
# anything else a fail. This test runs the pattern from checkpoints.yaml the
# same way, so the verdicts below are the ones an assessment reports.
#
# Its composer.json half must agree with scripts/verify-harness.sh: the
# captainhook/hook-installer plugin counts when config.allow-plugins permits
# it, unless composer.lock or <vendor-dir>/composer/installed.json exists and
# does not list the package (#134, #137).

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
        echo "FAIL: yq not installed, AH-21 not tested"
        exit 1
    fi
    echo "SKIP: yq not installed"
    exit 0
fi

PATTERN="$WORK/ah21.sh"
yq -r '.mechanical[] | select(.id == "AH-21") | .pattern' "$CHECKPOINTS" > "$PATTERN"
if [[ ! -s "$PATTERN" ]] || ! grep -q 'captainhook/hook-installer' "$PATTERN"; then
    echo "FAIL: AH-21 pattern not found in $CHECKPOINTS"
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

# ah21 <file> <content> [<file> <content> ...] -> pass|fail, plus "+planted"
# when the fixture's PLANTED marker exists afterwards
# Each call gets a fresh directory: it runs in a command substitution, so a
# counter incremented here would not survive to the next call.
ah21() {
    local d file content
    d=$(mktemp -d "$WORK/repo.XXXXXX")
    while [[ $# -ge 2 ]]; do
        file="$1"
        content="$2"
        mkdir -p "$(dirname "$d/$file")"
        printf '%s\n' "$content" > "$d/$file"
        shift 2
    done
    # AH21_PATH, when set, is the only PATH the pattern sees.
    local verdict=fail
    if ( cd "$d" && PATH="${AH21_PATH:-$PATH}" "$BASH" "$PATTERN" ) >/dev/null 2>&1; then
        verdict=pass
    fi
    # A fixture's planted code leaves a PLANTED marker when it runs.
    [[ -e "$d/PLANTED" ]] && verdict+="+planted"
    echo "$verdict"
}

ENABLED='{"config": {"allow-plugins": {"captainhook/hook-installer": true}}, "require-dev": {"captainhook/hook-installer": "^1.0"}}'
UNREQUIRED='{"config": {"allow-plugins": {"captainhook/hook-installer": true}}}'

echo "AH-21 (git hooks auto-activate):"

# The alternatives that are not about the plugin keep their verdicts.
check "nothing configured fails" fail "$(ah21 README.md 'hello')"
check ".envrc with hooksPath passes" pass "$(ah21 .envrc 'git config core.hooksPath .githooks')"
check "package.json prepare script passes" pass "$(ah21 package.json '{"scripts": {"prepare": "husky"}}')"
check "composer.json post-install-cmd passes" pass \
    "$(ah21 composer.json '{"scripts": {"post-install-cmd": ["git config core.hooksPath .githooks"]}}')"
check "a .husky shim passes" pass "$(ah21 .husky/_/husky.sh 'git config core.hooksPath .husky')"

# The plugin, read as JSON (#134).
check "enabled and required passes" pass "$(ah21 composer.json "$ENABLED")"
# #137 reverses #134 here: without an installed-package list, a permitted
# plugin counts, because it is usually required transitively.
check "enabled, not required, no lock passes (#137)" pass "$(ah21 composer.json "$UNREQUIRED")"
check "key and true on separate lines pass (#134)" pass \
    "$(ah21 composer.json '{"config": {"allow-plugins": {"captainhook/hook-installer":
true}}, "require-dev": {"captainhook/hook-installer": "^1.0"}}')"
check "true under extra with allow-plugins false fails (#134)" fail \
    "$(ah21 composer.json '{"extra": {"captainhook/hook-installer": true}, "config": {"allow-plugins": {"captainhook/hook-installer": false}}, "require-dev": {"captainhook/hook-installer": "^1.0"}}')"
check "allow-plugins true as a whole with the package required passes (#134)" pass \
    "$(ah21 composer.json '{"config": {"allow-plugins": true}, "require": {"captainhook/hook-installer": "^1.0"}}')"
check "disabled plugin fails" fail \
    "$(ah21 composer.json '{"config": {"allow-plugins": {"captainhook/hook-installer": false}}, "require-dev": {"captainhook/hook-installer": "^1.0"}}')"
check "invalid JSON fails" fail "$(ah21 composer.json '{"captainhook/hook-installer": true')"
check "an escaped slash in the package name is the same key" pass \
    "$(ah21 composer.json '{"config": {"allow-plugins": {"captainhook\/hook-installer": true}}, "require-dev": {"captainhook\/hook-installer": "^1.0"}}')"

# #137: an installed-package list decides whether a permitted plugin is there.
# The t3x-nr-image-optimize shape: allowed, required only through
# netresearch/typo3-ci-workflows, vendor-dir .Build/vendor, no composer.lock.
IMAGE_OPTIMIZE='{"require-dev": {"netresearch/typo3-ci-workflows": "^2.3.1"}, "config": {"vendor-dir": ".Build/vendor", "allow-plugins": {"captainhook/hook-installer": true, "typo3/class-alias-loader": true}}}'
# Directly required, so a pass before #137 could come only from that entry.
REQUIRED_BUILD='{"require-dev": {"captainhook/hook-installer": "^1.0"}, "config": {"vendor-dir": ".Build/vendor", "allow-plugins": {"captainhook/hook-installer": true}}}'
LOCK_WITHOUT='{"packages": [{"name": "typo3/cms-core"}], "packages-dev": [{"name": "netresearch/typo3-ci-workflows"}]}'
LOCK_WITH='{"packages": [{"name": "typo3/cms-core"}], "packages-dev": [{"name": "captainhook/hook-installer"}]}'
INSTALLED_WITHOUT='{"packages": [{"name": "typo3/cms-core"}], "dev": true}'
INSTALLED_WITH='{"packages": [{"name": "captainhook/hook-installer"}], "dev": true}'
check "t3x-nr-image-optimize shape: allowed, transitive, no lock passes (#137)" pass \
    "$(ah21 composer.json "$IMAGE_OPTIMIZE")"
check "allowed, composer.lock without the package fails (#137)" fail \
    "$(ah21 composer.json "$REQUIRED_BUILD" composer.lock "$LOCK_WITHOUT")"
check "allowed, composer.lock with the package in packages-dev passes (#137)" pass \
    "$(ah21 composer.json "$IMAGE_OPTIMIZE" composer.lock "$LOCK_WITH")"
check "allowed, .Build/vendor installed.json without the package fails (#137)" fail \
    "$(ah21 composer.json "$REQUIRED_BUILD" .Build/vendor/composer/installed.json "$INSTALLED_WITHOUT")"
check "allowed, .Build/vendor installed.json with the package passes (#137)" pass \
    "$(ah21 composer.json "$IMAGE_OPTIMIZE" .Build/vendor/composer/installed.json "$INSTALLED_WITH")"
check "allowed, vendor/ installed.json as a top-level array with the package passes (#137)" pass \
    "$(ah21 composer.json '{"config": {"allow-plugins": true}}' vendor/composer/installed.json '[{"name": "captainhook/hook-installer"}]')"
check "allowed, composer.lock with it but installed.json without it fails (#137)" fail \
    "$(ah21 composer.json "$REQUIRED_BUILD" composer.lock "$LOCK_WITH" .Build/vendor/composer/installed.json "$INSTALLED_WITHOUT")"
check "allowed, an unreadable composer.lock fails (#137)" fail \
    "$(ah21 composer.json "$REQUIRED_BUILD" composer.lock '{"packages": [')"
check "not allowed, composer.lock with the package fails" fail \
    "$(ah21 composer.json '{"config": {"allow-plugins": {"captainhook/hook-installer": false}}}' composer.lock "$LOCK_WITH")"
# config.vendor-dir is chosen by the assessed repository. One that starts with
# `-` would reach jq as an option, one with `..` points outside the
# repository; both are treated as having no installed.json. Each fixture
# places an installed.json without the package where that vendor-dir points,
# so reading it would turn the verdict into a fail.
VENDOR_DASH='{"require-dev": {"captainhook/hook-installer": "^1.0"}, "config": {"vendor-dir": "-e", "allow-plugins": {"captainhook/hook-installer": true}}}'
VENDOR_OUTSIDE='{"require-dev": {"captainhook/hook-installer": "^1.0"}, "config": {"vendor-dir": "../outside", "allow-plugins": {"captainhook/hook-installer": true}}}'
check "vendor-dir -e is ignored, not passed as an option" pass \
    "$(ah21 composer.json "$VENDOR_DASH" -e/composer/installed.json "$INSTALLED_WITHOUT")"
check "vendor-dir ../outside is ignored, not read outside the repository" pass \
    "$(ah21 composer.json "$VENDOR_OUTSIDE" ../outside/composer/installed.json "$INSTALLED_WITHOUT")"

# Each parser alone reaches the same verdicts; with none, the plugin case
# fails, because a check that cannot read the file has not seen a pass.
only() { # only <jq|python3|none> <content> [<file> <content> ...] -> pass|fail
    local parser="$1" content="$2" bin tool p
    bin=$(mktemp -d "$WORK/bin-$parser.XXXXXX")
    for tool in cat grep "$parser"; do
        [[ "$tool" == none ]] && continue
        p=$(type -P "$tool") || { echo "MISSING:$tool"; return; }
        ln -sf "$p" "$bin/$tool"
    done
    shift 2
    AH21_PATH="$bin" ah21 composer.json "$content" "$@"
}
for parser in jq python3; do
    check "$parser alone: enabled and required passes" pass "$(only "$parser" "$ENABLED")"
    check "$parser alone: not required, no lock passes (#137)" pass "$(only "$parser" "$UNREQUIRED")"
    check "$parser alone: composer.lock without the package fails (#137)" fail \
        "$(only "$parser" "$REQUIRED_BUILD" composer.lock "$LOCK_WITHOUT")"
    check "$parser alone: .Build/vendor installed.json with the package passes (#137)" pass \
        "$(only "$parser" "$IMAGE_OPTIMIZE" .Build/vendor/composer/installed.json "$INSTALLED_WITH")"
    check "$parser alone: vendor-dir -e is ignored" pass \
        "$(only "$parser" "$VENDOR_DASH" -e/composer/installed.json "$INSTALLED_WITHOUT")"
done
check "no JSON parser: the plugin case fails" fail "$(only none "$ENABLED")"
# The pattern runs with the assessed repository as its working directory.
# Without python3 -I, `import json` would load a json.py planted there: the
# marker would appear and the verdict would change.
PLANTED_PY='open("PLANTED", "w").write("planted\n")
raise SystemExit(42)'
check "python3 alone: a json.py in the repository is not imported" pass \
    "$(only python3 "$ENABLED" json.py "$PLANTED_PY")"

echo
if [[ "$fail" -eq 0 ]]; then
    echo "All AH-21 tests passed"
else
    echo "Some AH-21 tests FAILED"
fi
exit "$fail"
