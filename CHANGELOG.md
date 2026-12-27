# Changelog

All notable changes to this skill collection are documented in this file.
Versioning follows semver against `skillset.json`'s `version` field:

- **patch** — wording/documentation fixes with no schema or layout change.
- **minor** — new skill added, or new optional metadata/target support.
- **major** — breaking change to `skillset.json` schema, canonical frontmatter, or install layout.

## [1.10.0](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.9.0...v1.10.0) (2026-12-27)


### Features

* **directory:** add a plugin with the preserve-comments skill alone ([#66](https://github.com/vannt-dev/ai-engineering-skills/issues/66)) ([2de408d](https://github.com/vannt-dev/ai-engineering-skills/commit/2de408dde2732d5a5d1788dbdd1f8062c40b77f7))

## [1.9.0](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.8.0...v1.9.0) (2026-12-21)


### Features

* **cursor:** write globs from appliesTo for stack rules ([#59](https://github.com/vannt-dev/ai-engineering-skills/issues/59)) ([1ed3152](https://github.com/vannt-dev/ai-engineering-skills/commit/1ed315286931272ed62bcc2e59ba8c87bbb4ac34))
* **plugin:** add plugin/ for the Claude plugin directory ([#55](https://github.com/vannt-dev/ai-engineering-skills/issues/55)) ([ac07dc3](https://github.com/vannt-dev/ai-engineering-skills/commit/ac07dc3cdd6d6709f99f198381ab9f5b56756c2b))


### Bug Fixes

* **plugin:** name the directory copy polyglot-workflows ([#57](https://github.com/vannt-dev/ai-engineering-skills/issues/57)) ([77b2cb3](https://github.com/vannt-dev/ai-engineering-skills/commit/77b2cb3d2f125e2695a4e4c28555b386b1bd79e1))
* **skills:** drop build wrapper wording the directory refuses ([#60](https://github.com/vannt-dev/ai-engineering-skills/issues/60)) ([ae59f3f](https://github.com/vannt-dev/ai-engineering-skills/commit/ae59f3f33d8b48d4e04bfdebe32f375823a7b9e2))
* **skills:** drop build-tool command names the directory refuses ([#58](https://github.com/vannt-dev/ai-engineering-skills/issues/58)) ([7d974c9](https://github.com/vannt-dev/ai-engineering-skills/commit/7d974c97505089da8bef57b5bab913017532582b))
* **skills:** drop Java toolchain words the directory refuses ([#63](https://github.com/vannt-dev/ai-engineering-skills/issues/63)) ([400a987](https://github.com/vannt-dev/ai-engineering-skills/commit/400a9870729a632a3f81b25eb3879aa4597378fe))
* **skills:** drop the build file name the directory refuses ([#62](https://github.com/vannt-dev/ai-engineering-skills/issues/62)) ([043ba8c](https://github.com/vannt-dev/ai-engineering-skills/commit/043ba8c4f6c0e6596e2dad00917e4d18ff80ea06))

## [1.8.0](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.7.0...v1.8.0) (2026-12-16)


### Features

* **cursor:** generate a Cursor rule for each skill ([#53](https://github.com/vannt-dev/ai-engineering-skills/issues/53)) ([3a46513](https://github.com/vannt-dev/ai-engineering-skills/commit/3a46513b75b21a073910c978d849d92028dd72c2))

## [1.7.0](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.6.0...v1.7.0) (2026-12-08)


### Features

* **evals:** add should-not-open cases and a per-skill trigger report ([#50](https://github.com/vannt-dev/ai-engineering-skills/issues/50)) ([8eca66c](https://github.com/vannt-dev/ai-engineering-skills/commit/8eca66c4a5343bb88e2a972784fc786d5fcc52f4))

## [1.6.0](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.5.0...v1.6.0) (2026-11-15)


### Features

* **install:** add a POSIX shell installer and uninstaller ([#46](https://github.com/vannt-dev/ai-engineering-skills/issues/46)) ([23cb5d6](https://github.com/vannt-dev/ai-engineering-skills/commit/23cb5d6c27ff80aa36d3a1199218612c3e26fe21))

## [1.5.0](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.4.3...v1.5.0) (2026-10-29)


### Features

* compare two saved eval runs ([#37](https://github.com/vannt-dev/ai-engineering-skills/issues/37)) ([8393d22](https://github.com/vannt-dev/ai-engineering-skills/commit/8393d22ef20f494c7ad6441cf8314ea02e6fe231))

## [1.4.3](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.4.2...v1.4.3) (2026-10-25)


### Bug Fixes

* have plan-change apply every matching stack skill ([#36](https://github.com/vannt-dev/ai-engineering-skills/issues/36)) ([0418937](https://github.com/vannt-dev/ai-engineering-skills/commit/0418937bc2af71d1c0e21d079bba1b6cf841dd1c))
* keep the eval runner going when the CLI writes notices to stderr ([#33](https://github.com/vannt-dev/ai-engineering-skills/issues/33)) ([883ca42](https://github.com/vannt-dev/ai-engineering-skills/commit/883ca422757484b7a06198e9640d76ff7ae36296))

## [1.4.2](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.4.1...v1.4.2) (2026-10-25)


### Bug Fixes

* open implement-change for diff-only requests and cover every output mode ([#31](https://github.com/vannt-dev/ai-engineering-skills/issues/31)) ([dd52f47](https://github.com/vannt-dev/ai-engineering-skills/commit/dd52f4794c83a9996bd9f9c684d0e590eb055cbe))

## [1.4.1](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.4.0...v1.4.1) (2026-10-23)


### Bug Fixes

* install Claude Code skills with Universal too ([#27](https://github.com/vannt-dev/ai-engineering-skills/issues/27)) ([785cb2f](https://github.com/vannt-dev/ai-engineering-skills/commit/785cb2f09e410fc5edfe4504f9cc30abf1f851c0))

## [1.4.0](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.3.0...v1.4.0) (2026-10-23)


### Features

* plain-language review findings, a reuse-first build order and shortcut-ledger ([#24](https://github.com/vannt-dev/ai-engineering-skills/issues/24)) ([d7e8b03](https://github.com/vannt-dev/ai-engineering-skills/commit/d7e8b03f7aa8982f893667633a5a8266fd3e16a6))


### Bug Fixes

* install Claude Code skills flat, where Claude Code finds them ([#26](https://github.com/vannt-dev/ai-engineering-skills/issues/26)) ([714771c](https://github.com/vannt-dev/ai-engineering-skills/commit/714771ccb2192a139faab96a35f3a0fa470f5ed5))

## [1.3.0](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.2.1...v1.3.0) (2026-10-20)


### Features

* install the collection from a Claude Code plugin marketplace ([95550af](https://github.com/vannt-dev/ai-engineering-skills/commit/95550af518c7f4816282c02d511f81c76a7858b2))
* install the collection from a Claude Code plugin marketplace ([b0b11ea](https://github.com/vannt-dev/ai-engineering-skills/commit/b0b11ea7baad8c4574d36530c90c54a3715c162f))

## [1.2.1](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.2.0...v1.2.1) (2026-10-11)


### Bug Fixes

* **review-code:** open on any request to review code or judge review evidence ([#15](https://github.com/vannt-dev/ai-engineering-skills/issues/15)) ([3df661f](https://github.com/vannt-dev/ai-engineering-skills/commit/3df661f96506db3757eca1eb17c917465e669931))

## [1.2.0](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.1.1...v1.2.0) (2026-10-11)


### Features

* add challenge-review and preserve-comments skills ([#10](https://github.com/vannt-dev/ai-engineering-skills/issues/10)) ([d761b2d](https://github.com/vannt-dev/ai-engineering-skills/commit/d761b2d65639170110bab62b91cdb87e066933d0))

## [1.1.1](https://github.com/vannt-dev/ai-engineering-skills/compare/v1.1.0...v1.1.1) (2026-09-28)


### Bug Fixes

* **ci:** decompress the Antigravity installer, which is now served gzip-encoded ([#7](https://github.com/vannt-dev/ai-engineering-skills/issues/7)) ([57fa169](https://github.com/vannt-dev/ai-engineering-skills/commit/57fa1699ef3db3cb1fe194943782b4d59ca53e5d))

## 1.1.0 - 2026-09-22

- Added explicit freshness guidance for review evidence and two evaluation fixtures for delegated review and stale results.
- Existing managed installations can upgrade with `-Overwrite`; unrelated skills remain untouched. Optional registry metadata retains schema version 2.

- Added a responsive project landing page with all 15 skills, category/search filters, preview-first installation commands, clipboard fallback, browser checks and a GitHub Pages workflow.
- Return a successful tooling-suite exit code after expected negative fixtures, including PowerShell command wrappers used by CI.
- Fixed registry metadata validation to reject explicit null lists, uppercase tags, and tags longer than the schema's 32-character limit; added regression fixtures.
- Added optional machine-readable registry metadata to `skillset.json`: per-skill `appliesTo` globs and `tags`. Harnesses such as Junto use them to select a small, predictable set of skills for the files that changed instead of loading every skill. The metadata lives in the manifest because canonical `SKILL.md` frontmatter only allows `name` and `description`.
- Extended `skillset.schema.json` and `validate-skills.ps1` to validate `appliesTo` and `tags`.
- `review-code` now says how to review when the harness supplies a resolved file list, requirement background, or review-tool output.

## 1.0.0 — 2026-09-09

- Updated Antigravity user installation to the current global skills location, `~/.gemini/config/skills`; project installation remains under `.agents/skills`.
- Hardened `-Overwrite` so paths without a valid collection receipt require the additional `-ForceOverwriteUnmanaged` switch.
- Fixed `implement-change` stack routing to include `dart-engineering`, and added validation that keeps its explicit stack inventory synchronized with `skillset.json`.
- Strengthened validation for full semantic versions, description length, OpenAI interface metadata nesting, missing JSON properties, and multi-error reporting.
- Expanded installer and validator coverage from 13 to 21 functional tests, including negative fixtures, legacy Antigravity migration, receipt ownership boundaries, and optional Claude CLI plugin validation.
- Documented OpenCode V2 recursive discovery and precedence behavior for Universal installations.
- Pinned the GitHub Actions checkout dependency to the v4.4.0 commit digest.
- Made installation transactional across destinations with pre-staging, same-volume backups, automatic rollback, and cleanup of receipt-owned skills removed from the current manifest.
- Added a receipt-scoped transactional uninstaller with `-WhatIf` support and malformed-receipt refusal.
- Added published JSON Schemas for the collection manifest, installation receipt, and Codex/Claude plugin metadata.
- Added four behavioral eval cases, dependency-free fixture validation, and a cost-capped Claude CLI eval runner.
- Added scheduled/manual consumer smoke CI for Codex, Claude Code, OpenCode stable/V2, and Antigravity.

## 0.4.0 — 2026-09-06

- Added the `dart-engineering` stack skill: null-safety soundness, Flutter widget lifecycle and disposal, `BuildContext`-across-`await` safety, generated-file handling, and platform-channel contract guidance.

## 0.3.0 — 2026-09-06

- Added the `checkpoint-progress` workflow skill: teaches any agent to check for an existing handoff note before resuming multi-session work, and to write a structured, platform-agnostic one (`docs/handoff/<topic>-<date>.md`) before a session ends with work in flight, runs low on context, or hands off to a different agent or tool.

## 0.2.0 — 2026-09-06

- Rewrote `scripts/install-skills.ps1`: preflight collision detection across all planned destinations before any copy, `-Overwrite` now replaces managed skill directories wholesale (removing stale files) instead of merging, installer runs the validator before installing, and every install writes a `.ai-engineering-skills.receipt.json` with collection/version/target/scope/timestamp/skill list. Adds `-WhatIf` support.
- Rewrote `scripts/validate-skills.ps1` with a dependency-free YAML frontmatter parser: duplicate-field and duplicate-skill-name detection, folder-name-matches-`name` check, `skillset.json` category/semver validation, relative Markdown link checking (now skips fenced/inline code spans), and parsing of both plugin manifests. `agents/openai.yaml` is treated as optional Codex metadata rather than required.
- Added `scripts/test-tooling.ps1`, a functional test suite covering installer behavior across targets, scopes, collisions, `-Overwrite` cleanup, non-collection-skill preservation, and `-WhatIf`.
- Added the `implement-change` workflow skill.
- Added `.claude-plugin/plugin.json` and `.codex-plugin/plugin.json` native plugin manifests.
- Added `.github/workflows/validate.yml` CI matrix (Ubuntu, Windows, macOS) running the validator and test suite on every push/PR.
- Added `.gitattributes` to normalize line endings to LF.
- Added `LICENSE` (MIT).

## 0.1.0 — 2026-09-05

- Initial cross-language engineering skill set: 7 workflow skills and 6 stack skills, `skillset.json` schema version 1, each skill shipping optional `agents/openai.yaml` Codex UI metadata.
