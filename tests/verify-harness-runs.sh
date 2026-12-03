#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: Lufox Digital GmbH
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
hooks_via() { # hooks_via <name> <composer.json content> [<file> <content> ...] -> "<exit code>|<hooks line>"
    local name="$1" content="$2" d out rc=0 file body
    shift 2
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
    # Further files, such as composer.lock or <vendor-dir>/composer/installed.json.
    while [[ $# -ge 2 ]]; do
        file="$1"
        body="$2"
        mkdir -p "$(dirname "$d/$file")"
        printf '%s\n' "$body" > "$d/$file"
        shift 2
    done
    # PLANT_JSON_PY=1: the assessed repository ships a json.py that leaves a
    # marker and exits 42 when Python imports it from the working directory.
    if [[ -n "${PLANT_JSON_PY:-}" ]]; then
        printf 'open("PLANTED", "w").write("planted\\n")\nraise SystemExit(42)\n' > "$d/json.py"
    fi
    out=$( cd "$d" && PLATFORM=github bash "$VERIFY" --format=text 2>&1 ) || rc=$?
    printf '%s|%s\n' "$rc" "$(grep -i 'git hooks auto-setup' <<<"$out")"
}
NO_HOOKS="2|  ! No git hooks auto-setup detected (.envrc hooksPath, .husky/, a composer plugin installer, or composer.json post-install-cmd)"
VIA_PLUGIN="0|  ✓ Git hooks auto-setup via captainhook/hook-installer (composer plugin)"
check "an enabled and required hook-installer plugin counts as hook auto-setup" \
    "$VIA_PLUGIN" \
    "$(hooks_via enabled '{"config": {"allow-plugins": {"captainhook/hook-installer": true}}, "require-dev": {"captainhook/hook-installer": "^1.0"}}')"
# #137: a permitted plugin counts without a direct require entry when no
# installed-package list exists, because it is usually required transitively.
# #134 made this case fail; #137 reverses that.
check "an enabled plugin that no require lists counts without a lock (#137)" \
    "$VIA_PLUGIN" \
    "$(hooks_via enabled-not-required '{"config": {"allow-plugins": {"captainhook/hook-installer": true}}}')"
# #134: key and value on separate lines are the same JSON.
check "an enabled plugin with key and true on separate lines counts (#134)" \
    "$VIA_PLUGIN" \
    "$(hooks_via split-line '{"config": {"allow-plugins": {"captainhook/hook-installer":
true}}, "require-dev": {"captainhook/hook-installer": "^1.0"}}')"
# #134: true under extra while allow-plugins says false.
check "true under extra does not count when allow-plugins says false (#134)" \
    "$NO_HOOKS" \
    "$(hooks_via under-extra '{"extra": {"captainhook/hook-installer": true}, "config": {"allow-plugins": {"captainhook/hook-installer": false}}, "require-dev": {"captainhook/hook-installer": "^1.0"}}')"
check "allow-plugins true as a whole counts when the package is required (#134)" \
    "$VIA_PLUGIN" \
    "$(hooks_via allow-all '{"config": {"allow-plugins": true}, "require": {"captainhook/hook-installer": "^1.0"}}')"
check "a disabled hook-installer plugin does not" \
    "2|  ! No git hooks auto-setup detected (.envrc hooksPath, .husky/, a composer plugin installer, or composer.json post-install-cmd)" \
    "$(hooks_via disabled '{"config": {"allow-plugins": {"captainhook/hook-installer": false}}}')"
check "nor does requiring the package without enabling it" \
    "2|  ! No git hooks auto-setup detected (.envrc hooksPath, .husky/, a composer plugin installer, or composer.json post-install-cmd)" \
    "$(hooks_via required '{"require-dev": {"captainhook/hook-installer": "^1.0"}}')"
check "nor does the plugin name with true inside another string" \
    "2|  ! No git hooks auto-setup detected (.envrc hooksPath, .husky/, a composer plugin installer, or composer.json post-install-cmd)" \
    "$(hooks_via in-string '{"description": "captainhook/hook-installer: true", "config": {"allow-plugins": {"captainhook/hook-installer": false}}}')"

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
check "t3x-nr-image-optimize shape: allowed, transitive, no lock counts (#137)" \
    "$VIA_PLUGIN" "$(hooks_via image-optimize "$IMAGE_OPTIMIZE")"
check "allowed, composer.lock without the package does not count (#137)" \
    "$NO_HOOKS" "$(hooks_via lock-without "$REQUIRED_BUILD" composer.lock "$LOCK_WITHOUT")"
check "allowed, composer.lock with the package in packages-dev counts (#137)" \
    "$VIA_PLUGIN" "$(hooks_via lock-with "$IMAGE_OPTIMIZE" composer.lock "$LOCK_WITH")"
check "allowed, .Build/vendor installed.json without the package does not count (#137)" \
    "$NO_HOOKS" "$(hooks_via installed-without "$REQUIRED_BUILD" .Build/vendor/composer/installed.json "$INSTALLED_WITHOUT")"
check "allowed, .Build/vendor installed.json with the package counts (#137)" \
    "$VIA_PLUGIN" "$(hooks_via installed-with "$IMAGE_OPTIMIZE" .Build/vendor/composer/installed.json "$INSTALLED_WITH")"
check "allowed, vendor/ installed.json as a top-level array with the package counts (#137)" \
    "$VIA_PLUGIN" "$(hooks_via installed-array '{"config": {"allow-plugins": true}}' vendor/composer/installed.json '[{"name": "captainhook/hook-installer"}]')"
check "allowed, composer.lock with it but installed.json without it does not count (#137)" \
    "$NO_HOOKS" "$(hooks_via lock-and-installed "$REQUIRED_BUILD" composer.lock "$LOCK_WITH" .Build/vendor/composer/installed.json "$INSTALLED_WITHOUT")"
check "allowed, an unreadable composer.lock is no proof and does not count (#137)" \
    "$NO_HOOKS" "$(hooks_via lock-unreadable "$REQUIRED_BUILD" composer.lock '{"packages": [')"
check "not allowed, composer.lock with the package does not count" \
    "$NO_HOOKS" "$(hooks_via lock-not-allowed '{"config": {"allow-plugins": {"captainhook/hook-installer": false}}}' composer.lock "$LOCK_WITH")"
# config.vendor-dir is chosen by the assessed repository. One that starts with
# `-` would reach the parser as an option, one with `..` points outside the
# repository; both are treated as having no installed.json. Each fixture
# places an installed.json without the package where that vendor-dir points,
# so reading it would turn the verdict into a miss.
VENDOR_DASH='{"require-dev": {"captainhook/hook-installer": "^1.0"}, "config": {"vendor-dir": "-e", "allow-plugins": {"captainhook/hook-installer": true}}}'
VENDOR_OUTSIDE='{"require-dev": {"captainhook/hook-installer": "^1.0"}, "config": {"vendor-dir": "../outside", "allow-plugins": {"captainhook/hook-installer": true}}}'
check "vendor-dir -e is ignored, not passed as an option" \
    "$VIA_PLUGIN" "$(hooks_via vendor-dash "$VENDOR_DASH" -e/composer/installed.json "$INSTALLED_WITHOUT")"
check "vendor-dir ../outside is ignored, not read outside the repository" \
    "$VIA_PLUGIN" "$(hooks_via vendor-outside "$VENDOR_OUTSIDE" ../outside/composer/installed.json "$INSTALLED_WITHOUT")"

# jq is optional, so php and python3 stand in for it. Each parser alone must
# reach the same verdicts, and with none of them the plugin case is reported
# as not verifiable rather than passed. A bin directory holding only the
# tools the script needs, plus at most one parser, stands in for PATH.
with_only() { # with_only <parser|none> <name> <composer.json content> -> "<exit code>|<hooks line>"
    local parser="$1" name="$2" content="$3" bin tool path_dir
    shift 3
    bin="$WORK/bin-$parser-$name"
    mkdir -p "$bin"
    for tool in bash git grep sed awk find sort wc tr date mkdir cat head dirname env "$parser"; do
        [[ "$tool" == none ]] && continue
        path_dir=$(type -P "$tool") || { echo "MISSING:$tool"; return; }
        ln -sf "$path_dir" "$bin/$tool"
    done
    PATH="$bin" hooks_via "$parser-$name" "$content" "$@"
}
ENABLED='{"config": {"allow-plugins": {"captainhook/hook-installer": true}}, "require-dev": {"captainhook/hook-installer": "^1.0"}}'
UNREQUIRED='{"config": {"allow-plugins": {"captainhook/hook-installer": true}}}'
UNVERIFIABLE="2|  ! Git hooks auto-setup not verifiable: composer.json names captainhook/hook-installer, but it could not be read as JSON (needs jq, php or python3, and valid JSON)"
# A case whose parser or tool is not installed cannot run. Outside CI that is
# a SKIP line; under CI=true it fails, so CI never passes without the case.
check_tool() { # check_tool <name> <expected> <actual>
    local name="$1" expected="$2" actual="$3"
    if [[ "$actual" == MISSING:* ]]; then
        if [[ "${CI:-}" == "true" ]]; then
            echo "  FAIL $name: ${actual#MISSING:} not installed"
            fail=1
        else
            echo "  SKIP $name: ${actual#MISSING:} not installed"
        fi
        return
    fi
    check "$name" "$expected" "$actual"
}
for parser in jq php python3; do
    check_tool "$parser alone: enabled and required counts" "$VIA_PLUGIN" "$(with_only "$parser" on "$ENABLED")"
    check_tool "$parser alone: not required, no lock counts (#137)" "$VIA_PLUGIN" "$(with_only "$parser" off "$UNREQUIRED")"
    check_tool "$parser alone: composer.lock without the package does not count (#137)" "$NO_HOOKS" \
        "$(with_only "$parser" lock-without "$REQUIRED_BUILD" composer.lock "$LOCK_WITHOUT")"
    check_tool "$parser alone: .Build/vendor installed.json with the package counts (#137)" "$VIA_PLUGIN" \
        "$(with_only "$parser" installed-with "$IMAGE_OPTIMIZE" .Build/vendor/composer/installed.json "$INSTALLED_WITH")"
    check_tool "$parser alone: vendor-dir -e is ignored" "$VIA_PLUGIN" \
        "$(with_only "$parser" vendor-dash "$VENDOR_DASH" -e/composer/installed.json "$INSTALLED_WITHOUT")"
    check_tool "$parser alone: invalid JSON is not verifiable" "$UNVERIFIABLE" "$(with_only "$parser" bad '{"captainhook/hook-installer": true')"
done
check_tool "no JSON parser: reported as not verifiable, never passed" \
    "$UNVERIFIABLE" "$(with_only none on "$ENABLED")"
check_tool "no JSON parser: a composer.json without the package is a plain miss" \
    "$NO_HOOKS" "$(with_only none plain '{"require": {"php": "^8.2"}}')"
# python3 runs with the assessed repository as its working directory. Without
# -I, `import json` would load a json.py planted there: the marker would
# appear and the verdict would change.
planted() { # planted -> "<exit code>|<hooks line>|marker:<yes|no>"
    local res
    res=$(PLANT_JSON_PY=1 with_only python3 planted "$ENABLED")
    if [[ "$res" == MISSING:* ]]; then echo "$res"; return; fi
    printf '%s|marker:%s\n' "$res" "$([[ -e "$WORK/hooks-python3-planted/PLANTED" ]] && echo yes || echo no)"
}
check_tool "python3 alone: a json.py in the repository is not imported" \
    "$VIA_PLUGIN|marker:no" "$(planted)"
# JSON may write the slash as \/; a parser reads the same key.
check "an escaped slash in the package name is the same key" \
    "$VIA_PLUGIN" \
    "$(hooks_via escaped-slash '{"config": {"allow-plugins": {"captainhook\/hook-installer": true}}, "require-dev": {"captainhook\/hook-installer": "^1.0"}}')"

# --- platform detection and CI file discovery (#132, #133) -------------------
# Each run clears the variables a CI runner exports, so a case decides its
# platform from what it sets itself: GitHub Actions sets GITHUB_ACTIONS,
# GITHUB_SERVER_URL and GITHUB_API_URL for this very suite.
CI_VARS=(-u PLATFORM -u GITHUB_ACTIONS -u GITLAB_CI -u GITHUB_SERVER_URL
         -u GITHUB_API_URL -u FORGEJO_ACTIONS -u GITEA_ACTIONS)
verify_in() { # verify_in <dir> [VAR=value ...] -- <verify args...>
    local dir="$1" arg; shift
    local -a assigns=()
    while [[ $# -gt 0 ]]; do
        arg="$1"
        [[ "$arg" == "--" ]] && break
        assigns+=("$arg")
        shift
    done
    shift
    ( cd "$dir" && env "${CI_VARS[@]}" "${assigns[@]}" bash "$VERIFY" --format=text "$@" 2>&1 )
}
mk_plain() { # mk_plain <name> [origin url] -> dir with AGENTS.md and docs/ only
    local name="$1" origin="${2:-}"
    local d="$WORK/$name"
    mkdir -p "$d/docs"
    printf '# %s\n\n## Commands\n' "$name" > "$d/AGENTS.md"
    git init -q "$d"
    [[ -n "$origin" ]] && git -C "$d" remote add origin "$origin"
    printf '%s\n' "$d"
}
# The level-2 CI check names the file it wants, which shows the platform.
WANT_GITHUB="  ✗ CI harness workflow missing -- create .github/workflows/harness-verify.yml"
WANT_FORGEJO="  ✗ CI harness workflow missing -- create .forgejo/workflows/harness-verify.yml"
WANT_GITLAB="  ✗ CI harness workflow missing -- create .gitlab-ci.yml with a harness-verify job"
ci_line() { grep -E 'CI harness|CI config' || true; }

r=$(mk_plain repo-named-gitea git@github.com:org/gitea-tools.git)
check "a GitHub remote whose repository name holds 'gitea' is GitHub (#133)" \
    "$WANT_GITHUB" "$(verify_in "$r" -- --level=2 | ci_line)"
r=$(mk_plain repo-named-forgejo https://github.com/org/forgejo-mirror.git)
check "a GitHub remote whose repository name holds 'forgejo' is GitHub (#133)" \
    "$WANT_GITHUB" "$(verify_in "$r" -- --level=2 | ci_line)"
r=$(mk_plain repo-named-github git@gitlab.com:team/github-tools.git)
check "a gitlab.com remote whose repository name holds 'github' is GitLab (#133)" \
    "$WANT_GITLAB" "$(verify_in "$r" -- --level=2 | ci_line)"
r=$(mk_plain host-gitea ssh://git@gitea.example.org:2222/org/tools.git)
check "a gitea host is still Forgejo/Gitea" \
    "$WANT_FORGEJO" "$(verify_in "$r" -- --level=2 | ci_line)"

r=$(mk_plain ghes)
check "GitHub Enterprise Server on a custom hostname is GitHub (#133)" \
    "$WANT_GITHUB" "$(verify_in "$r" GITHUB_ACTIONS=true GITHUB_SERVER_URL=https://code.example.org -- --level=2 | ci_line)"
check "GHES with its /api/v3 API URL is GitHub" \
    "$WANT_GITHUB" "$(verify_in "$r" GITHUB_ACTIONS=true GITHUB_SERVER_URL=https://code.example.org GITHUB_API_URL=https://code.example.org/api/v3 -- --level=2 | ci_line)"
check "FORGEJO_ACTIONS=true marks Forgejo Actions" \
    "$WANT_FORGEJO" "$(verify_in "$r" GITHUB_ACTIONS=true FORGEJO_ACTIONS=true -- --level=2 | ci_line)"
check "GITEA_ACTIONS=true marks Gitea Actions" \
    "$WANT_FORGEJO" "$(verify_in "$r" GITHUB_ACTIONS=true GITEA_ACTIONS=true -- --level=2 | ci_line)"
check "an /api/v1 API URL marks Forgejo/Gitea Actions" \
    "$WANT_FORGEJO" "$(verify_in "$r" GITHUB_ACTIONS=true GITHUB_SERVER_URL=https://code.example.org GITHUB_API_URL=https://code.example.org/api/v1 -- --level=2 | ci_line)"
check "github.com Actions is GitHub" \
    "$WANT_GITHUB" "$(verify_in "$r" GITHUB_ACTIONS=true GITHUB_SERVER_URL=https://github.com GITHUB_API_URL=https://api.github.com -- --level=2 | ci_line)"

# GitLab include: local forms (#133). The harness job lives in ci.yml only.
gitlab_with() { # gitlab_with <name> <.gitlab-ci.yml content> -> dir
    local d
    d=$(mk_plain "$1")
    printf '%s\n' "$2" > "$d/.gitlab-ci.yml"
    printf 'harness-verify:\n  script: bash verify-harness.sh\n' > "$d/ci.yml"
    printf '%s\n' "$d"
}
FOUND_GITLAB="  ✓ CI harness job found in GitLab CI config"
check "include: { local: 'ci.yml' } is followed (#133)" \
    "$FOUND_GITLAB" "$(verify_in "$(gitlab_with inline "include: { local: 'ci.yml' }")" PLATFORM=gitlab -- --level=2 | ci_line)"
check "include: - local: '/ci.yml' is resolved from the repository root (#133)" \
    "$FOUND_GITLAB" "$(verify_in "$(gitlab_with slash "include:
  - local: '/ci.yml'")" PLATFORM=gitlab -- --level=2 | ci_line)"
check "include: - local: ci.yml is still followed" \
    "$FOUND_GITLAB" "$(verify_in "$(gitlab_with list "include:
  - local: ci.yml")" PLATFORM=gitlab -- --level=2 | ci_line)"
check "a commented include is not followed" \
    "  ! CI config exists (.gitlab-ci.yml) but no harness-verify job found" \
    "$(verify_in "$(gitlab_with commented "# include: { local: 'ci.yml' }
stages: [test]")" PLATFORM=gitlab -- --level=2 | ci_line)"

# Shipped-checkpoint wiring (#132): the runner is found where check_ci_workflow
# looks, and only in a line that runs it.
RUNS="  ✓ shipped checkpoints are declared and run in CI"
NOT_RUN="  ✗ .harness/checkpoints.yml declares checkpoints that no CI job runs — add the harness-checkpoints job, or the declaration enforces nothing"
shipped_line() { grep -F 'checkpoints' || true; }
with_declaration() { # with_declaration <name> -> dir with .harness/checkpoints.yml and a PR template
    local d
    d=$(mk_plain "$1")
    mkdir -p "$d/.harness" "$d/.github" "$d/.forgejo"
    printf 'skills: []\n' > "$d/.harness/checkpoints.yml"
    printf '## Summary\n' > "$d/.github/pull_request_template.md"
    printf '## Summary\n' > "$d/.forgejo/pull_request_template.md"
    printf '%s\n' "$d"
}
r=$(with_declaration gitlab-include)
mkdir -p "$r/ci"
printf "include:\n  - local: 'ci/checkpoints.yml'\n" > "$r/.gitlab-ci.yml"
printf 'harness-checkpoints:\n  script: bash run-shipped-checkpoints.sh\n' > "$r/ci/checkpoints.yml"
check "a runner in a GitLab include: local file is wiring (#132)" \
    "$RUNS" "$(verify_in "$r" PLATFORM=gitlab -- | shipped_line)"

r=$(with_declaration gitea-dir)
mkdir -p "$r/.gitea/workflows"
printf 'jobs:\n  cp:\n    steps:\n      - run: bash run-shipped-checkpoints.sh\n' > "$r/.gitea/workflows/checkpoints.yml"
check "a runner under .gitea/workflows is wiring on Forgejo/Gitea (#132)" \
    "$RUNS" "$(verify_in "$r" PLATFORM=forgejo -- | shipped_line)"

r=$(with_declaration comment-only)
mkdir -p "$r/.github/workflows"
printf 'jobs:\n  cp:\n    steps:\n      # run: bash run-shipped-checkpoints.sh\n      - run: echo nothing\n' > "$r/.github/workflows/checkpoints.yml"
check "a commented-out runner is not wiring (#132)" \
    "$NOT_RUN" "$(verify_in "$r" PLATFORM=github -- | shipped_line)"
printf 'jobs:\n  cp:\n    steps:\n      - run: echo nothing # later: bash run-shipped-checkpoints.sh\n' > "$r/.github/workflows/checkpoints.yml"
check "a runner in a trailing comment is not wiring" \
    "$NOT_RUN" "$(verify_in "$r" PLATFORM=github -- | shipped_line)"
printf 'jobs:\n  cp:\n    steps:\n      - run: bash run-shipped-checkpoints.sh\n' > "$r/.github/workflows/checkpoints.yml"
check "a runner in a run step is wiring" \
    "$RUNS" "$(verify_in "$r" PLATFORM=github -- | shipped_line)"

# An include: local path is a file name the assessed repository chooses. One
# named `-i` must reach sed and grep as a file, not as `sed -i`, which would
# rewrite the CI files in place. stdin is /dev/null, so a grep that took the
# name as an option cannot wait for input.
r=$(with_declaration dash-include)
printf "# harness config\ninclude:\n  - local: '-i'\n" > "$r/.gitlab-ci.yml"
printf 'harness-checkpoints:\n  script: bash run-shipped-checkpoints.sh\n' > "$r/-i"
dash_include() { # dash_include <dir> -> "<shipped line>|ci files unchanged:<yes|no>"
    local dir="$1" before after line
    before=$(cd "$dir" && sha256sum -- .gitlab-ci.yml ./-i)
    line=$(verify_in "$dir" PLATFORM=gitlab -- </dev/null | shipped_line)
    after=$(cd "$dir" && sha256sum -- .gitlab-ci.yml ./-i)
    printf '%s|ci files unchanged:%s\n' "$line" "$([[ "$before" == "$after" ]] && echo yes || echo no)"
}
check "an include: local file named -i is read, not taken as an option" \
    "$RUNS|ci files unchanged:yes" "$(dash_include "$r")"

# Forgejo and Gitea both read .github/PULL_REQUEST_TEMPLATE.md (#133 comment).
r=$(mk_plain forgejo-upper-template)
mkdir -p "$r/.github"
printf '## Summary\n' > "$r/.github/PULL_REQUEST_TEMPLATE.md"
check "Forgejo/Gitea: .github/PULL_REQUEST_TEMPLATE.md counts" \
    "  ✓ PR template exists (.github/PULL_REQUEST_TEMPLATE.md)" \
    "$(verify_in "$r" PLATFORM=forgejo -- | grep -F 'PR template' || true)"

# Built-in composer commands named in AGENTS.md are not scripts and need no
# entry in composer.json; a user-defined script does.
composer_line() { grep -E 'composer scripts verified|no matching composer.json script' || true; }
r=$(mk_plain composer-builtins)
printf '%s\n' "\`composer install\`" "\`composer test\`" >> "$r/AGENTS.md"
printf '{"scripts": {"test": "phpunit"}}\n' > "$r/composer.json"
check "a built-in composer command is not looked up as a script" \
    "  ✓ All composer scripts verified (2 scripts)" \
    "$(verify_in "$r" PLATFORM=github -- | composer_line)"
r=$(mk_plain composer-missing-script)
printf '%s\n' "\`composer install\`" "\`composer lint\`" >> "$r/AGENTS.md"
printf '{"scripts": {"test": "phpunit"}}\n' > "$r/composer.json"
check "a user-defined composer script without an entry is reported" \
    "  ! composer lint: no matching composer.json script (warning)" \
    "$(verify_in "$r" PLATFORM=github -- | composer_line)"

echo
if [[ "$fail" -eq 0 ]]; then
    echo "All verify-harness tests passed"
else
    echo "Some verify-harness tests FAILED"
fi
exit "$fail"
