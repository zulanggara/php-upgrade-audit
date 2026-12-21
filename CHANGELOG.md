# Changelog

## 1.4.2 (2026-12-21)

The two doors into the kit, `SKILL.md` for Claude and `AGENTS.md` for every other agent, are now checked against each
other, so the standard cannot drift between agents.

### Fixed

- `AGENTS.md` did not mention `--skip` and `--memory` and had no list of the scripts; `SKILL.md` did not list
  `upgrade_notes.php`. Both are complete now.

### Added

- `tests/check_agents_sync.php` (part of `tests/run.sh`): every option of `audit.php`, every step script and the
  key terms of the standard must be in both documents, the English and Indonesian README must have the same
  sections, and `plugin.json` must match the newest CHANGELOG section. A new script that is not documented fails the
  tests.
- A test that runs the whole flow (audit, validate notes, render) in an empty environment (`env -i`, no real
  `HOME`), the way any agent's plain shell sees it.

## 1.4.1 (2026-12-21)

Fixes the version label of generated rules for a version that has no php-src release branch yet, and proves that a
new major needs no update of the kit.

### Fixed

- php-src `master` is PHP 8.7 while PHP 9.0 has no branch, and a PHP 9.0 target used to label master's notes as 9.0
  and never read 8.7. The version is now taken from the first line of the file ("PHP 8.7 UPGRADE NOTES"): 8.7 is
  read as 8.7, and a missing 9.0 is reported together with the version master actually is.

### Changed

- Minors of a major are consecutive: after the first one that does not exist, the rest of that major is skipped
  (fewer requests when the target is a new major).

### Added

- Test with php.net at PHP 10 and the kit unchanged: no `--target` resolves to 10.0.1 and reads every `UPGRADING`
  from 8.6 to 10.0, skipping the minor that does not exist. Tests for the master case.
- README (en, id): a new PHP major needs no update of the kit; how master is labelled.

## 1.4.0 (2026-12-21)

A new PHP release no longer needs a new version of this kit. `--target=latest` follows php.net to the newest
release of any minor or major, and a target above the hand-written rules (PHP 8.5) is checked with rules generated
from php-src `UPGRADING`, plus the runtime proof on the real PHP.

### Added

- `scripts/upgrade_notes.php`: reads `UPGRADING` of every php-src branch after 8.5 up to the target (cached a day in
  `tools/.upgrading`, `master` for a version without a branch, offline from the cache) and turns the functions,
  methods, constants, class constants, INI directives and removed extensions its *Backward Incompatible Changes*,
  *Deprecated Functionality*, *Removed Extensions*, *Changed Functions* and *INI* sections name into scanner rules
  (`G<minor>-<n>`, low confidence, each citing the bullet). A function a bullet only recommends is never flagged, and
  a bullet about one way of calling something ("Passing a 3rd argument ...") is informational. Bullets that name no
  symbol are listed in `scan.json` `coverage.manual_review` and in the report.
- `scan.json` `coverage` (rules cover, generated rules, sources read, errors, manual review) and a "Coverage" block on
  the repo page of the report, in both languages.
- Fixture `fixtures/gap-app` with a synthetic `UPGRADING`, and `tests/check_gap_rules.php`.

### Changed

- `--target=latest` (the default) is the newest release of any minor or major (`8.6.1` today), not the newest 8.5.x;
  it asks php.net for PHP 8, 9, 10 ... until "Unknown version". `--target` accepts any version from PHP 7 up (it
  rejected everything above 8.x before). Offline it is still 8.5.12.
- The warning that a newer PHP is "not checked" and the advice to update the kit are replaced by a note that the
  generated rules and the runtime proof apply. `audit.php` passes `--offline` to the scanner.
- Rector falls back to its newest `UP_TO_PHP_*` set when the installed Rector has none for the target, and says so
  (`rector.json` `note`); PHPCompatibility gets a note when the target is above the hand-written rules.
- The English text of generated rules comes with the rule (`en`), also in the SARIF output.

## 1.3.0 (2026-10-23)

The audit now finds `null` passed to built-in functions (deprecated since PHP 8.1), and reads runtime error
logs for what static analysis cannot see, such as a `NULL` from a database column.

### Added

- Rule `P81-NULL-TO-INTERNAL`: `json_decode()`, `strtolower()`, `trim()`, `new DateTime()`,
  `DateTime::createFromFormat()`… receiving a literal `null`, `?? null`, request input, session data, URI
  segments, `env()` without a default, a superglobal read without `isset()`, or a variable assigned from one of
  those and not checked before the call. The parameter list (`scripts/null_params.php`: 1,424 functions, 141
  constructors, 168 static methods) is generated from PHP 8.5.12 and its php-src stubs
  (`tests/gen_null_params.php`). Each finding has its own confidence and a `detail`: which argument, where the
  value comes from, and the variable and line it went through.
- The report shows that detail and confidence on every finding line ("argument 1 of json_decode() can be null:
  $this->input->post('payload') (CodeIgniter input)"), the confidence column counts findings per level, and the
  search box matches the detail. SARIF messages start with the same sentence and carry
  `properties.confidence`.
- Runtime logs: `scripts/scan_logs.php` and `audit.php --logs=<file|dir>` (repeatable). Reads CodeIgniter 3,
  Laravel/Monolog and PHP `error_log` / php-fpm logs, read-only, at most 50 MB in total (newest files first,
  each from its end). Keeps deprecations, warnings and fatal errors; groups them per normalised message and per
  file:line in the repo (container paths are matched to repo files); maps them to scanner rules; marks the ones
  the scanner did not report. Logs in `application/logs`, `storage/logs`, `var/log` and `logs` are read
  automatically; `--skip=logs` turns it off. `logs.json` is part of every scan, counted in the summary, shown in
  a "Runtime logs" section of the report, and redacted.
- SKILL.md and AGENTS.md: ask for the error log of a run on the target PHP and pass it with `--logs`, and how to
  review `logs.json` and the null-argument detail.

### Changed

- Files named `log-YYYY-MM-DD.php` (CodeIgniter's log files) are no longer scanned or linted as code.
- English reports translate the confidence levels (high, medium, low).

## 1.2.0 (2026-10-23)

The default target follows the newest PHP release, every rule cites php-src, and libraries are checked for
known vulnerabilities.

### Added

- `--target=latest` (still the default) asks php.net for the newest release of the newest PHP minor the rules
  cover, and a bare minor (`8.3`) means its newest release. Offline or without an answer it is 8.5.12; when a
  newer minor than the rules cover is out, the audit says so.
- `--php=docker` (`docker:8.3`, `docker:<image>`): `php -l`, the scanner and class loading run in the official
  `php:<target>-cli` image, one container per audit, no network, the repo read-only, removed at the end.
- Security advisories: every public package in `composer.lock` is checked against the Packagist security
  advisories API (GitHub Advisory Database, FriendsOfPHP; the data `composer audit` uses). Advisories that
  affect the installed version are listed with GHSA and CVE links and the lowest fixed version that supports
  the target, count as must-fix, and get their own table in the report.
- `scripts/rules_evidence.php`: all 81 scanner rules cite the php-src `UPGRADING` entry of the release that
  made the change, quoted exactly as on the release branch, and the RFCs it cites. The findings table links
  them, with the quote on hover. A test fails for a rule without sources.
- `tests/check_links.php` and a weekly workflow (`links.yml`) that checks every cited URL still answers and
  every quote is still in its file, and opens a `broken-links` issue otherwise.
- SARIF 2.1.0 output for GitHub code scanning: `audit.php --sarif=<file>` and `scripts/sarif.php`.
- Library notes for Doctrine DBAL 3, PHPUnit 10, Swift Mailer (replace with symfony/mailer), phpseclib 3 and
  Laravel 9, 10 and 11, each quoting its upstream guide.
- Agent evals for `claude plugin eval` (`evals/`): default target, a named target, read-only when asked to fix,
  evidence in notes.
- `release.yml`: a new version in `plugin.json` on `main` is tagged and released with its CHANGELOG section;
  a warning when the kit changes without a new version. Issue templates for wrong findings and bugs.

- The profile records uncommitted changes of the audited repo (staged, unstaged, untracked), and its page
  shows a badge when the scanned tree is not the commit.

### Changed

- SKILL.md and AGENTS.md: never choose a target or lower it to the installed PHP (an eval run showed an agent
  doing that), and never write a test file into the audited repo.

### Fixed

- `update.sh` treated a git clone under a symlinked path (macOS `/var` -> `/private/var`) as a plain copy.

## 1.1.0 (2026-10-23)

Every finding can now be checked at its source, and installed copies keep themselves up to date.

### Added

- Evidence in `notes.json`: `evidence` (kind, title, url, optional quote) on every note and `proof` (PHP
  version, command, output) on every Current/Suggested code pair. The report links each source and shows the
  run under the code. `validate_notes.php` warns when a must-fix, deprecated or behaviour note has no evidence,
  and refuses links that are not `http(s)`. Checked sources and how to cite them: `references/evidence.md`.
- `evidence` on scanner rules, linked next to the php.net reference in the findings table.
- Rule `P84-BCRYPT-COST`: `password_hash()` / `password_needs_rehash()` with the default bcrypt cost, which
  goes from 10 to 12 in PHP 8.4 (about 4 times slower per hash; old hashes need a rehash).
- Library upgrade notes with their upstream sources (`scripts/library_notes.php`): firebase/php-jwt 7.0
  (HMAC keys shorter than the algorithm are rejected; run on PHP 8.5.12), Guzzle 7, Monolog 2 and 3.
  `libs.json` also links each public package to Packagist, its source repository and the release to move to.
- `scripts/update.sh`, run by SKILL.md and AGENTS.md at the start of every audit (at most once a day): a git
  clone fast-forwards to the published version when it has no local changes; a Claude Code plugin is updated
  with `claude plugin update`, or the command is printed. `PHP_UPGRADE_AUDIT_NO_UPDATE=1` or `--offline`
  turns it off.
- The kit version and commit in `report.json` and the report footer.

### Fixed

- `validate_notes.php` checked `overview.en.json` / `overview.id.json` as notes files.
- `tests/page_check.js` fails on any link that is not `http(s)` or an anchor.

## 1.0.0 (2026-10-22)

First release meant for use by other people and agents, on any kind of PHP project.

### Added

- `load_classes.php` and `audit.php --load-classes`: runtime proof that every application class links on the
  target PHP, in a scratch copy (Composer autoload; plain files for projects without Composer or without
  `autoload`; adapter mode for CodeIgniter 3). Signature conflicts, parse and fatal errors are "failed";
  missing dependencies and bootstrap needs are "unresolved"; library deprecations are kept apart from PHP's.
  `--vendor-only` replaces `load_vendor.php`.
- `validate_notes.php`, also run by `render.php`: checks `notes.json` / `overview.json` against the format.
- `--help` on every script; exit codes 0 / 1 (usage) / 2 (environment) / 10 (findings); `audit.php --fail-on`
  for CI, a findings summary per level, a warning when the PHP running the proof is not the target, `--php`,
  `--memory`, step timings and tool peak memory.
- `--target` for any PHP version (`8.3.30`, `latest`, ...): rules introduced after the target are not
  reported, and removed extensions only count once the target has dropped them.
- Framework adapters (`scripts/adapters/`); the CodeIgniter 3 specifics of `compare_framework.php` and the
  former `ci3_link_app.php` moved into `adapters/codeigniter3/`, with identical results.
- Libraries committed into the repo: bundled Composer installs (with versions, checked against the target),
  nested `composer.json`, PEAR, WordPress plugins/themes; WordPress `Requires PHP` as a version hint.
- Claude Code plugin and marketplace manifests; `/php-upgrade-audit` takes repos and options as arguments.
- GitHub Actions on PHP 8.1 to 8.5; sample reports in English and Indonesian (`examples/build.sh`); README
  sections on using the kit from any AI agent, with or without installing it first; CONTRIBUTING, SECURITY.

### Fixed

- The overview page crashed when a store had `overview.json` (duplicate I18N key).
- Local absolute paths could reach the report through tool errors or notes.
- `audit.php` created the output folder inside the audited repo before refusing it.
- PHPCompatibility silently did not run when Composer skipped its plugins (root, CI).
- `function_exists()` / `class_exists()` guards were evaluated with the PHP running the scan instead of the
  target.
- False positives measured on public projects: `SplObjectStorage::contains()` on collections, `is_resource()` on
  file handles, reading removed INI settings, `== 0` against numeric built-ins, and "check by hand" for every
  library with an open `php` constraint.
- `detect.php` no longer needs `GLOB_BRACE`; local patch diffs keep a space after `<?php`.

## 0.1.0

Initial release: scanner, `php -l`, library check, PHPCompatibility and Rector dry-run, framework comparison,
scan history, redaction, HTML report in English and Indonesian.
