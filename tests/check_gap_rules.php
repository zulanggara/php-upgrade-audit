<?php
/**
 * Checks the rules generated from UPGRADING on fixtures/gap-app: every line marked "// FIND" is reported by a
 * generated rule (id G<minor>-...), no line marked "// ok" is, and the severities follow the bullet's wording.
 *
 * Usage: php check_gap_rules.php <fixture dir> <scan.json>
 */
declare(strict_types=1);

[$root, $scanFile] = [rtrim($argv[1] ?? '', '/'), $argv[2] ?? ''];
$scan = json_decode((string) @file_get_contents($scanFile), true);
if (!is_dir($root) || !is_array($scan)) {
    fwrite(STDERR, "Usage: php check_gap_rules.php <fixture dir> <scan.json>\n");
    exit(2);
}
$expected = [];
$forbidden = [];
foreach (file("$root/example.php") as $i => $line) {
    if (preg_match('#//\s*FIND\b#', $line)) {
        $expected[$i + 1] = true;
    } elseif (preg_match('#//\s*ok\b#', $line)) {
        $forbidden[$i + 1] = true;
    }
}
$bySev = [];
$found = [];
foreach ($scan['findings'] ?? [] as $x) {
    if (!preg_match('/^G\d+-/', $x['rule'])) {
        continue;
    }
    $found[$x['line']] = true;
    $bySev[$x['line']][] = $scan['rules'][$x['rule']]['sev'] ?? '?';
    if (empty($scan['rules'][$x['rule']]['gap']) || ($scan['rules'][$x['rule']]['conf'] ?? '') !== 'rendah') {
        $problems[] = "rule {$x['rule']} is not marked gap / low confidence";
    }
}
$problems ??= [];
foreach (array_diff_key($expected, $found) as $l => $_) {
    $problems[] = "missed (marked // FIND): line $l";
}
foreach (array_intersect_key($found, $forbidden) as $l => $_) {
    $problems[] = "reported a line marked // ok: line $l";
}
foreach (array_diff_key($found, $expected, $forbidden) as $l => $_) {
    $problems[] = "reported an unmarked line: $l";
}
// 3 = deprecated function, 5 = deprecated constant, 6 = removed function, 7 = changed behaviour, 10 = deprecated method, 12 = removed extension
foreach ([3 => 'deprecated', 5 => 'deprecated', 6 => 'wajib', 7 => 'info', 10 => 'deprecated', 12 => 'wajib'] as $l => $sev) {
    if (!in_array($sev, $bySev[$l] ?? [], true)) {
        $problems[] = "line $l should have a $sev finding, got " . implode(',', $bySev[$l] ?? ['none']);
    }
}
$manual = implode(' ', array_column($scan['coverage']['manual_review'] ?? [], 'text'));
if (!str_contains($manual, 'Passing a 3rd argument to gapfx_define()')) {
    $problems[] = 'a usage-specific bullet ("Passing a 3rd argument ...") is not in coverage.manual_review';
}
$c = $scan['coverage'] ?? [];
if (empty($c['generated']) || ($c['sources'][0]['ok'] ?? false) !== true || ($c['manual_review'] ?? []) === []) {
    $problems[] = 'scan.coverage is incomplete (generated, sources, manual_review)';
}
foreach ($problems as $p) {
    fwrite(STDERR, "  $p\n");
}
exit($problems === [] ? 0 : 1);
