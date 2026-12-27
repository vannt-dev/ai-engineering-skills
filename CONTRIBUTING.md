# Contributing

## Adding a skill

1. Create `skills/<skill-name>/SKILL.md` with only the portable `name` and `description` frontmatter fields. `name` must match the directory name and use lowercase letters, digits, and hyphens.
2. Write `description` so it states what the skill does and when to use it (and, where relevant, when not to). This is the only signal an agent has to pick the right skill.
3. Add the skill to `skillset.json` with a `category` of `workflow` or `stack`.
4. Optionally add `skills/<skill-name>/agents/openai.yaml` with `interface.display_name`, `interface.short_description`, and `interface.default_prompt` (the default prompt must reference the skill as `$<skill-name>`). This is Codex-specific UI metadata and is never required.
5. Run `.\scripts\build-cursor-rules.ps1` to write its Cursor rule, `.cursor/rules/<skill-name>.mdc`. Run it again after any later change to the skill's `SKILL.md` or the files it links to.
   Then run `.\scripts\build-directory-plugin.ps1` to refresh `plugin/` and `plugin-preserve-comments/`, the copies submitted to the Claude plugin directory.
6. Run the checks below before opening a PR.

## Changing an existing skill

Keep changes scoped to the skill's own guidance. Do not introduce repository-specific architecture, business rules, or tooling assumptions into a canonical skill — those belong in a consuming repository's own project instructions.

## Required checks

```powershell
.\scripts\validate-skills.ps1
.\scripts\validate-evals.ps1
.\scripts\test-tooling.ps1
git diff --check
```

All four must pass with no errors before a change is committed. After a change to an install or uninstall script, also run `sh scripts/test-install-sh.sh` (in Git Bash on Windows); the PowerShell and shell installers must keep the same behaviour, so change both together. CI runs the PowerShell checks on Windows, Linux, and macOS. A separate scheduled/manual workflow smoke-tests the latest supported consumer CLIs.

For changes to `site/`, also run `python scripts/test-site.py` after installing Playwright and
Chromium as documented in the README. Keep the catalog aligned with `skillset.json`; the browser
checks enforce this. Static site changes do not change the installed skill collection version.

Behavior changes should add or update a self-contained case under `evals/<case>/prompt.md` with at least one rubric in `evals/<case>/graders/*.md`. Model-backed eval execution is manual because it requires authentication and incurs usage cost. To show what a change did to the results, run the affected cases before and after it and paste the output of `.\scripts\compare-eval-runs.ps1 -Baseline <before> -Candidate <after> -Format Markdown` into the pull request.

A change to a skill's `description` changes when agents open it. Add or update its should-not-open cases under `evals-not-open/<case>/` (at least three per skill), run them with `.\scripts\run-behavior-evals.ps1 -Expect not-open -Runs 1`, and paste the output of `.\scripts\skill-trigger-report.ps1 <run> -Format Markdown` into the pull request.

## Versioning

Bump `version` in `skillset.json` (kept in sync with both plugin manifests) following semver:

- **patch** — wording or documentation fixes with no schema or layout change.
- **minor** — a new skill, or new optional metadata/target support.
- **major** — a breaking change to `skillset.json` schema, canonical frontmatter, or install layout.

Record the change in `CHANGELOG.md`.

## License decisions

This repository's license is decided by the repository owner. Do not add, change, or remove `LICENSE` without that explicit decision.
