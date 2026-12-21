# PHP Upgrade Audit: instructions for AI coding agents

These instructions are for any AI coding agent (Codex, Cursor, GitHub Copilot, Gemini CLI, Windsurf, Cline,
Aider, Claude Code, ...). Claude Code users get the same workflow through `SKILL.md`.

`<TOOL>` below means the folder where this repository is cloned.

## What you are doing

A **read-only** audit of a PHP codebase (7.x or older 8.x; Laravel, Symfony, WordPress, CodeIgniter or plain
PHP) before upgrading to a newer PHP 8 version. You produce notes and a standardised HTML report. You never
change the audited code.

Inputs to settle first (ask the user when they did not say):

- **Repo(s)** to audit.
- **Target PHP version**: what the user asked for (e.g. `8.3.30`); otherwise leave `--target` out: `latest`
  is the newest PHP release of any minor or major (asked from php.net, 8.5.12 offline; above the hand-written
  rules, 8.5, rules are generated from php-src UPGRADING); a bare
  minor (`8.3`) means its newest release. Rules introduced after the target are not reported. Never choose a
  target yourself or lower it to the installed PHP; a missing target PHP is solved with `--php`.
- **Report language**: `en` or `id` (the language the user writes in).
- **Store**: where the history lives; default `~/php-audit-store`, always outside the audited repos and not a
  temporary folder.

## Rules you must follow

1. Never write into the audited repo, not even a test file. All output goes to the store (`--out` / `--store`)
   outside it. Asked to fix the code too: say the audit is read-only and point to the suggested code.
2. Never run `composer install/update` in the audited repo. `load_classes.php` installs in a scratch copy.
3. Rector only with `--dry-run` (the scripts enforce this).
4. No data leaves the machine except public package names sent to repo.packagist.org (private packages are
   skipped), and, with `--load-classes`, the downloads of a normal `composer install` in the scratch copy. Use
   `--offline` to disable both. Render with `--offline` for a page without web fonts. `scripts/update.sh`
   checks GitHub once a day for a new version of this kit (`PHP_UPGRADE_AUDIT_NO_UPDATE=1` turns it off). The
   default target asks php.net for the newest PHP release, the library check asks packagist.org for security
   advisories of public packages, and `--php=docker` pulls the official `php` image.
8. Every claim in a note is checkable: link its sources in `evidence` (only sources you opened) and record the
   run of suggested code in `proof`.
5. Never put secrets in notes or code samples. Tool output and the report are redacted automatically, but you
   must also mask anything you type yourself (`ghp_••••••`, `«REDACTED»`).
6. History is append-only: every scan is a new version. Never delete or overwrite `<store>/<name>/scans/<id>/`.
7. Prove claims about PHP behaviour by running a small snippet on the target PHP, or cite php.net.

## Setup (once), and update (every run)

```bash
bash <TOOL>/scripts/update.sh  # every run: updates a git clone (once a day); prints "update: <state>"
bash <TOOL>/scripts/setup.sh   # once: PHP 8.1+, Composer, git; installs and checks the tools in <TOOL>/tools
php -v                         # php -l and class loading prove behaviour on THIS version
```

When `update.sh` prints `update: updated`, read this file again before continuing.

If `php -v` is not the target version, find the target binary (`php8.3`, `/opt/homebrew/opt/php@8.3/bin/php`)
and pass `--php=<binary>` to `audit.php`. Without one but with Docker, pass `--php=docker`: the runtime steps
run in the official `php:<target>-cli` image (no network, repo read-only, removed afterwards). With neither,
tell the user (package manager, Homebrew or Docker can provide it) and continue only if they agree; the notes
must then say which PHP ran the proof.

## Steps

1. **Scan** each repo (adds a version to the store):
   `php <TOOL>/scripts/audit.php <repo> --out=<STORE> --name=<name> [--target=<version>] --load-classes [--php=<binary>|docker] [--exclude=tests] [--skip=rector,phpcompat,libs,logs] [--memory=4G] [--offline] [--sarif=<file>] [--logs=<file|dir>]...`
   (`php <TOOL>/scripts/audit.php --help` lists every option.)
   **Runtime logs:** logs inside the repo (`application/logs`, `storage/logs`, `var/log`, `logs`) are read
   automatically. Ask the user whether the app already ran on the target PHP (staging, tests, CI) and for that
   error log (CodeIgniter `log-*.php`, Laravel `storage/logs/*.log`, PHP/php-fpm `error_log`); pass it with
   `--logs`. A `NULL` that comes from the database is only visible there. Logs of the old PHP cannot show the
   new deprecations: say so rather than calling them clean.
2. **Find the production PHP version** if the repo does not state it (Dockerfile, CI, base image;
   `profile.json` lists the hints found).
3. **Review** `<STORE>/<name>/scans/<id>/`: `report.json` (all tools combined), `scan.json`, `lint.json`,
   `runtime.json`, `logs.json`, `libs.json`, `phpcompat.json`, `rector.json`.
   When `scan.json` `coverage.generated` is true the target is newer than the hand-written rules: findings with a
   rule id `G<minor>-...` come from php-src UPGRADING (low confidence, read each against the code),
   `coverage.manual_review` lists bullets that name no symbol (read them by hand) and `coverage.errors` means
   UPGRADING could not be read (say so; rely on the runtime proof on the target PHP). Order: must-fix (`wajib`), lint errors and
   classes that fail to load → libraries and their security `advisories` → deprecated → behaviour changes
   (`perilaku`). Read the code around
   low/medium confidence findings and drop false positives. `guard_state`: `mati` = does not run on the target,
   `jalan` = runs, `?` = check by hand. In `runtime.json`, `unresolved` (a parent not in the repo or not
   installed) is not a PHP problem by itself; `failed` is. `P81-NULL-TO-INTERNAL` findings have a `detail`
   (which argument, where the value comes from, `via`/`via_line`) and their own `conf`. In `logs.json`, an
   entry with `in_repo: true` and `in_scan: false` is something only the logs show: write a note for it, citing
   the log message, location and count.
4. **Framework switch/merge** (optional):
   `php <TOOL>/scripts/compare_framework.php --old=<old> --new=<new> --app=<repo> [--official=<release>] [--new-config=<dir>] [--app-config=<dir>] --name="<name>" --store=<STORE>`
   Framework adapters live in `scripts/adapters/` (CodeIgniter 3 bundled, detected automatically).
5. **Write notes** to `<STORE>/<name>/scans/<id>/notes.json` (format below). Every note that needs a code
   change has a Current/Suggested `code` pair that you have run on the target PHP (record it in `proof`), and
   every `wajib`/`deprecated`/`perilaku` note has `evidence`: php.net, RFC, php-src `UPGRADING`, the library's
   `UPGRADE`/`CHANGELOG`/release notes at a tag, or the source line. Reuse the links of scanner rules (each rule
   in `scan.json` has `evidence`: its php-src `UPGRADING` quote and RFCs) and of `libs.json` `upgrade_notes`
   and `advisories`; `references/evidence.md` lists checked sources for common changes.
6. **Write the overview** to `<STORE>/overview.json`.
7. **Check** them: `php <TOOL>/scripts/validate_notes.php --store=<STORE>` and fix every error.
8. **Render** the report:
   `php <TOOL>/scripts/render.php --store=<STORE> --out=<STORE>/report.html --lang=en|id [--include='prefix-*'] [--offline]`
9. **Open it**: open `report.html` in a browser, or run `php -S 127.0.0.1:8085 -t <STORE>` and visit
   `http://127.0.0.1:8085/report.html`. Each page has an anchor (`#<repo>`, older scans `#<repo>~<scan-id>`).
   If your environment can publish pages (e.g. Claude Artifacts), publish the same file instead, and say that
   the report can describe security problems of the audited code before it is shared.
10. **Reply** with a short summary per repo (status, blockers, libraries to replace), the target, the PHP the
    proof ran on, and where the report is.

## Scripts

Normally you only run `audit.php`, `validate_notes.php` and `render.php`; the others are the steps `audit.php` runs,
each usable on its own (`--help` on every script).

| Script | Purpose |
|---|---|
| `scripts/audit.php` | One scan of one repo into the history store |
| `scripts/detect.php` | Framework, PHP version hints, minified files, non-Composer libraries |
| `scripts/scan_code.php` | Tokenizer scanner (rules in `scripts/rules.php`; generated rules above PHP 8.5 from `upgrade_notes.php`) |
| `scripts/upgrade_notes.php` | Rules for PHP versions newer than the hand-written catalogue, generated from php-src UPGRADING |
| `scripts/lint.php` | `php -l` on every file with the target PHP |
| `scripts/scan_logs.php` | Runtime error logs grouped and mapped to the rules |
| `scripts/check_libs.php` | Composer libraries vs target, abandoned packages, security advisories, removed extensions |
| `scripts/load_classes.php` | Runtime proof: load every app (or vendor) class on the target PHP |
| `scripts/run_tools.php` | PHPCompatibility + Rector dry-run |
| `scripts/compare_framework.php` | Framework old vs new vs application |
| `scripts/validate_notes.php` | Check notes.json / overview.json against the format |
| `scripts/render.php` | Store -> one HTML report |
| `scripts/sarif.php` | One scan -> SARIF 2.1.0 for code scanning in CI |
| `scripts/history.php` | History store helpers (`list`, `migrate`) |
| `scripts/update.sh`, `scripts/setup.sh` | Self-update and tool installation |

## notes.json

```json
{
  "status": {"level": "wajib|deprecated|perilaku|ok", "label": "Status after review"},
  "summary": "2-4 sentences: ready or not, main blockers, size of the work.",
  "notes": [
    {
      "sev": "wajib|deprecated|perilaku|info",
      "title": "Short title",
      "body": "What is wrong, the impact, how to fix it.",
      "files": ["path/file.php:123"],
      "code": [{"where": "path/file.php:123", "before": "current code, secrets masked", "after": "suggested code", "note": "optional",
                "proof": {"php": "8.5.12", "run": "php check.php", "output": "what it printed"}}],
      "evidence": [{"kind": "php.net|rfc|php-src|changelog|release|upgrade|source|issue|cve|advisory|docs|run",
                    "title": "What the source is", "url": "https://...", "quote": "short exact quote"}]
    }
  ]
}
```

Severity keys stay as written above in both languages: `wajib` = must fix, `deprecated`, `perilaku` = behaviour
change, `info`, `ok` = ready. For comparisons add `"old_report"` and `"new_report"` (repo names in the store).
After a re-scan the previous notes are copied with `"carried_from": "<scan-id>"`; review them against the new
results and remove `carried_from`.

## overview.json

```json
{
  "goal": {"title": "Scan goal", "text": "...", "points": ["..."], "scope": [{"k": "Target", "v": "PHP 8.5.12"}]},
  "summary": "Overall conclusion",
  "steps": ["Ordered, actionable steps"],
  "notes": [{"sev": "info", "title": "...", "body": "...", "code": []}]
}
```

## CI

`audit.php --fail-on=wajib|deprecated|perilaku` exits 10 when there are findings at that level or above;
`--sarif=<file>` writes the findings as SARIF 2.1.0 for code scanning (`php scripts/sarif.php --help`).
Exit codes of every script: 0 ok, 1 wrong usage, 2 environment problem, 4 render refused (a secret is still in
the page data), 10 findings / note errors.

More detail: `README.md` (English), `README.id.md` (Bahasa Indonesia), `references/`.
