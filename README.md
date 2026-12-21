# php-upgrade-audit

[![tests](https://github.com/zulanggara/php-upgrade-audit/actions/workflows/tests.yml/badge.svg)](https://github.com/zulanggara/php-upgrade-audit/actions/workflows/tests.yml)

**English** · [Bahasa Indonesia](README.id.md)

A read-only audit kit for moving a PHP codebase to a newer PHP 8 version: PHP 7.x or older 8.x, with Laravel,
Symfony, WordPress, CodeIgniter or no framework. The default target is the **newest PHP release** of any
minor or major (asked from php.net, and 8.5.12 when offline); any other target works too, for example
`--target=8.3.30`. A release newer than the hand-written rules (8.5) needs no update of this kit: its changes are
read from php-src `UPGRADING` (see [Newer PHP versions](#newer-php-versions-than-the-rules)).

It is built to be driven by an AI coding agent (a Claude Code skill or plugin, or any agent through
`AGENTS.md`), but every step is a plain PHP script you can run yourself or in CI.

The output is standardised: JSON per tool, analyst notes in a fixed format, and one HTML report with a page
per repository, a version history of every scan, and a dashboard.

- [Use it with an AI agent](#use-it-with-an-ai-agent): example prompts, with or without installing first
- [Install](#install): Claude Code skill or plugin, other agents, by hand
- [Use it by hand](#use-it-by-hand) · [CI](#ci) · [Choosing the target](#choosing-the-target-php) · [Newer PHP versions](#newer-php-versions-than-the-rules)
- [What it checks](#what-it-checks) · [Evidence](#evidence) · [Report](#report) · [Updates](#updates) · [Privacy](#privacy-and-network) · [Limits](#limits)

## Use it with an AI agent

Any agent that can run shell commands works (Claude Code, Codex, Cursor, Gemini CLI, Copilot agent mode,
Cline, Aider, Windsurf...). Say which repo, which PHP version, and which language the report should be in.

### 1. Nothing installed yet

Give the agent the repository link; it clones the kit, reads the instructions and runs it:

> Use the PHP upgrade audit kit from https://github.com/zulanggara/php-upgrade-audit: clone it into
> `~/tools/php-upgrade-audit`, run `scripts/setup.sh`, then follow its `AGENTS.md` to audit `~/src/my-shop`
> for PHP 8.5.12. Write the report in English and keep the store in `~/php-audit-store`.

Shorter, with a specific target:

> With the skill at https://github.com/zulanggara/php-upgrade-audit, analyse the repo `~/src/legacy-api`:
> is it ready for PHP 8.3.30? Report in Indonesian.

### 2. Already cloned by hand

Point the agent at the instructions file:

> Follow `~/tools/php-upgrade-audit/AGENTS.md` and audit `~/src/my-shop` and `~/src/admin` for PHP 8.4.
> Load every class on the target PHP, write notes with suggested code, and render the report.

For agents that read project rules automatically, add one line to your project's instructions file
(`AGENTS.md` for Codex, `.cursor/rules` for Cursor, `.github/copilot-instructions.md` for Copilot,
`GEMINI.md` for Gemini CLI, `CONVENTIONS.md` for Aider, `.clinerules` for Cline):

```text
For PHP upgrade audits follow ~/tools/php-upgrade-audit/AGENTS.md (read-only; never modify the audited repo).
```

### 3. Installed as a Claude Code skill or plugin

Type the command, with the repo(s) and options as arguments:

```text
/php-upgrade-audit ~/src/my-shop                                  # latest PHP release (8.5.x), your language
/php-upgrade-audit ~/src/my-shop ~/src/admin --target=8.3.30 --lang=id
/php-upgrade-audit ~/src/legacy --target=8.2 --store=~/audits --name=legacy
```

As a plugin the command is namespaced: `/php-upgrade-audit:php-upgrade-audit ~/src/my-shop --target=8.4`.
Plain requests work too, Claude picks the skill by itself:

> audit ~/src/my-shop for PHP 8.3 and tell me which libraries block the upgrade

### Latest PHP or a specific version

| You want | Ask / run | Target used |
|---|---|---|
| The newest PHP | `/php-upgrade-audit ~/src/shop` (no `--target`) or `--target=latest` | the newest release php.net lists (`8.6.1` today; offline `8.5.12`) |
| A bare minor | `--target=8.3` | the newest release of 8.3 (e.g. `8.3.36`) |
| An exact version | `--target=8.4.27` | exactly that version |
| A major above 8 | `--target=9.0` | accepted; its `UPGRADING` is read when php-src has it, otherwise the audit says so |

`php audit.php <repo> --out=<store>` and `php audit.php <repo> --out=<store> --target=8.3` are the same two cases
without an agent. The first line printed is `Target: PHP <version>` (with `(latest)` when it was resolved from
php.net): check it before you read the report. In a chat the plain sentences work as well: "audit this for the
newest PHP", "audit this for PHP 8.3".

### Asking for a specific PHP version

The target is whatever you name: `8.3.30`, `8.4.27`, `8.5.12`, a bare minor such as `8.3` (its newest
release), or `latest` (the default: the newest release of any minor or major). Changes introduced after
the target are not reported (an audit for 8.3 shows no 8.4/8.5 deprecations), and Rector and
PHPCompatibility check against the target's minor version. For the runtime proof (`php -l`, class loading)
the agent needs that PHP version installed, or Docker (`--php=docker`); it tells you when neither is there (see
[Choosing the target](#choosing-the-target-php)).

## Install

Requirements: PHP **8.1+** to run the scripts, Composer (once, to install the analysis tools), git, `diff`.
Linux and macOS are supported; on Windows use WSL (native Windows is not tested). For real proof you also need
the **target** PHP version.

### Claude Code: personal skill (`/php-upgrade-audit`)

```bash
git clone https://github.com/zulanggara/php-upgrade-audit.git ~/.claude/skills/php-upgrade-audit
bash ~/.claude/skills/php-upgrade-audit/scripts/setup.sh
```

For one project only, clone into `<project>/.claude/skills/php-upgrade-audit` instead. Update with `git pull`.

### Claude Code: plugin (`/php-upgrade-audit:php-upgrade-audit`)

```text
/plugin install php-upgrade-audit --marketplace zulanggara/php-upgrade-audit
```

On older Claude Code versions, in two steps:

```text
/plugin marketplace add zulanggara/php-upgrade-audit
/plugin install php-upgrade-audit@php-upgrade-audit
```

The analysis tools are not part of the plugin download; the skill runs `scripts/setup.sh` on first use (and
after a plugin update). To receive new versions automatically, turn on auto-update once: `/plugin` >
Marketplaces > php-upgrade-audit > Enable auto-update (see [Updates](#updates)).

### Other AI agents, or by hand

```bash
git clone https://github.com/zulanggara/php-upgrade-audit.git ~/tools/php-upgrade-audit
bash ~/tools/php-upgrade-audit/scripts/setup.sh   # installs Rector, PHP_CodeSniffer + PHPCompatibility, composer/semver into tools/
```

Then point your agent at `AGENTS.md` (see [above](#2-already-cloned-by-hand)). `setup.sh` checks that the tools
run and prints the next commands.

## Use it by hand

```bash
TOOL=~/tools/php-upgrade-audit
STORE=~/php-audit-store

# 1. scan (run again later: a new version is added, nothing is overwritten)
php $TOOL/scripts/audit.php /path/to/repo --out=$STORE --name=my-app --load-classes     # latest PHP; or --target=8.3.30
#    no target PHP installed but Docker is: add --php=docker
#    error logs of a run on the target PHP (e.g. copied from staging): add --logs=/path/to/logs (repeatable)

# 2. optional: framework switch or merge
php $TOOL/scripts/compare_framework.php --old=/path/old/system --new=/path/new/system --app=/path/to/repo \
    --name="Framework merge" --store=$STORE

# 3. write $STORE/my-app/scans/<scan-id>/notes.json and $STORE/overview.json (format in AGENTS.md), check them
php $TOOL/scripts/validate_notes.php --store=$STORE

# 4. render and open
php $TOOL/scripts/render.php --store=$STORE --out=$STORE/report.html --lang=en --offline
php -S 127.0.0.1:8085 -t $STORE     # then open http://127.0.0.1:8085/report.html
```

`php scripts/audit.php --help` explains every option and the whole flow. Every script answers `--help`.

See [`examples/sample-report.html`](examples/sample-report.html) (English) and
[`examples/sample-report.id.html`](examples/sample-report.id.html) (Indonesian): two scans of the bundled
fixture (`fixtures/legacy-app`, deliberately broken PHP 7 code) with analyst notes. Download and open them in
a browser.

## CI

```bash
php scripts/audit.php . --out="$RUNNER_TEMP/php-audit" --target=8.4 --skip=rector --fail-on=wajib
```

Findings as annotations on the pull request (GitHub code scanning, SARIF 2.1.0):

```yaml
- run: php scripts/audit.php . --out="$RUNNER_TEMP/php-audit" --skip=rector --sarif="$RUNNER_TEMP/php-upgrade.sarif"
- uses: github/codeql-action/upload-sarif@v3
  with:
    sarif_file: ${{ runner.temp }}/php-upgrade.sarif
    category: php-upgrade-audit
```

Must-fix findings become errors, deprecations warnings, behaviour changes notes; library results point at
the package's line in `composer.lock`. `php scripts/sarif.php <report.json>` converts any earlier scan.

Exit codes of every script: `0` ok, `1` wrong usage, `2` environment problem (e.g. tools not installed), `4` `render.php`
refused to write a report that still contains a secret, `10` findings at the `--fail-on` level or above (`wajib` > `deprecated` > `perilaku`). The end of the output
summarises the findings per level.

## Newer PHP versions than the rules

The rule catalogue (`scripts/rules.php`) is written by hand and stops at PHP 8.5. A newer target is not an error and
needs no update of the kit:

- `--target=latest` (the default) asks php.net for the newest release of any minor or major, so 8.6, 8.7 or 9.0 are
  picked up as soon as they are released.
- For every minor after 8.5 up to the target, `scripts/upgrade_notes.php` reads the `UPGRADING` file of that php-src
  branch (cached for a day in `tools/.upgrading`) and turns the
  functions, methods, constants, class constants, INI directives and removed extensions named in its *Backward
  Incompatible Changes*, *Deprecated Functionality*, *Removed Extensions* and *Changed Functions* sections into scanner
  rules. They have the ids `G<minor>-<n>`, **low confidence**, and cite the bullet.
- The kit does not need an update when a new PHP major comes out: `latest` asks php.net for PHP 8, 9, 10 ... in turn, so with
  no `--target` an audit for PHP 10 reads the `UPGRADING` of every version after 8.5 up to 10.0.
- A version without a release branch yet is read from php-src `master`, labelled with the version **the file names in
  its first line** (today `master` is PHP 8.7, so a PHP 9.0 target reads 8.6 and 8.7 and reports that 9.0 is not
  available yet; it never calls 8.7's notes 9.0's).
- A function a bullet only *recommends* ("Use `is_int()` instead") is never flagged. A bullet that is about one way of
  calling something ("Passing a 3rd argument to `define()` is deprecated") is informational, not a deprecation of every
  call.
- Bullets that name no symbol (language and behaviour changes) are listed under `coverage.manual_review` in
  `scan.json` and in the report, to read by hand.
- `php -l`, class loading and the `null` argument check use the real PHP, so they cover a new version without any
  rule: run them on it with `--php=docker` (the official `php:<version>-cli` image) or a binary of that version.

## Choosing the target PHP

- `--target` decides **what is checked**: rules up to that version, Rector `UP_TO_PHP_xx`, PHPCompatibility
  `testVersion`, Composer constraints.
- The PHP that **runs** `php -l` and class loading decides **what is proven**. Use the target version as `php`,
  or pass `--php=/path/to/php8.3`. `audit.php` warns when they differ.
- No target PHP installed? With Docker, `--php=docker` runs `php -l`, the scanner and class loading in the
  official `php:<target>-cli` image (`--php=docker:8.3` for another version, `--php=docker:<image>` for your
  own). One container per audit, without network, the repo mounted read-only, removed at the end; Composer
  stays on your machine with the container's PHP version as platform. Otherwise Homebrew `php@8.3` or your
  distribution's packages (`php8.3-cli`).
- `latest` (the default) follows php.net to the newest release of any minor or major: when PHP 8.5.13 is out the
  target is 8.5.13, and when 8.6.1 is out it is 8.6.1. Above the hand-written rules (8.5) the changes come from
  php-src `UPGRADING` (see [Newer PHP versions](#newer-php-versions-than-the-rules)); the audit says so.

## What it checks

| Area | How |
|---|---|
| Removed, deprecated and behaviour-changing functions, syntax and helpers (PHP 7.1 → 8.5) | Tokenizer-based scanner, ~80 rules taken from the official php.net migration guides, filtered by the target |
| Code guarded by version checks | `if (PHP_VERSION_ID < 80000)`, `is_php()`, `function_exists()`… are evaluated against the target, so dead legacy branches are not counted |
| `null` passed to built-in functions (8.1) | `json_decode()`, `strtolower()`, `trim()`, `new DateTime()`… receiving request input, session data, URI segments, `env()` without a default, a superglobal read without `isset()`, `?? null`, or a variable assigned from one of those. Each finding says which argument and where the value comes from. The parameter list (1,400+ functions, constructors and static methods) is generated from PHP 8.5.12 |
| Runtime logs (`--logs`) | CodeIgniter 3, Laravel/Monolog and PHP `error_log` files: deprecations, warnings and fatal errors grouped per message and file:line, mapped to the rules, marked when the scanner did not see them (typically a `NULL` from the database). Logs in `application/logs`, `storage/logs`, `var/log`, `logs` are read automatically |
| Parse errors and compile-time deprecations | `php -l` on every file with the target PHP |
| Classes that no longer load (`--load-classes`) | Every class of the app loaded on the target PHP in a scratch copy: signature conflicts (fatal since 8.0), missing parents, deprecations while linking. Composer autoload, or plain files for projects without Composer |
| Composer libraries | `php` constraint of every package in `composer.lock` vs the target, abandoned packages, latest version in the same major, latest version supporting the target (Packagist) |
| Security advisories | Known vulnerabilities (CVE/GHSA) in the installed version of every public package, from the Packagist security advisories API (the data `composer audit` uses), with the lowest version that fixes them and supports the target. Each counts as must-fix |
| PHP extensions | Extensions required by packages that were removed from core by the target (mcrypt, imap, …) |
| Cross-checks | PHPCompatibility (phpcs) and Rector `--dry-run` (shows what can be fixed automatically) |
| Framework switch or merge (optional) | Local patches vs the official release, removed/changed API, override conflicts with the app (PHP signature rules), calls to removed API, config keys. Framework adapters add specific checks ([`scripts/adapters/`](scripts/adapters/), CodeIgniter 3 bundled) |

It never modifies the audited code and never runs `composer` or Rector in it.

## Evidence

Every conclusion links to where a reader can check it:

- **Scanner findings**: every one of the ~80 rules links its php.net migration page, the php-src `UPGRADING`
  entry of the release that made the change (quoted exactly, on the release branch) and the RFCs that entry
  cites ([`scripts/rules_evidence.php`](scripts/rules_evidence.php)). The quote shows on hover.
- **Libraries** link their Packagist page, source repository and the release page of the suggested version;
  security advisories link the GitHub advisory and the CVE record. Known breaking changes of popular packages
  (php-jwt 7, Guzzle 7, Monolog 2/3, Doctrine DBAL 3, PHPUnit 10, Swift Mailer, phpseclib 3, Laravel 9/10/11)
  come with their own source, read at a tag: for example
  firebase/php-jwt 7.0 rejects HMAC keys shorter than the algorithm (HS256 needs 32 bytes), with the changelog,
  the PR, the source line, and a run on PHP 8.5.12 (v6.11.1 accepts a 12-byte key, v7.2.1 throws
  `Provided key is too short`). See [`scripts/library_notes.php`](scripts/library_notes.php).
- **Analyst notes** carry `evidence` (php.net, RFC, php-src, changelog, release notes, source, advisory) and,
  for every suggested change, the `proof` of the run on the target PHP. `validate_notes.php` warns when a
  must-fix, deprecated or behaviour note has no source.

[`references/evidence.md`](references/evidence.md) lists which sources to prefer, how to link them so they stay
valid, and the changes already checked (bcrypt cost, php-jwt key size, Guzzle 7, Monolog 2/3).

## Report

- One self-contained HTML file. Works as a [Claude Artifact](https://claude.ai) or as a local page.
- Docs-style layout: sidebar menu, one page per repo and per comparison, dashboard with the scan goal.
- **History:** every scan is kept. Each repo page has a version selector (latest by default) and shows how many
  findings were resolved, are new, or unchanged since the previous scan.
- Every page has an anchor: `#<repo>` (latest scan) or `#<repo>~<scan-id>` (a specific scan).
- Analyst notes with **Current vs Suggested** code, which the agent must run on the target PHP before
  suggesting it, the output of that run, and the [evidence](#evidence) links. `validate_notes.php` checks
  their format. Only `http(s)` links are rendered.
- Each finding line shows its own confidence where the rule sets one, and for `null` arguments which argument
  can be null and where the value comes from (also in the SARIF message).
- A **Runtime logs** section: what the error logs showed, grouped and linked to the rules, with "only in the
  logs" for lines the scanner did not report, and a hint to pass `--logs` when no log was read.
- The footer names the kit version that produced the report.
- English or Indonesian (`--lang=en|id`), light and dark theme, phone layout.

## Updates

The skill runs `scripts/update.sh` at the start of every audit, so an installed copy keeps up by itself:

| Installed as | What happens |
|---|---|
| git clone (`~/.claude/skills/...`, `~/tools/...`) | Checked against GitHub at most once a day and fast-forwarded to the latest `main`; `setup.sh` re-runs when the analysis tools changed. A clone with local changes or on another branch is never touched, only reported. |
| Claude Code plugin | Claude Code updates plugins itself once auto-update is on (`/plugin` > Marketplaces > php-upgrade-audit > Enable auto-update; it is off by default for third-party marketplaces). Otherwise `update.sh` runs `claude plugin update` when it can, or tells you to run `/plugin marketplace update php-upgrade-audit`. |
| Downloaded copy | `update.sh` tells you when a newer version exists. |

By hand: `bash scripts/update.sh --force` (check now), `--check` (report only). Turn it off with
`PHP_UPGRADE_AUDIT_NO_UPDATE=1` or `--offline`.

Every version is tagged (`v1.3.0`) with its changelog on the
[Releases](https://github.com/zulanggara/php-upgrade-audit/releases) page; the report footer shows which
version and commit produced it.

## Privacy and network

- **Secrets are redacted** in every tool output and again on the whole report (tokens such as `ghp_…`,
  `glpat-…`, AWS/Google/Stripe/Slack keys, JWTs, private keys, `user:password@` in URLs, `password => '…'`,
  `$secret = '…'`, `DB_PASSWORD=…`, long random literals). They show up as `«REDACTED»`.
- Local absolute paths (home folders, temp folders, the store, this tool's folder) are removed from the report.
- Runtime logs are read locally and never sent anywhere. Only the log's file name, the repo-relative location
  and a normalised message are kept: changing values become `N` or `"…"`, e-mail addresses are hidden, and the
  result is redacted like every other output.
- Network during an audit: public package names to `repo.packagist.org` and `packagist.org` (metadata and
  security advisories; private packages are skipped), one request to `php.net` for the newest PHP release
  when no exact target is given, the official `php` image from Docker Hub with `--php=docker`, and, with
  `--load-classes`, a normal `composer install` of the locked packages in a scratch copy (from wherever
  `composer.lock` points, with your own Composer credentials). `--offline` disables all of them except the
  Docker image pull.
- `scripts/update.sh` checks GitHub for a new version of this kit at most once a day (a `git fetch`, or one
  request for the published `plugin.json`). `PHP_UPGRADE_AUDIT_NO_UPDATE=1` turns it off.
- The HTML loads IBM Plex from Google Fonts. Render with `--offline` for a page with no external request at all.
- No telemetry. Reports can describe security problems of the audited code: share them with care.

## Store layout

```
<store>/
  overview.json                     cross-repo summary (older versions kept in _overview/)
  <repo>/index.json                 list of scans
  <repo>/scans/<scan-id>/           report.json, scan.json, lint.json, libs.json, runtime.json, phpcompat.json, rector.json, notes.json
  <comparison>/scans/<scan-id>/     compare.json, notes.json, diffs/
  .cache/                           Packagist metadata, Rector cache, scratch copies for class loading
```

Scan ids are UTC timestamps (`20261022T131200Z`), so folders sort chronologically.

## Severity

| Key | Meaning |
|---|---|
| `wajib` | Must fix: error/fatal, or the code no longer runs as before |
| `deprecated` | Still runs on the target but emits `E_DEPRECATED`; breaks in a later version |
| `perilaku` | Behaviour change: no error, the result can differ. Needs review |
| `info` | Note, not urgent |

The keys are the same in both report languages.

## Limits

Tested on these public projects with PHP 8.5.12 (`audit.php --load-classes`, defaults otherwise). Times are
for the whole audit; Composer installs ran through git in the test environment, so a normal install is faster.
False positives: 15 random scanner findings per project, read by hand, before and after the fixes they led to.

| Project type | Project (commit) | PHP files / lines | Time | Rector peak memory | Findings: must fix / deprecated / behaviour | Class loading on 8.5.12 | False positives |
|---|---|---|---|---|---|---|---|
| Composer + PSR-4 (Symfony) | symfony/demo (8d2e2ef) | 51 / 4,680 | 29 s | 142 MB | 0 / 0 / 0 | 33 of 34 loaded, 0 failed, 1 unresolved (a require-dev class) | 2 of 2 before, none left |
| WordPress plugin, composer.json without lock or autoload | WordPress/wordpress-importer (2fd6589) | 239 / 52,985 | 35 s | 262 MB | 0 / 2 / 9 | 164 of 215 loaded, 0 failed, 51 unresolved (PHPUnit, WordPress core), 24 skipped | 7 of 15 before, 2 of 11 after (18%) |
| Legacy, no framework, no Composer | osTicket (8d38b06) | 717 / 181,252 | 296 s (Rector 212 s) | 1,333 MB | 57 / 150 / 144 | 210 of 287 loaded, 0 failed, 77 unresolved (bootstrap includes and constants), 430 skipped, 27 deprecations; 19 bundled packages checked | 6 of 15 before, 3 of 15 after (20%) |
| CodeIgniter 3 | pocketarc/codeigniter (795dc3f) | 292 / 79,346 | 39 s | 275 MB | 113 / 17 / 30 (+34 in branches that do not run on 8.5) | 139 of 228 loaded, 0 failed, 89 unresolved (PHPUnit, `CI_DB`), 8 deprecations | 7 of 15 before, 1 of 15 after (7%) |

- Most remaining false positives are loose comparisons (`== 0`) on values that are integers at runtime and
  code in branches that only run on old PHP; finding them needs data flow analysis, which the scanner does not
  do. Findings marked low confidence deserve a look before they go into notes.
- In CodeIgniter 3, 11 of the 15 sampled findings were correct but sat in database drivers the application may
  not use (`mysql`, `mssql`, `ibase`, `oci8`); see `references/ci3.md`.
- Laravel was not tested as a separate project; it is a Composer + PSR-4 project like symfony/demo. Drupal,
  Magento and other frameworks were not tested.
- Rector needs about 1.3 GB on a 180k-line codebase; the default `--memory=2G` was enough. Raise it for larger
  code bases, or use `--skip=rector`.

- Static analysis cannot see runtime values (e.g. `null` passed to built-in functions). The report lists what
  to watch for while running on the target PHP with `E_ALL`.
- Class loading proves that classes **link** on the target PHP, not that the code behaves the same; it does
  not execute methods. Files that run code when included (entry scripts, templates) are skipped, not loaded, and
  every class file is loaded, also one the application only picks on an older PHP version.
- The hand-written rule catalogue covers PHP 7.1 → 8.5 as published on php.net. Newer versions are checked with
  rules generated from php-src `UPGRADING` (low confidence, symbols only) plus the runtime proof; adding
  hand-written rules later is still better (`references/rules.md`).
- PHPCompatibility 10 is still alpha; the scanner, `php -l` and class loading do not depend on it.
- Supported: Linux, macOS, WSL. Native Windows is not tested (the scripts use `diff`, `git` and POSIX paths).

## Repository layout

```
SKILL.md              Claude Code skill (also the plugin's only skill)
AGENTS.md             instructions for any AI coding agent
.claude-plugin/       Claude Code plugin + marketplace manifests
scripts/              audit, scanner, lint, libs, class loading, tools, compare, history, redaction, validation, render
scripts/adapters/     optional framework adapters (codeigniter3)
assets/               report template
references/           rules guide, CodeIgniter 3 notes
fixtures/             sample projects used by the tests (broken PHP 7 code, Composer app, plain app, framework)
examples/             sample reports
tests/                run.sh (end-to-end) and redaction tests
tools/composer.json   analysis tools (installed by setup.sh, vendor/ is not committed)
```

## Contributing, security, license

- [CONTRIBUTING.md](CONTRIBUTING.md): adding rules, adapters and tests; redaction rules.
- [SECURITY.md](SECURITY.md): how to report a secret that the redaction missed.
- [CHANGELOG.md](CHANGELOG.md).
- MIT, see [LICENSE](LICENSE). The analysis tools installed by `setup.sh` keep their own licenses
  (Rector MIT, PHP_CodeSniffer BSD-3-Clause, PHPCompatibility LGPL-3.0, composer/semver MIT).
