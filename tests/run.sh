#!/usr/bin/env bash
# End-to-end tests: redaction, scanner rules on the fixture, append-only history, rendering in both languages.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
# No php.net in the tests: "latest" falls back to LATEST_TARGET (the "target latest" block fakes php.net).
export PHP_UPGRADE_AUDIT_RELEASES_URL="file://$TMP/no-releases/{version}.json"

php "$DIR/tests/redact_test.php"

# Scanner: every listed rule must fire on the fixture
php "$DIR/scripts/scan_code.php" "$DIR/fixtures/legacy-app" > "$TMP/scan.json"
for rule in P80-CURLY-OFFSET P80-REMOVED-FUNC P80-PHP4-CTOR P80-CONCAT-PRECEDENCE P82-DOLLAR-BRACE P82-DYNAMIC-PROP \
            P84-IMPLICIT-NULLABLE P84-CSV-ESCAPE P84-BCRYPT-COST P85-BACKTICK P85-CAST-NAME P85-CASE-SEMICOLON P85-FREE-FUNC EXT-MYSQL; do
  grep -q "\"rule\": \"$rule\"" "$TMP/scan.json" || fail "rule $rule did not fire"
done
# Regression: a value list in in_array() must not be reported as a relative callable (exactly the 2 real ones)
[ "$(grep -c '"rule": "P82-RELATIVE-CALLABLE"' "$TMP/scan.json")" = "2" ] || fail "relative-callable false positive (in_array value list) or miss"
[ "$(grep -c '"rule": "P84-BCRYPT-COST"' "$TMP/scan.json")" = "1" ] || fail "P84-BCRYPT-COST must fire once (not when the cost is explicit)"
grep -q '"url": "https://wiki.php.net/rfc/bcrypt_cost_2023"' "$TMP/scan.json" || fail "rule evidence is not in scan.json"
echo "scanner: ok"

# Every rule has an English title and fix
php -r '
$ids = array_column(require $argv[1], "id");
$en = require $argv[2];
$missing = array_diff($ids, array_keys($en));
$extra = array_diff(array_keys($en), $ids);
foreach ($en as $id => $t) { if (!is_array($t) || count($t) !== 2 || trim($t[0]) === "" || trim($t[1]) === "") $missing[] = "$id (incomplete)"; }
if ($missing || $extra) { fwrite(STDERR, "missing: " . implode(", ", $missing) . "; unknown: " . implode(", ", $extra) . "\n"); exit(1); }
' "$DIR/scripts/rules.php" "$DIR/scripts/rules_en.php" || fail "rules_en.php does not match rules.php"
echo "translations: ok"

# Every rule has checkable sources: a php-src UPGRADING quote at a release branch, http(s) links only
php -r '
$ids = array_column(require $argv[1], "id");
$ev = require $argv[2];
$bad = array_merge(array_diff($ids, array_keys($ev)), array_map(fn ($i) => "$i (unknown rule)", array_diff(array_keys($ev), $ids)));
foreach ($ev as $id => $list) {
    $src = array_filter($list, fn ($e) => $e["kind"] === "php-src" && preg_match("#^https://github\.com/php/php-src/blob/PHP-[78]\.\d/UPGRADING$#", $e["url"]) && trim($e["quote"] ?? "") !== "");
    if ($src === []) $bad[] = "$id (no php-src quote)";
    foreach ($list as $e) if (!preg_match("#^https://#", $e["url"]) || trim($e["title"] ?? "") === "") $bad[] = "$id (bad entry)";
}
if ($bad) { fwrite(STDERR, implode(", ", $bad) . "\n"); exit(1); }' "$DIR/scripts/rules.php" "$DIR/scripts/rules_evidence.php" || fail "rules_evidence.php does not cover every rule"
echo "rule evidence: ok"

# Scanner with an older target: rules introduced after the target must not be reported
php "$DIR/scripts/scan_code.php" "$DIR/fixtures/legacy-app" --target=8.3.30 > "$TMP/scan83.json"
grep -q '"rule": "P80-' "$TMP/scan83.json" || fail "target 8.3: PHP 8.0 rules no longer fire"
for rule in P84-IMPLICIT-NULLABLE P84-CSV-ESCAPE P84-BCRYPT-COST P85-BACKTICK P85-CAST-NAME P85-CASE-SEMICOLON P85-FREE-FUNC; do
  grep -q "\"rule\": \"$rule\"" "$TMP/scan83.json" && fail "target 8.3: $rule (introduced after 8.3) was reported"
done
echo "scanner target: ok"

# Generic method names: SplObjectStorage::contains() only counts where SplObjectStorage is used at all
mkdir -p "$TMP/spl"
printf '<?php\nclass Post { public function add($c) { if (!$this->comments->contains($c)) { $this->comments->add($c); } } }\n' > "$TMP/spl/Collection.php"
printf '<?php\n$s = new SplObjectStorage();\n$s->attach(new stdClass());\n' > "$TMP/spl/Storage.php"
php "$DIR/scripts/scan_code.php" "$TMP/spl" > "$TMP/spl.json"
grep -q '"file": "Collection.php"' "$TMP/spl.json" && fail "->contains() on a collection reported as SplObjectStorage"
grep -q '"file": "Storage.php"' "$TMP/spl.json" || fail "SplObjectStorage::attach() not reported"
echo "scanner generic methods: ok"

# Guards that depend on the PHP running the scan (function_exists, class_exists...) are only evaluated when that PHP
# is the target's minor version; otherwise they are "?" (check by hand), never a guess
mkdir -p "$TMP/guard"
printf '<?php\nif (function_exists("no_such_function_here")) {\n    each($a);\n}\n' > "$TMP/guard/a.php"
RUNTIME="$(php -r 'echo PHP_MAJOR_VERSION . "." . PHP_MINOR_VERSION;')"
OTHER="8.5"; [ "$RUNTIME" = "8.5" ] && OTHER="8.4"
php "$DIR/scripts/scan_code.php" "$TMP/guard" --target="$RUNTIME" | grep -q '"guard_state": "mati"' || fail "guard not evaluated on the target PHP itself"
php "$DIR/scripts/scan_code.php" "$TMP/guard" --target="$OTHER" | grep -q '"guard_state": "?"' || fail "function_exists() guard evaluated with a PHP that is not the target"
echo "scanner guards: ok"

# Loose comparison with 0: only when the other side can be a non-numeric string (measured false positives)
mkdir -p "$TMP/cmp"
cat > "$TMP/cmp/a.php" <<'PHP'
<?php
if (strcasecmp($a, 'inline') == 0) {}
if (0 == count($list)) {}
if (($flags & $flag) != 0) {}
if (gmp_prob_prime($v, 10) != 0) {}
if ((int) $step == 0) {}
if (strlen($s) == 0) {}
if ($status == 0) {}
PHP
php "$DIR/scripts/scan_code.php" "$TMP/cmp" > "$TMP/cmp.json"
[ "$(grep -c '"rule": "P80-LOOSE-CMP"' "$TMP/cmp.json")" = "1" ] || fail "loose comparison: expected only \$status == 0, got: $(grep -A3 'P80-LOOSE-CMP' "$TMP/cmp.json" | grep '"line"' | tr -d ' \n')"
grep -q '"line": 8' "$TMP/cmp.json" || fail "loose comparison: \$status == 0 not reported"

# is_resource(): only where a resource type that became an object in PHP 8 is used in the file
mkdir -p "$TMP/res"
printf '<?php\n$fp = fopen("x", "r");\nif (is_resource($fp)) { fclose($fp); }\n' > "$TMP/res/file.php"
printf '<?php\n$ch = curl_init();\nif (is_resource($ch)) { curl_exec($ch); }\n' > "$TMP/res/curl.php"
php "$DIR/scripts/scan_code.php" "$TMP/res" > "$TMP/res.json"
grep -q '"file": "file.php"' "$TMP/res.json" && fail "is_resource() on a file handle reported"
grep -q '"file": "curl.php"' "$TMP/res.json" || fail "is_resource() on a curl handle not reported"

# Removed INI settings: reading one (polyfills do) is harmless, setting one has no effect any more
printf '<?php\n$o = ini_get("mbstring.func_overload");\nini_set("track_errors", "1");\n' > "$TMP/res/ini.php"
php "$DIR/scripts/scan_code.php" "$TMP/res" > "$TMP/ini.json"
php -r '$f = array_filter(json_decode(file_get_contents($argv[1]), true)["findings"], fn ($x) => $x["rule"] === "P80-REMOVED-INI");
exit(array_column($f, "line") === [3] ? 0 : 1);' "$TMP/ini.json" || fail "removed INI: only ini_set() must be reported"
echo "scanner heuristics: ok"

# Null passed to scalar parameters of built-ins (8.1): exactly the lines marked "// FIND" in fixtures/null-args,
# none of the lines marked "// ok", and every finding carries its detail
php "$DIR/scripts/scan_code.php" "$DIR/fixtures/null-args" > "$TMP/null.json"
php "$DIR/tests/check_null_args.php" "$DIR/fixtures/null-args" "$TMP/null.json" || fail "P81-NULL-TO-INTERNAL does not match the // FIND markers"
echo "null arguments: ok"

# Runtime logs: CodeIgniter 3 and Laravel logs found in the repo, a PHP error_log given with --logs
php "$DIR/scripts/scan_logs.php" "$DIR/fixtures/logs-app" --logs="$DIR/fixtures/logs-external/php_errors.log" > "$TMP/logs.json" || fail "scan_logs.php failed"
php "$DIR/tests/check_logs.php" "$TMP/logs.json" || fail "scan_logs.php: groups, totals or formats are wrong"
php "$DIR/scripts/scan_logs.php" "$DIR/fixtures/logs-app" --no-auto > "$TMP/logs-none.json"
grep -q '"sources": \[\]' "$TMP/logs-none.json" || fail "--no-auto still read the logs in the repo"
php "$DIR/scripts/scan_logs.php" "$DIR/fixtures/logs-app" --max-mb=0.0005 > "$TMP/logs-cut.json"
php -r '$s = json_decode(file_get_contents($argv[1]), true)["sources"]; $read = array_sum(array_column($s, "read"));
exit($read <= 525 && $s[0]["truncated"] && ($s[1]["skipped"] ?? "") === "byte limit reached" ? 0 : 1);' "$TMP/logs-cut.json" || fail "--max-mb is not respected"
# Secrets, e-mail addresses and the log's own paths never reach the output (secret assembled here, not in the repo)
TOKEN="ghp_$(printf 'k%.0s' $(seq 1 36))"; MAIL="jane.doe@example.org"
printf '[23-Oct-2026 09:00:00 UTC] PHP Warning:  Undefined array key "%s" in /home/someone/site/src/Legacy.php on line 6\n[23-Oct-2026 09:00:01 UTC] PHP Deprecated:  json_decode(): Passing null to parameter #1 ($json) of type string is deprecated, token=%s in /home/someone/site/src/Legacy.php on line 6\n' "$MAIL" "$TOKEN" > "$TMP/secret.log"
php "$DIR/scripts/scan_logs.php" "$DIR/fixtures/logs-app" --no-auto --logs="$TMP/secret.log" > "$TMP/logs-secret.json"
php "$DIR/tests/check_logs.php" "$TMP/logs-secret.json" "$TOKEN" "$MAIL" "/home/someone" "$TMP" || fail "a secret, address or path from a log reached logs.json"
# Through audit.php: logs.json in the scan, counted, nothing written into the repo, --skip=logs and a wrong path
touch "$TMP/before-logs"
php "$DIR/scripts/audit.php" "$DIR/fixtures/logs-app" --out="$TMP/st-logs" --offline --skip=libs,phpcompat,rector --logs="$DIR/fixtures/logs-external/php_errors.log" > /dev/null 2> "$TMP/logs-audit.err" || fail "audit --logs failed"
ls "$TMP"/st-logs/logs-app/scans/*/logs.json > /dev/null 2>&1 || fail "audit --logs wrote no logs.json"
grep -q 'findings: wajib 3, deprecated 8, perilaku 4' "$TMP/logs-audit.err" || fail "log entries are not counted: $(grep findings "$TMP/logs-audit.err")"
[ -z "$(find "$DIR/fixtures/logs-app" -newer "$TMP/before-logs")" ] || fail "audit --logs wrote into the audited repo"
grep -q '"in_scan": true' "$TMP"/st-logs/logs-app/scans/*/logs.json || fail "log entries are not matched with the scanner findings"
php "$DIR/scripts/audit.php" "$DIR/fixtures/logs-app" --out="$TMP/st-nologs" --offline --skip=libs,phpcompat,rector,logs > /dev/null 2>&1
ls "$TMP"/st-nologs/logs-app/scans/*/logs.json > /dev/null 2>&1 && fail "--skip=logs still read the logs"
code=0; php "$DIR/scripts/audit.php" "$DIR/fixtures/logs-app" --out="$TMP/st-nologs" --logs="$TMP/missing.log" > /dev/null 2>&1 || code=$?
[ $code = 1 ] || fail "a missing --logs path was not refused"
echo "runtime logs: ok"

# Lint must report the curly-offset parse error
php "$DIR/scripts/lint.php" "$DIR/fixtures/legacy-app" > "$TMP/lint.json"
grep -q '"Parse error"' "$TMP/lint.json" || fail "lint did not report the parse error"
echo "lint: ok"

# Profile: PHP version hints from Dockerfiles and CI config, in nested folders too
mkdir -p "$TMP/hints/docker/php" "$TMP/hints/.github/workflows"
echo 'FROM php:7.3-fpm' > "$TMP/hints/docker/php/Dockerfile"
printf 'steps:\n  - with:\n      php-version: "7.4"\n' > "$TMP/hints/.github/workflows/ci.yml"
echo '<?php echo 1;' > "$TMP/hints/a.php"
php "$DIR/scripts/detect.php" "$TMP/hints" > "$TMP/hints.json"
grep -q '"docker/php/Dockerfile:1"' "$TMP/hints.json" || fail "PHP hint in docker/php/Dockerfile not found"
grep -q '"value": "7.4"' "$TMP/hints.json" || fail "PHP hint in the CI workflow not found"
echo "profile: ok"

# --target=latest (the default) is the newest release of ANY minor or major from php.net, a bare minor is the newest
# release of that minor; offline: LATEST_TARGET. A target above the hand-written rules (8.5) reads php-src UPGRADING
# (here from the fixture, never from the network).
mkdir -p "$TMP/releases"
echo '{"version":"8.6.1"}' > "$TMP/releases/8.json"
echo '{"version":"8.5.13"}' > "$TMP/releases/8.5.json"
echo '{"version":"8.3.36"}' > "$TMP/releases/8.3.json"
latest_of() { PHP_UPGRADE_AUDIT_RELEASES_URL="file://$TMP/releases/{version}.json" PHP_UPGRADE_AUDIT_UPGRADING_URL="file://$DIR/fixtures/upgrading/{branch}.txt" \
  php "$DIR/scripts/audit.php" "$TMP/hints" --out="$TMP/st-latest" --skip=libs,phpcompat,rector "$@" 2> "$TMP/latest.err" \
  | xargs php -r 'echo json_decode(file_get_contents($argv[1]), true)["target"];'; }
[ "$(latest_of)" = "8.6.1" ] || fail "default target is not the newest release of any minor"
grep -q 'newer than the hand-written rules' "$TMP/latest.err" || fail "no note that the target is above the rule catalogue"
[ "$(latest_of --target=latest)" = "8.6.1" ] || fail "--target=latest is not the newest release"
[ "$(latest_of --target=8.5)" = "8.5.13" ] || fail "--target=8.5 is not the newest 8.5 release"
grep -q 'newer than the hand-written rules' "$TMP/latest.err" && fail "a target inside the catalogue got the generated-rules note"
[ "$(latest_of --target=8.3)" = "8.3.36" ] || fail "--target=8.3 is not the newest 8.3 release"
[ "$(latest_of --target=8.3.30)" = "8.3.30" ] || fail "an exact --target was changed"
echo '{"version":"9.0.2"}' > "$TMP/releases/9.json"
[ "$(latest_of)" = "9.0.2" ] || fail "a new major was not picked up by --target=latest"
[ "$(latest_of --target=9.0.1)" = "9.0.1" ] || fail "--target=9.x was rejected"
rm "$TMP/releases/9.json"
[ "$(latest_of --offline)" = "$(php -r 'require $argv[1]; echo LATEST_TARGET;' "$DIR/scripts/lib.php")" ] || fail "--offline: target is not LATEST_TARGET"
grep -q 'is out' "$TMP/latest.err" && fail "--offline still asked php.net"
echo '{"error":"Unknown version"}' > "$TMP/releases/8.json"
echo '{"error":"Unknown version"}' > "$TMP/releases/8.5.json"
[ "$(latest_of)" = "8.5.12" ] || fail "an unusable php.net answer did not fall back to LATEST_TARGET"
php "$DIR/scripts/scan_code.php" "$DIR/fixtures/plain-app" --target=6.4 > /dev/null 2>&1 && fail "--target below PHP 7 was accepted"
echo "target latest: ok"

# Rules generated from php-src UPGRADING for a target above the hand-written catalogue
export PHP_UPGRADE_AUDIT_UPGRADING_URL="file://$DIR/fixtures/upgrading/{branch}.txt"
php "$DIR/scripts/scan_code.php" "$DIR/fixtures/gap-app" --target=8.6.1 > "$TMP/gap.json" || fail "scan_code on a target above the catalogue failed"
php "$DIR/tests/check_gap_rules.php" "$DIR/fixtures/gap-app" "$TMP/gap.json" || fail "generated UPGRADING rules differ from the fixture markers"
php "$DIR/scripts/scan_code.php" "$DIR/fixtures/gap-app" --target=8.5.12 > "$TMP/gap85.json"
grep -q '"generated": false' "$TMP/gap85.json" || fail "generated rules were used for a target inside the catalogue"
grep -q '"rule": "G86' "$TMP/gap85.json" && fail "a G86 rule fired for target 8.5"
# a major above the catalogue: the missing UPGRADING of 9.0 is reported, the scan still works
php "$DIR/scripts/scan_code.php" "$DIR/fixtures/gap-app" --target=9.0.1 > "$TMP/gap9.json" || fail "scan with a PHP 9 target failed"
grep -q 'PHP 9.0' "$TMP/gap9.json" || fail "the missing UPGRADING of the target minor was not reported in coverage.errors"
# a version without a release branch: php-src master is used and labelled with the version its first line names
php "$DIR/scripts/scan_code.php" "$DIR/fixtures/gap-app" --target=8.7.0 > "$TMP/gap87.json" || fail "scan with a target that only exists on php-src master failed"
grep -q '"rule": "G87-' "$TMP/gap87.json" || fail "the PHP 8.7 rules from master were not generated"
grep -q 'master (in development)' "$TMP/gap87.json" || fail "master was not reported as the source of the PHP 8.7 rules"
# target 9.0 while master is still 8.7: 8.7 is read as 8.7, 9.0 is reported as not available and says why
grep -q '"rule": "G87-' "$TMP/gap9.json" || fail "PHP 8.7 (master) was not read for a PHP 9.0 target"
grep -q 'php-src master is PHP 8.7' "$TMP/gap9.json" || fail "the error for a missing PHP 9.0 UPGRADING does not say that master is PHP 8.7"
grep -q '"rule": "G90-' "$TMP/gap9.json" && fail "the notes of master (8.7) were labelled as PHP 9.0"
# The kit is not updated but php.net is already at PHP 10: no --target means the newest release, and every
# UPGRADING in between (8.6, 9.0, 9.1, 9.2, 10.0) is read; the minor that does not exist (8.7) is skipped.
G10="$TMP/php10"; mkdir -p "$G10/rel" "$G10/up" "$G10/app"
echo '{"version":"8.6.1"}' > "$G10/rel/8.json"; echo '{"version":"9.2.0"}' > "$G10/rel/9.json"; echo '{"version":"10.0.1"}' > "$G10/rel/10.json"
cp "$DIR/fixtures/upgrading/PHP-8.6.txt" "$G10/up/PHP-8.6.txt"
for v in "9.0 gapfx9" "9.1 gapfx91" "9.2 gapfx92" "10.0 gapfx10"; do
  set -- $v
  printf 'PHP %s UPGRADE NOTES\n\n1. Deprecated Functionality\n\n========================================\n1. Deprecated Functionality\n========================================\n\n- Standard:\n  . The %s_old() function is now deprecated. Use %s_new() instead.\n' "$1" "$2" "$2" > "$G10/up/PHP-$1.txt"
done
printf '<?php\n$a = gapfx9_old(); $b = gapfx92_old(); $c = gapfx10_old(); $d = gapfx10_new();\n' > "$G10/app/a.php"
PHP_UPGRADE_AUDIT_RELEASES_URL="file://$G10/rel/{version}.json" PHP_UPGRADE_AUDIT_UPGRADING_URL="file://$G10/up/{branch}.txt" \
  php "$DIR/scripts/audit.php" "$G10/app" --out="$G10/st" --name=php10 --skip=libs,phpcompat,rector,logs > "$G10/out.txt" 2> "$G10/err.txt" || fail "audit without --target failed when php.net is at PHP 10"
grep -q 'Target: PHP 10.0.1 (latest)' "$G10/err.txt" || fail "no --target did not resolve to the newest release (PHP 10.0.1)"
php -r '$d = json_decode(file_get_contents($argv[1]), true); $c = $d["scan"]["coverage"];
  exit($c["minors"] === ["8.6", "9.0", "9.1", "9.2", "10.0"] && $c["errors"] === [] && count($d["scan"]["findings"]) === 3 ? 0 : 1);' "$(cat "$G10/out.txt")" \
  || fail "PHP 10: the UPGRADING files in between were not all read, or the findings are not the three old functions"
echo "php 10 (no update needed): ok"
# offline without a cache: no request, an error in coverage, exit 0
PHP_UPGRADE_AUDIT_UPGRADING_URL="" php "$DIR/scripts/scan_code.php" "$DIR/fixtures/gap-app" --target=8.6.1 --offline > "$TMP/gapoff.json" 2>/dev/null \
  || fail "scan_code --offline failed"
unset PHP_UPGRADE_AUDIT_UPGRADING_URL
echo "generated rules: ok"

# Libraries committed into a repo without Composer: found with their versions and checked against the target
php "$DIR/scripts/detect.php" "$DIR/fixtures/plain-app" > "$TMP/plain-profile.json"
grep -q '"source": "plugin.php (Requires PHP)"' "$TMP/plain-profile.json" || fail "WordPress Requires PHP header not used as a PHP hint"
grep -q '"path": "includes/lib/vendor"' "$TMP/plain-profile.json" || fail "committed Composer install not listed"
if [ -f "$DIR/tools/vendor/autoload.php" ]; then
  php "$DIR/scripts/check_libs.php" "$DIR/fixtures/plain-app" --offline > "$TMP/plain-libs.json"
  php -r '$p = array_column(json_decode(file_get_contents($argv[1]), true)["packages"], "status", "name");
  exit($p === ["example/old-pdf" => "tidak-didukung", "example/new-mail" => "aman"] ? 0 : 1);' "$TMP/plain-libs.json" || fail "bundled packages not checked: $(head -c 400 "$TMP/plain-libs.json")"
fi
echo "bundled libraries: ok"

# Library status: an open constraint alone is not a reason to check by hand; a pre-PHP-8.0 release is
if [ -f "$DIR/tools/vendor/autoload.php" ]; then
  mkdir -p "$TMP/libs"
  echo '{"require":{"php":">=8.1"}}' > "$TMP/libs/composer.json"
  cat > "$TMP/libs/composer.lock" <<'JSON'
{"packages":[
 {"name":"acme/modern","version":"2.1.0","require":{"php":">=8.1"},"time":"2025-06-01T00:00:00+00:00","notification-url":"https://packagist.org/downloads/"},
 {"name":"acme/ancient","version":"1.0.0","require":{"php":">=5.3"},"time":"2015-01-01T00:00:00+00:00","notification-url":"https://packagist.org/downloads/"},
 {"name":"acme/old-only","version":"1.0.0","require":{"php":"^7.1"},"time":"2019-01-01T00:00:00+00:00","notification-url":"https://packagist.org/downloads/"}
],"packages-dev":[]}
JSON
  php "$DIR/scripts/check_libs.php" "$TMP/libs" --target=8.5.12 --offline > "$TMP/libs.json"
  php -r '
  $s = array_column(json_decode(file_get_contents($argv[1]), true)["packages"], "status", "name");
  $want = ["acme/modern" => "aman", "acme/ancient" => "cek-manual", "acme/old-only" => "tidak-didukung"];
  if ($s !== $want) { fwrite(STDERR, json_encode($s) . "\n"); exit(1); }' "$TMP/libs.json" || fail "library statuses are wrong"
  echo "library status: ok"

  # Security advisories (Packagist API, seeded in the cache): only the ones that affect the installed version,
  # the lowest fixed version that supports the target, links to GHSA and CVE; none with --offline
  mkdir -p "$TMP/adv" "$TMP/adv-cache"
  echo '{"require":{"php":"^8.1"}}' > "$TMP/adv/composer.json"
  echo '{"packages":[{"name":"acme/vuln","version":"v1.0.0","require":{"php":"^8.1"},"time":"2026-01-01T00:00:00+00:00","notification-url":"https://packagist.org/downloads/"}],"packages-dev":[]}' > "$TMP/adv/composer.lock"
  cat > "$TMP/adv-cache/advisories~acme~vuln.json" <<'JSON'
[{"advisoryId":"PKSA-aaaa-bbbb-cccc","remoteId":"GHSA-2x45-7fc3-mxwq","title":"Weak keys accepted","link":"https://github.com/advisories/GHSA-2x45-7fc3-mxwq","cve":"CVE-2025-45769","affectedVersions":"<1.2.0","severity":"high","reportedAt":"2025-07-31 21:31:53","sources":[]},
 {"advisoryId":"PKSA-dddd-eeee-ffff","remoteId":"acme/vuln/CVE-2025-45769.yaml","title":"Weak keys accepted","link":"","cve":"CVE-2025-45769","affectedVersions":"<1.2.0","severity":"high","sources":[{"name":"GitHub","remoteId":"GHSA-2x45-7fc3-mxwq"}]},
 {"advisoryId":"PKSA-gggg-hhhh-iiii","remoteId":"GHSA-8xf4-w7qw-pjjw","title":"Old bug","link":"javascript:alert(1)","cve":"CVE-2021-46743","affectedVersions":"<0.5.0","severity":"critical","sources":[]}]
JSON
  cat > "$TMP/adv-cache/acme~vuln.json" <<'JSON'
{"packages":{"acme/vuln":[
 {"version":"v1.3.0","version_normalized":"1.3.0.0","require":{"php":"^9.0"},"time":"2026-09-01T00:00:00+00:00"},
 {"version":"v1.2.0","version_normalized":"1.2.0.0","require":{"php":"^8.1"},"time":"2026-06-01T00:00:00+00:00"},
 {"version":"v1.1.0","version_normalized":"1.1.0.0","require":{"php":"^8.1"},"time":"2026-03-01T00:00:00+00:00"},
 {"version":"v1.0.0","version_normalized":"1.0.0.0","require":{"php":"^8.1"},"time":"2026-01-01T00:00:00+00:00"}]}}
JSON
  php "$DIR/scripts/check_libs.php" "$TMP/adv" --target=8.5.12 --cache="$TMP/adv-cache" > "$TMP/adv.json"
  php -r '
  $d = json_decode(file_get_contents($argv[1]), true); $p = $d["packages"][0];
  $a = $p["advisories"] ?? [];
  $ok = $d["advisories"]["checked"] === true && $d["advisories"]["count"] === 1 && count($a) === 1
     && $a[0]["id"] === "GHSA-2x45-7fc3-mxwq" && $a[0]["cve"] === "CVE-2025-45769" && $a[0]["severity"] === "high"
     && $a[0]["url"] === "https://github.com/advisories/GHSA-2x45-7fc3-mxwq" && $a[0]["cve_url"] === "https://www.cve.org/CVERecord?id=CVE-2025-45769"
     && ($p["fixed_in"]["version"] ?? null) === "v1.2.0";
  if (!$ok) { fwrite(STDERR, json_encode($d, JSON_PRETTY_PRINT)); exit(1); }' "$TMP/adv.json" || fail "security advisories are wrong"
  php "$DIR/scripts/check_libs.php" "$TMP/adv" --target=8.5.12 --cache="$TMP/adv-cache" --offline > "$TMP/adv-off.json"
  php -r '$d = json_decode(file_get_contents($argv[1]), true); exit($d["advisories"]["checked"] === false && !isset($d["packages"][0]["advisories"]) ? 0 : 1);' "$TMP/adv-off.json" \
    || fail "--offline still reported advisories"
  echo "security advisories: ok"

  # Upgrade notes with sources for known breaking changes (the fixture has php-jwt 5, guzzle 6, monolog 1,
  # Swift Mailer 5 and PHPUnit 7)
  php "$DIR/scripts/check_libs.php" "$DIR/fixtures/legacy-app" --offline > "$TMP/notes-libs.json"
  php -r '
  $n = [];
  foreach (json_decode(file_get_contents($argv[1]), true)["packages"] as $p) {
      foreach ($p["upgrade_notes"] ?? [] as $u) { $n[$p["name"]][] = $u["to"] ?? "replace: " . $u["replaced_by"]; foreach ($u["evidence"] as $e) { if (!str_starts_with($e["url"], "https://")) exit(2); } }
  }
  $want = ["guzzlehttp/guzzle" => ["7.0.0"], "monolog/monolog" => ["2.0.0", "3.0.0"], "swiftmailer/swiftmailer" => ["replace: symfony/mailer"],
      "firebase/php-jwt" => ["7.0.0"], "phpunit/phpunit" => ["10.0.0"]];
  if ($n !== $want) { fwrite(STDERR, json_encode($n) . "\n"); exit(1); }' "$TMP/notes-libs.json" || fail "library upgrade notes are wrong"
  grep -q '"packagist": "https://packagist.org/packages/firebase/php-jwt"' "$TMP/notes-libs.json" || fail "Packagist link missing"
  php -r 'foreach (require $argv[1] as $n) { foreach (["package", "from", "sev", "en", "id", "evidence"] as $k) { if (!isset($n[$k]) || !(isset($n["to"]) || isset($n["replaced_by"]))) { fwrite(STDERR, "library_notes.php: $k missing\n"); exit(1); } } }' "$DIR/scripts/library_notes.php" || fail "library_notes.php entry incomplete"
  echo "library notes: ok"
fi

# PHPCompatibility must find its standard even when Composer skipped its plugins (root, CI, --no-plugins)
if [ -f "$DIR/tools/vendor/autoload.php" ]; then
  php "$DIR/scripts/run_tools.php" "$DIR/fixtures/legacy-app" --out="$TMP/tools" --only=phpcompat
  grep -q '"ok": true' "$TMP/tools/phpcompat.json" || fail "PHPCompatibility did not run: $(grep -m1 stderr "$TMP/tools/phpcompat.json")"
  echo "phpcompat: ok"
else
  echo "phpcompat: skipped (tools not installed)"
fi

# History: two scans → two versions, the first one byte-identical afterwards
STORE="$TMP/store"
php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app" --out="$STORE" --name=legacy-app --skip=rector,phpcompat --offline 2>/dev/null >/dev/null
FIRST="$(ls "$STORE/legacy-app/scans" | head -1)"
SUM1="$(php -r 'echo md5_file($argv[1]);' "$STORE/legacy-app/scans/$FIRST/report.json")"
# Local paths in notes (and in tool stderr) must not reach the report
echo "{\"summary\":\"first review\",\"notes\":[{\"sev\":\"info\",\"title\":\"t\",\"body\":\"see $DIR/tools/x.php and /home/someone/project/a.php and /Users/someone/w/b.php\"}]}" > "$STORE/legacy-app/scans/$FIRST/notes.json"
sleep 1
php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app" --out="$STORE" --name=legacy-app --skip=rector,phpcompat --offline 2>/dev/null >/dev/null
[ "$(ls "$STORE/legacy-app/scans" | wc -l | tr -d ' ')" = "2" ] || fail "expected 2 scan versions"
[ "$SUM1" = "$(php -r 'echo md5_file($argv[1]);' "$STORE/legacy-app/scans/$FIRST/report.json")" ] || fail "first scan was modified"
SECOND="$(ls "$STORE/legacy-app/scans" | tail -1)"
grep -q '"carried_from"' "$STORE/legacy-app/scans/$SECOND/notes.json" || fail "notes were not carried over"
echo "history: ok"

# SARIF for code scanning: one result per counted finding, levels by severity, never written into the repo
php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app" --out="$TMP/st-sarif" --name=legacy-app --offline --skip=phpcompat,rector --sarif="$TMP/out.sarif" > /dev/null 2> "$TMP/sarif.err" \
  || fail "audit --sarif failed: $(tail -3 "$TMP/sarif.err")"
php -r '
$s = json_decode(file_get_contents($argv[1]), true); $run = $s["runs"][0];
preg_match("/wajib (\d+), deprecated (\d+), perilaku (\d+)/", file_get_contents($argv[2]), $m);
$lv = array_count_values(array_column($run["results"], "level"));
$ids = array_column($run["tool"]["driver"]["rules"], "id");
$ok = $s["version"] === "2.1.0" && ($lv["error"] ?? 0) === (int) $m[1] && ($lv["warning"] ?? 0) === (int) $m[2] && ($lv["note"] ?? 0) >= (int) $m[3]
   && in_array("LINT-ERROR", $ids, true) && in_array("P82-DOLLAR-BRACE", $ids, true)
   && array_filter($run["results"], fn ($r) => $r["locations"][0]["physicalLocation"]["artifactLocation"]["uri"] === "src/Legacy.php") !== [];
if (!$ok) { fwrite(STDERR, json_encode($lv) . " vs " . ($m[0] ?? "?") . "\n"); exit(1); }' "$TMP/out.sarif" "$TMP/sarif.err" || fail "SARIF does not match the findings"
code=0; php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app" --out="$TMP/st-sarif" --sarif="$DIR/fixtures/legacy-app/x.sarif" --offline > /dev/null 2>&1 || code=$?
[ $code = 1 ] && [ ! -e "$DIR/fixtures/legacy-app/x.sarif" ] || fail "--sarif inside the audited repo was not refused"
php "$DIR/scripts/audit.php" "$DIR/fixtures/null-args" --out="$TMP/st-null" --name=null-args --offline --skip=libs,phpcompat,rector --sarif="$TMP/null.sarif" > /dev/null 2>&1 \
  || fail "audit --sarif on fixtures/null-args failed"
php -r '$r = json_decode(file_get_contents($argv[1]), true)["runs"][0]["results"];
$want = ["Argument 1 of json_decode() can be null: \$this->input->post(\x27payload\x27) (CodeIgniter input).", "Argument 1 of strtoupper() can be null via \$role (line 9):", "Argument 1 of json_decode() is a literal null."];
$texts = array_column(array_column(array_filter($r, fn ($x) => $x["ruleId"] === "P81-NULL-TO-INTERNAL"), "message"), "text");
foreach ($want as $w) { if (!array_filter($texts, fn ($t) => str_starts_with($t, $w))) { fwrite(STDERR, "missing: $w\n"); exit(1); } }
$conf = array_column(array_column(array_filter($r, fn ($x) => $x["ruleId"] === "P81-NULL-TO-INTERNAL"), "properties"), "confidence");
exit(count($texts) === 14 && in_array("tinggi", $conf, true) && in_array("rendah", $conf, true) ? 0 : 1);' "$TMP/null.sarif" || fail "SARIF does not carry the null-argument detail and confidence"
echo "sarif: ok"

# Render in both languages, offline, without local paths
for lang in en id; do
  php "$DIR/scripts/render.php" --store="$STORE" --out="$TMP/report-$lang.html" --lang="$lang" --offline 2>/dev/null
  grep -q 'fonts.googleapis' "$TMP/report-$lang.html" && fail "offline report still loads web fonts"
  grep -q "$DIR" "$TMP/report-$lang.html" && fail "report contains a local absolute path"
  grep -qE '/home/someone|/Users/someone' "$TMP/report-$lang.html" && fail "report contains a home folder path"
  if command -v node >/dev/null 2>&1; then
    node "$DIR/tests/i18n_check.js" "$DIR/assets/report-template.html" > /dev/null || fail "report template I18N has duplicate or missing keys"
    sed -n '/^<script>$/,/^<\/script>$/p' "$TMP/report-$lang.html" | sed '1d;$d' > "$TMP/check.js"
    node --check "$TMP/check.js" || fail "report script does not parse ($lang)"
  fi
done

# Open every page of the report in a DOM (catches runtime errors and blank pages that a syntax check misses)
if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1; then
  [ -d "$DIR/tests/node_modules/jsdom" ] || (cd "$DIR/tests" && npm install --silent --no-audit --no-fund >/dev/null 2>&1) || true
  if [ -d "$DIR/tests/node_modules/jsdom" ]; then
    for lang in en id; do
      node "$DIR/tests/page_check.js" "$TMP/report-$lang.html" --expect-link=https://wiki.php.net/rfc/bcrypt_cost_2023 || fail "a report page failed to render ($lang)"
    done
    # The detail of each null-argument finding and its own confidence are shown, in both languages
    php "$DIR/scripts/render.php" --store="$TMP/st-null" --out="$TMP/null-en.html" --lang=en --offline 2> /dev/null
    php "$DIR/scripts/render.php" --store="$TMP/st-null" --out="$TMP/null-id.html" --lang=id --offline 2> /dev/null
    node "$DIR/tests/page_check.js" "$TMP/null-en.html" "--expect-text=argument 1 of json_decode() can be null: \$this->input->post('payload') (CodeIgniter input)" \
      "--expect-text=argument 1 of strtoupper() can be null via \$role (line 9)" "--expect-text=Confidence: low" > /dev/null || fail "null-argument detail not shown (en)"
    node "$DIR/tests/page_check.js" "$TMP/null-id.html" "--expect-text=argumen 1 json_decode() bisa null: \$this->input->post('payload') (CodeIgniter input)" \
      "--expect-text=lewat \$role (baris 9)" "--expect-text=Keyakinan: rendah" > /dev/null || fail "null-argument detail not shown (id)"
    # The runtime log section, and the hint when no log was read
    php "$DIR/scripts/render.php" --store="$TMP/st-logs" --out="$TMP/logs-en.html" --lang=en --offline 2> /dev/null
    php "$DIR/scripts/render.php" --store="$TMP/st-logs" --out="$TMP/logs-id.html" --lang=id --offline 2> /dev/null
    node "$DIR/tests/page_check.js" "$TMP/logs-en.html" "--expect-text=Runtime logs: 3 file(s), 3 fatal, 7 deprecated, 4 warning (18 occurrence(s))" \
      "--expect-text=only in the logs" "--expect-text=also found by the scanner" "--expect-text=outside the repo" > /dev/null || fail "runtime log section not shown (en)"
    node "$DIR/tests/page_check.js" "$TMP/logs-id.html" "--expect-text=Log runtime: 3 file, 3 fatal, 7 deprecated, 4 warning (18 kejadian)" "--expect-text=hanya di log" > /dev/null || fail "runtime log section not shown (id)"
    node "$DIR/tests/page_check.js" "$TMP/null-en.html" "--expect-text=Runtime logs: none read" > /dev/null || fail "no hint when no log was read"
  else
    echo "pages: skipped (could not install jsdom; run 'npm install' in tests/)"
  fi
else
  echo "pages: skipped (node/npm not found)"
fi
echo "render: ok"

# Redaction end to end: a token in notes (summary, body, code) never reaches the HTML
TOKEN="gh""p_$(printf 'Z9y8%.0s' 1 2 3 4 5 6 7 8 9)"
PASSWD="hunter2-$(date +%s)"
RSTORE="$TMP/redact-store"
cp -r "$STORE" "$RSTORE"
LAST="$(ls "$RSTORE/legacy-app/scans" | tail -1)"
cat > "$RSTORE/legacy-app/scans/$LAST/notes.json" <<JSON
{"summary":"Token $TOKEN was found in composer.json.",
 "notes":[{"sev":"wajib","title":"Credentials","body":"Remove https://$TOKEN@github.com/acme/x.git",
  "code":[{"where":"config.php:3","before":"\$db['password'] = '$PASSWD';","after":"\$db['password'] = getenv('DB_PASSWORD');"}]}]}
JSON
php "$DIR/scripts/render.php" --store="$RSTORE" --out="$TMP/redact.html" --offline 2> "$TMP/redact.log"
grep -q "$TOKEN" "$TMP/redact.html" && fail "a token from notes.json reached the report"
grep -q "$PASSWD" "$TMP/redact.html" && fail "a password from a code sample reached the report"
grep -q 'REDACTED' "$TMP/redact.html" || fail "nothing was redacted"
grep -qE '[1-9][0-9]* value\(s\) redacted' "$TMP/redact.log" || fail "render log does not report the redactions"
echo "redaction end to end: ok"

# Robustness: a repo without composer.json, and one with a minified file, do not crash any step
mkdir -p "$TMP/nocomposer" "$TMP/minified"
printf '<?php\nfunction f($a) { return each($a); }\n' > "$TMP/nocomposer/a.php"
php -r 'echo "<?php "; for ($i = 0; $i < 300; $i++) echo "function f$i(\$a){return \$a{0}.mysql_query(\"x\");} "; echo "\n";' > "$TMP/minified/min.php"
for r in nocomposer minified; do
  php "$DIR/scripts/audit.php" "$TMP/$r" --out="$TMP/robust" --name=$r --skip=rector --offline > /dev/null 2> "$TMP/robust-$r.log" || fail "audit.php crashed on $r: $(tail -3 "$TMP/robust-$r.log")"
  grep -qiE 'fatal|failed \(exit' "$TMP/robust-$r.log" && fail "a step failed on $r: $(grep -iE 'fatal|failed' "$TMP/robust-$r.log" | head -2)"
done
grep -q '"composer": false' "$TMP/robust"/nocomposer/scans/*/libs.json || fail "no-composer repo: libs.json should say composer false"
grep -q 'min.php' "$TMP/robust"/minified/scans/*/profile.json || fail "minified file not detected"
[ "$(grep -c '"rule": "EXT-MYSQL"' "$TMP/robust"/minified/scans/*/scan.json)" -ge 300 ] || fail "findings on one minified line were deduplicated away"
php "$DIR/scripts/render.php" --store="$TMP/robust" --out="$TMP/robust.html" --offline 2> /dev/null || fail "render failed on the robustness store"
echo "robustness: ok"

# Notes validator: the carried-over notes of the second scan are flagged, a good file passes, a bad one fails
set +e
php "$DIR/scripts/validate_notes.php" --store="$STORE" > "$TMP/val.txt"; code=$?
set -e
[ "$code" = 10 ] || fail "validate_notes must exit 10 while carried_from is still set (got $code)"
grep -q 'carried_from' "$TMP/val.txt" || fail "validate_notes did not flag carried_from"
php "$DIR/scripts/render.php" --store="$STORE" --out="$TMP/r.html" 2> "$TMP/render-warn.txt"
grep -q 'carried_from' "$TMP/render-warn.txt" || fail "render.php did not warn about unreviewed notes"
cat > "$TMP/good.json" <<'JSON'
{"status":{"level":"deprecated","label":"Ready after 2 fixes"},"summary":"Runs on the target.",
 "notes":[{"sev":"deprecated","title":"Implicit nullable","body":"Add ?.","files":["a.php:3"],
 "code":[{"where":"a.php:3","before":"function f(Foo $x = null)","after":"function f(?Foo $x = null)"}]}]}
JSON
php "$DIR/scripts/validate_notes.php" "$TMP/good.json" > /dev/null || fail "a valid notes.json was rejected"
GHTOKEN="gh""p_$(printf 'a1B2%.0s' 1 2 3 4 5 6 7 8 9)"
cat > "$TMP/bad.json" <<JSON
{"status":{"level":"must-fix"},"sumary":"x","notes":[{"sev":"high","title":"","body":"token $GHTOKEN",
 "code":[{"before":"x = 1"}]}]}
JSON
set +e
php "$DIR/scripts/validate_notes.php" "$TMP/bad.json" --json > "$TMP/bad-out.json"; code=$?
set -e
[ "$code" = 10 ] || fail "an invalid notes.json was accepted"
for w in status.level sumary 'notes\[0\].sev' 'notes\[0\].title' 'notes\[0\].code\[0\].after' 'notes\[0\].body'; do
  grep -q "\"where\": \"$w\"" "$TMP/bad-out.json" || fail "validator missed $w"
done
grep -q "$GHTOKEN" "$TMP/bad-out.json" && fail "validator output contains the secret"
echo "validate notes: ok"

# Evidence: links a reader can check, and the proof that suggested code ran on the target PHP
EV_URL="https://github.com/php/php-src/blob/PHP-8.4/UPGRADING"
cat > "$TMP/ev-good.json" <<JSON
{"summary":"x","notes":[{"sev":"perilaku","title":"bcrypt cost","body":"b",
 "code":[{"before":"password_hash(\$p, PASSWORD_DEFAULT)","after":"password_hash(\$p, PASSWORD_DEFAULT, ['cost' => 12])",
   "proof":{"php":"8.5.12","run":"php check.php","output":"\$2y\$12\$"}}],
 "evidence":[{"title":"PHP 8.4 UPGRADING","url":"$EV_URL","kind":"php-src","quote":"increased from '10' to '12'"}]}]}
JSON
php "$DIR/scripts/validate_notes.php" "$TMP/ev-good.json" > "$TMP/ev-good.txt" || fail "valid evidence rejected: $(cat "$TMP/ev-good.txt")"
grep -q 'warning' "$TMP/ev-good.txt" && fail "valid evidence gave warnings: $(cat "$TMP/ev-good.txt")"
cat > "$TMP/ev-bad.json" <<'JSON'
{"summary":"x","notes":[{"sev":"wajib","title":"no evidence","body":"b","code":[{"before":"a","after":"b"}]},
 {"sev":"info","title":"bad link","body":"b","evidence":[{"title":"x","url":"javascript:alert(1)"}],
  "code":[{"before":"a","after":"b","proof":{"php":"latest"}}]}]}
JSON
set +e
php "$DIR/scripts/validate_notes.php" "$TMP/ev-bad.json" --json > "$TMP/ev-bad.out"; code=$?
set -e
[ "$code" = 10 ] || fail "javascript: evidence url accepted"
for w in 'notes\[0\].evidence' 'notes\[1\].evidence\[0\].url' 'notes\[1\].code\[0\].proof'; do
  grep -q "\"where\": \"$w\"" "$TMP/ev-bad.out" || fail "validator missed $w"
done
if command -v node >/dev/null 2>&1 && [ -d "$DIR/tests/node_modules/jsdom" ]; then
  EVSTORE="$TMP/ev-store"
  php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app" --out="$EVSTORE" --name=ev --skip=rector,phpcompat,libs --offline > /dev/null 2>&1
  php -r '$g = json_decode(file_get_contents($argv[1]), true); $b = json_decode(file_get_contents($argv[2]), true);
    $g["notes"][] = $b["notes"][1]; file_put_contents($argv[3], json_encode($g));' "$TMP/ev-good.json" "$TMP/ev-bad.json" "$(ls -d "$EVSTORE"/ev/scans/*)/notes.json"
  php "$DIR/scripts/render.php" --store="$EVSTORE" --out="$TMP/ev.html" --offline 2> /dev/null
  node "$DIR/tests/page_check.js" "$TMP/ev.html" --expect-link="$EV_URL" > /dev/null || fail "evidence link missing or an unsafe link was rendered"
fi
echo "evidence: ok"

# Framework comparison: deliberate conflicts are found, and --store adds a version per run
F="$DIR/fixtures/framework"
CMP=(--old="$F/old" --new="$F/new" --app="$F/app" --official="$F/official" --new-config="$F/new-config" --app-config="$F/app/config")
php "$DIR/scripts/compare_framework.php" "${CMP[@]}" 2>/dev/null > "$TMP/cmp.json"
php -r '
$d = json_decode(file_get_contents($argv[1]), true);
$o = array_map(fn ($x) => $x["class"] . "::" . $x["member"], $d["overrides"]["new"]);
$u = array_column($d["usage"], "what");
$need = ["MY_Input::post()", "MY_Email::send()", "Thing::"];
$use = ["libraries/Encrypt.php", "helpers/legacy_helper.php", "CI_DB_query_builder::where_in()", "CI_Input::_clean_input_keys()", "legacy_thing()"];
$miss = array_merge(array_diff($need, $o), array_diff($use, $u));
if (($d["adapter"] ?? null) !== "codeigniter3") $miss[] = "adapter codeigniter3 not detected";
if ($d["local_patches"]["changed"] !== ["libraries/Email.php"]) $miss[] = "local patch in libraries/Email.php";
if (($d["config"][0]["new_keys"] ?? []) !== ["\$config[\x27new_key\x27]"]) $miss[] = "new config key";
if ($miss) { fwrite(STDERR, "compare_framework missed: " . implode(", ", $miss) . "\n"); exit(1); }
' "$TMP/cmp.json" || fail "compare_framework.php did not report the fixture conflicts"
grep -q '<?phpclass' "$TMP/cmp.json" && fail "local patch diff glues the open tag to the next token"
php "$DIR/scripts/compare_framework.php" "${CMP[@]}" --adapter=none 2>/dev/null > "$TMP/cmp-generic.json"
grep -q '"MY_Input"' "$TMP/cmp-generic.json" || fail "generic comparison lost the signature conflict"
grep -q 'Encrypt.php"' "$TMP/cmp-generic.json" && grep -q '"kind": "file framework dihapus"' "$TMP/cmp-generic.json" && fail "generic comparison used CodeIgniter loader rules"
php "$DIR/scripts/compare_framework.php" "${CMP[@]}" --store="$STORE" --name="Framework merge" 2>/dev/null > /dev/null
sleep 1
php "$DIR/scripts/compare_framework.php" "${CMP[@]}" --store="$STORE" --name="Framework merge" 2>/dev/null > /dev/null
[ "$(ls "$STORE/framework-merge/scans" | wc -l | tr -d ' ')" = "2" ] || fail "second comparison did not add a version"
echo "compare framework: ok"

# Runtime proof: classes load in a scratch copy; the PHP 8 signature conflict fails, the rest is classified
if command -v composer > /dev/null 2>&1; then
  php "$DIR/scripts/load_classes.php" "$DIR/fixtures/composer-app" --work="$TMP/work" > "$TMP/rt.json" 2> "$TMP/rt.err" || fail "load_classes.php failed: $(tail -3 "$TMP/rt.err")"
  php -r '
  $d = json_decode(file_get_contents($argv[1]), true);
  $ok = $d["mode"] === "composer" && array_column($d["failed"], "type", "unit") === ["App\\Model\\Report" => "signature"]
     && array_column($d["unresolved"], "missing", "unit") === ["App\\Model\\Optional" => "acme/missing", "App\\Model\\Plugin" => "Vendor\\Sdk\\BasePlugin"]
     && count($d["deprecations"]) === 1 && str_contains($d["deprecations"][0]["message"], "Counter::count()")
     && str_contains($d["library_deprecations"][0]["message"] ?? "", "OldApi") && $d["loaded"] === 4;
  if (!$ok) { fwrite(STDERR, json_encode($d, JSON_PRETTY_PRINT)); exit(1); }' "$TMP/rt.json" || fail "composer mode did not classify the fixture classes"
  [ -d "$DIR/fixtures/composer-app/vendor" ] && fail "load_classes.php installed into the audited repo"
  echo "load classes (composer): ok"
else
  echo "load classes (composer): skipped (composer not installed)"
fi
CHECK_FILES='
$d = json_decode(file_get_contents($argv[1]), true);
$skipped = array_column($d["skipped"], "file"); sort($skipped);
$ok = $d["mode"] === $argv[2] && $skipped === ["index.php", "plugin.php", "tests/stubs.php"]
   && array_column($d["failed"], "type", "unit") === ["includes/class-widget.php" => "signature"]
   && array_column($d["unresolved"], "missing", "unit") === ["includes/class-loader.php" => "constant PLAIN_DIR", "includes/class-rest.php" => "WP_REST_Controller"]
   && $d["loaded"] === 2;
if (!$ok) { fwrite(STDERR, json_encode($d, JSON_PRETTY_PRINT)); exit(1); }'
php "$DIR/scripts/load_classes.php" "$DIR/fixtures/plain-app" --work="$TMP/work" > "$TMP/rt-files.json"
php -r "$CHECK_FILES" "$TMP/rt-files.json" files || fail "files mode did not classify the fixture files"
# composer.json without "autoload" (common in WordPress plugins and CodeIgniter 3): same result through the files mode
if command -v composer > /dev/null 2>&1; then
  cp -r "$DIR/fixtures/plain-app" "$TMP/plain-composer"
  echo '{"name":"example/plain","require":{"php":">=7.2"}}' > "$TMP/plain-composer/composer.json"
  php "$DIR/scripts/load_classes.php" "$TMP/plain-composer" --work="$TMP/work" --offline > "$TMP/rt-pc.json"
  php -r "$CHECK_FILES" "$TMP/rt-pc.json" composer+files || fail "composer.json without autoload did not fall back to the files mode"
fi
php "$DIR/scripts/audit.php" "$DIR/fixtures/plain-app" --out="$TMP/rtstore" --skip=rector,phpcompat,libs --offline --load-classes > /dev/null 2>&1
grep -q '"tool": "load_classes"' "$TMP/rtstore"/plain-app/scans/*/report.json || fail "audit.php --load-classes did not store the runtime proof"
echo "load classes (files): ok"

# PHP in Docker (--php=docker): same runtime proof as a local binary, nothing left behind
if [ "${PHP_UPGRADE_AUDIT_TEST_DOCKER:-auto}" != "0" ] && docker info > /dev/null 2>&1 && command -v composer > /dev/null 2>&1; then
  php "$DIR/scripts/audit.php" "$DIR/fixtures/composer-app" --out="$TMP/st-docker" --target=8.5.12 --php=docker --load-classes --skip=libs,phpcompat,rector > "$TMP/dk.out" 2> "$TMP/dk.err" \
    || fail "audit --php=docker failed: $(tail -3 "$TMP/dk.err")"
  php -r '$r = json_decode(file_get_contents(trim(file_get_contents($argv[1]))), true);
    $ok = $r["php_runtime"] === "8.5.12" && $r["lint"]["php"] === "8.5.12" && $r["runtime"]["php"] === "8.5.12"
       && array_column($r["runtime"]["failed"], "type", "unit") === ["App\\Model\\Report" => "signature"] && $r["runtime"]["loaded"] === 4;
    if (!$ok) { fwrite(STDERR, json_encode($r["runtime"], JSON_PRETTY_PRINT)); exit(1); }' "$TMP/dk.out" || fail "--php=docker did not prove the fixture on PHP 8.5.12"
  [ -n "$(docker ps -aq --filter name=php-upgrade-audit-)" ] && fail "--php=docker left a container behind"
  [ -n "$(ls -A "$TMP/st-docker/.cache/docker" 2>/dev/null)" ] && fail "--php=docker left its wrapper behind"
  [ -d "$DIR/fixtures/composer-app/vendor" ] && fail "--php=docker installed into the audited repo"
  code=0; php "$DIR/scripts/audit.php" "$DIR/fixtures/composer-app" --out="$TMP/st-docker" --php='docker:8.5;rm' > /dev/null 2>&1 || code=$?
  [ $code = 1 ] || fail "--php=docker with an unsafe tag was not refused (exit $code)"
  echo "php in docker: ok"
else
  echo "php in docker: skipped (no docker daemon or composer)"
fi

# First run: --help everywhere, exit codes, --fail-on, PHP version warning
for s in audit scan_code lint check_libs run_tools detect compare_framework render validate_notes load_classes; do
  [ -f "$DIR/scripts/$s.php" ] || continue
  php "$DIR/scripts/$s.php" --help > "$TMP/help.txt" || fail "$s.php --help did not exit 0"
  grep -q 'Usage' "$TMP/help.txt" || fail "$s.php --help has no usage line"
done
set +e
php "$DIR/scripts/audit.php" > /dev/null 2>&1; [ $? = 1 ] || fail "audit.php without arguments must exit 1"
php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app" --out="$DIR/fixtures/legacy-app/out" > /dev/null 2>&1; [ $? = 1 ] || fail "output inside the repo must exit 1"
php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app" --out="$TMP/x" --target=nine > /dev/null 2>&1; [ $? = 1 ] || fail "invalid --target must exit 1"
php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app" --out="$TMP/ci" --skip=rector,phpcompat,libs --offline --fail-on=wajib > /dev/null 2>&1; [ $? = 10 ] || fail "--fail-on=wajib must exit 10 on the fixture"
php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app/src/Clean" --out="$TMP/ci" --name=clean --skip=rector,phpcompat,libs --offline --fail-on=perilaku > /dev/null 2>&1; [ $? = 0 ] || fail "--fail-on on clean code must exit 0"
php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app" --out="$TMP/ci" --skip=rector,phpcompat,libs --offline --target=7.4 2> "$TMP/warn.txt" > /dev/null
set -e
grep -q 'Warning: target is PHP 7.4' "$TMP/warn.txt" || fail "no warning when the PHP running the audit is not the target"
[ -d "$DIR/fixtures/legacy-app/out" ] && fail "audit created a folder inside the repo"
# SKILL.md (Claude) and AGENTS.md (every other agent) describe the same standard: nothing may drift
php "$DIR/tests/check_agents_sync.php" || fail "SKILL.md, AGENTS.md, the READMEs or the version are out of sync"
echo "agent docs in sync: ok"

# Any agent: the whole AGENTS.md flow in an empty environment (no Claude variables, no real HOME), as a plain shell sees it
PLAIN="$TMP/plain"; mkdir -p "$PLAIN/home"
plain() { env -i PATH="$PATH" HOME="$PLAIN/home" LANG=C "$@"; }
plain php "$DIR/scripts/audit.php" "$DIR/fixtures/legacy-app" --out="$PLAIN/store" --name=plain --skip=libs,phpcompat,rector,logs > "$PLAIN/report-path.txt" 2> "$PLAIN/err.txt" \
  || fail "audit.php does not run in an empty environment"
grep -q 'Target: PHP' "$PLAIN/err.txt" || fail "the plain run did not print its target"
SCAN="$(ls -d "$PLAIN"/store/plain/scans/*/ | head -1)"
printf '{"summary":"plain run","notes":[{"sev":"info","title":"t","body":"b"}]}' > "${SCAN}notes.json"
plain php "$DIR/scripts/validate_notes.php" --store="$PLAIN/store" > /dev/null 2>&1 || fail "validate_notes.php does not run in an empty environment"
plain php "$DIR/scripts/render.php" --store="$PLAIN/store" --out="$PLAIN/report.html" --lang=en --offline > /dev/null 2>&1 \
  && [ -s "$PLAIN/report.html" ] || fail "render.php does not run in an empty environment"
[ -z "$(ls "$PLAIN/home" 2>/dev/null)" ] || fail "the plain run wrote into HOME: $(ls "$PLAIN/home")"
echo "plain environment: ok"
echo "first run: ok"

# Self-update: a git clone fast-forwards to what its origin published; a clone with local changes is never touched
if command -v git >/dev/null 2>&1 && git -C "$DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  U="$TMP/upd"; mkdir -p "$U/src"
  G=(git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false)
  (cd "$DIR" && git ls-files -z -co --exclude-standard | tar --null -T - -cf -) | tar -xf - -C "$U/src"
  "${G[@]}" -C "$U/src" init -q && "${G[@]}" -C "$U/src" checkout -q -b main && "${G[@]}" -C "$U/src" add -A && "${G[@]}" -C "$U/src" commit -qm base
  git clone -q --bare "$U/src" "$U/remote.git" && git clone -q "$U/remote.git" "$U/kit"
  publish() { sed -i.bak "s/\"version\": \"[^\"]*\"/\"version\": \"$1\"/" "$U/src/.claude-plugin/plugin.json" && rm "$U/src/.claude-plugin/plugin.json.bak" &&
    "${G[@]}" -C "$U/src" commit -qam "release $1" && "${G[@]}" -C "$U/src" push -q "$U/remote.git" main; }
    kitver() { php -r 'echo json_decode(file_get_contents($argv[1]), true)["version"];' "$U/$1/.claude-plugin/plugin.json"; }
  publish 1.9.0
  bash "$U/kit/scripts/update.sh" --check | tail -1 | grep -qx "update: available" || fail "update --check did not see the new version"
  [ "$(kitver kit)" != "1.9.0" ] || fail "update --check changed the clone"
  bash "$U/kit/scripts/update.sh" --force > "$U/out1.txt"
  tail -1 "$U/out1.txt" | grep -qx "update: updated" || fail "clone was not updated: $(cat "$U/out1.txt")"
  [ "$(kitver kit)" = "1.9.0" ] || fail "clone did not reach the published version"
  bash "$U/kit/scripts/update.sh" > "$U/out2.txt"
  grep -q "checked in the last 24 h" "$U/out2.txt" || fail "second check the same day went to the network"
  publish 2.0.0
  echo "local edit" >> "$U/kit/SKILL.md"
  bash "$U/kit/scripts/update.sh" --force | tail -1 | grep -qx "update: available" || fail "a clone with local changes was not reported as 'available'"
  [ "$(kitver kit)" = "1.9.0" ] && grep -q "local edit" "$U/kit/SKILL.md" || fail "a clone with local changes was modified"
  PHP_UPGRADE_AUDIT_NO_UPDATE=1 bash "$U/kit/scripts/update.sh" --force | tail -1 | grep -q "update: skipped" || fail "opt-out ignored"
  # not a git clone (plugin cache, download): compare with the published plugin.json
  mkdir -p "$U/copy" && (cd "$U/kit" && tar --exclude=.git -cf - .) | tar -xf - -C "$U/copy"
  echo '{"version": "9.9.9"}' > "$U/published.json"
  PHP_UPGRADE_AUDIT_UPDATE_URL="file://$U/published.json" bash "$U/copy/scripts/update.sh" --force | tail -1 | grep -qx "update: available" || fail "copy did not see the published version"
  echo "{\"version\": \"$(kitver copy)\"}" > "$U/published.json"
  PHP_UPGRADE_AUDIT_UPDATE_URL="file://$U/published.json" bash "$U/copy/scripts/update.sh" --force | tail -1 | grep -qx "update: up-to-date" || fail "copy at the published version not up to date"
  echo "self-update: ok"
fi
echo "all tests passed"
