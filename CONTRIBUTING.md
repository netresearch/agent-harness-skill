<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
<!-- SPDX-FileCopyrightText: Lufox Digital GmbH -->

# Contributing to agent-harness-skill

The organisation-wide rules apply: [Contributing to Netresearch Projects](https://github.com/netresearch/.github/blob/main/CONTRIBUTING.md) covers commit messages, commit signing, the DCO sign-off and the pull request flow. This file adds what is specific to this repository.

## Setup

You need `bash`, `git`, `python3`, [`shellcheck`](https://www.shellcheck.net/), [`yq`](https://github.com/mikefarah/yq) and [`jq`](https://jqlang.org/). Install the hooks once after cloning:

```bash
pre-commit install
```

The hooks are listed in `.pre-commit-config.yaml`.

### Scripts in `Build/`

`pre-commit install` does not install the three scripts in `Build/`, and no workflow runs them. Use them as follows, from the repository root:

- `Build/hooks/pre-push` checks that `.claude-plugin/plugin.json`, `composer.json` and `renovate.json` parse as JSON and that `.claude-plugin/plugin.json` and `SKILL.md` state the same version. Install it as the Git pre-push hook with `ln -s "$PWD/Build/hooks/pre-push" "$(git rev-parse --git-path hooks)/pre-push"`. The pre-push slot is free because `.pre-commit-config.yaml` installs only the pre-commit hook.
- `Build/hooks/pre-commit` checks that the `SKILL.md` body has at most 500 lines, the limit `validate-skill.sh` enforces, and fails when `git diff --cached --check` reports whitespace errors or conflict markers in the staged changes. The pre-commit slot belongs to the pre-commit framework, so run it by hand: `bash Build/hooks/pre-commit`.
- `Build/Scripts/check-plugin-version.sh v<version>` checks that a release tag matches the version in `.claude-plugin/plugin.json`. Run it before pushing a `v*` tag.

## Tests

### Running them locally

From the repository root:

```bash
bash tests/shipped-checkpoints.sh
bash tests/verify-harness-runs.sh
bash tests/fast-check-parity-checkpoint.sh
bash tests/build-pre-commit-hook.sh
pre-commit run --all-files
```

CI's markdown lint checks only the Markdown files in the repository root; `pre-commit run --all-files` checks every Markdown file.

### Where CI runs them

| Workflow | What it runs |
| --- | --- |
| `.github/workflows/tests.yml` (Skill Tests) | Every `tests/**/*.sh` file, through the `tests.yml` reusable workflow of `netresearch/skill-repo-skill`. A failing file fails the job. |
| `.github/workflows/lint.yml` (Skill Validation) | `validate-skill.sh`, the plugin manifest sync check, markdownlint on the root Markdown files, yamllint, actionlint, a JSON syntax check, the plugin version format and SKILL.md version match, ShellCheck on every `*.sh` file, Python lint, and the checkpoint schema check. |
| `.github/workflows/harness-verify.yml` (Harness Verification) | AGENTS.md length, the links in AGENTS.md, the documented commands, documentation drift, and `docs/ARCHITECTURE.md`. |
| `.github/workflows/security.yml` | See [Governance and policies](README.md#governance-and-policies). |

All four run on every pull request to `main`.

### What the tests cover

- `tests/shipped-checkpoints.sh` runs `skills/agent-harness/scripts/run-shipped-checkpoints.sh` against a stub checkpoint runner and passes without network access. It asserts the exit code and the output for a passing skill, a failing checkpoint of severity `error` (gates) and of severity `warning` (does not gate), a blocked checkpoint, a skill that does not apply, and every broken declaration (a file that does not parse, no `skills` list, missing file, unfetchable repository, entry without `ref`). It also runs `verify-harness.sh` on four fixture repositories and asserts the severity of the `.harness/checkpoints.yml` finding for each combination of declaration and CI job.
- `tests/verify-harness-runs.sh` asserts that `skills/agent-harness/scripts/verify-harness.sh` prints a complete report in a repository with and without an `origin` remote. It also asserts the verdicts of the hooks check for the `captainhook/hook-installer` plugin, with jq, php or python3 as the only JSON parser and with none; the platform detected from the remote's host and from the CI variables of GitHub, GitHub Enterprise Server, Forgejo and Gitea; the GitLab `include: local` forms; where the shipped-checkpoint check finds the runner, and that a comment naming it does not count; the `.github/PULL_REQUEST_TEMPLATE.md` path on Forgejo/Gitea; and that the composer script check skips built-in composer commands and reports a missing user-defined script.
- `tests/hook-autosetup-checkpoint.sh` runs the pattern of checkpoint AH-21 from `skills/agent-harness/checkpoints.yaml` with `bash`, as the assessment runner runs a multi-line pattern, and asserts pass or fail for each way of activating the hooks, including the `captainhook/hook-installer` cases of `verify-harness.sh`.
- `tests/fast-check-parity-checkpoint.sh` runs the pattern of checkpoint AH-36 the same way and asserts its verdict when CI runs a fast-check command with and without a hook config that names one. It covers the Python type checker ty, recognised by its command `ty check`, and asserts that "pretty check", "type check" and "safety check" do not count as that command.
- `tests/build-pre-commit-hook.sh` runs `Build/hooks/pre-commit` against fixture skills and asserts that it accepts a body of 500 lines, rejects one of 501 lines, accepts this repository's `SKILL.md`, and rejects a staged line with trailing whitespace.

The other checks in `verify-harness.sh` (Level 1 and 2 apart from the CI check and the composer script check, drift, the other hook mechanisms, the PR template on GitHub and GitLab) have no test of their own.

### Reading a failure

Each case prints one line: `ok <case>` or `FAIL <case>: expected '<value>', got '<value>'`. A file with a failing case exits 1; in CI the job then marks the file with `::error file=<test file>::test failed`. `tests/shipped-checkpoints.sh` prints `SKIP: <tool> not installed` and exits 0 when `git`, `yq` or `jq` is missing, and `tests/hook-autosetup-checkpoint.sh` and `tests/fast-check-parity-checkpoint.sh` do the same without `yq` outside CI (with `CI=true` it fails instead). In `tests/verify-harness-runs.sh`, a case that needs a JSON parser (`jq`, `php` or `python3`) that is not installed prints `SKIP <case>: <tool> not installed` and the rest of the file runs; with `CI=true` the case prints `FAIL` and the file exits 1. A skipped run tested nothing: install the tool and run it again.

### Tests are required for new behaviour

A pull request that adds or changes behaviour of a script under `skills/agent-harness/scripts/` adds or updates a test under `tests/` that runs the script and asserts its exit code and output. A bug fix adds a case that fails without the fix. Passing the existing tests is not enough on its own. A new `tests/<name>.sh` is picked up by the Skill Tests job without further configuration.

Changes that touch only Markdown content (SKILL.md, references, docs) need no test. The reviewer checks this rule; the pull request template has a checklist item for it.

### Skill behavior cases

`skills/agent-harness/evals/evals.json` contains text-regression scenarios with
passing and failing samples. Validate their structure and sample assertions with
the `validate-evals.sh` shipped by `skill-repo-skill`, passing this file explicitly.
The adjacent `eval_queries.json` labels realistic selection requests and near
misses. These files do not run models or prove routing, tool execution, enforced
permissions or outcome quality. Those claims require separate isolated agent
runs with the skill installed normally and the actual transcript/outcome checked.

## Governance and security policies

See [Governance and policies](README.md#governance-and-policies) in the README.
