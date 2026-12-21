<?php
/**
 * SKILL.md (Claude) and AGENTS.md (every other agent) are two doors into the same workflow and must not drift:
 * every option of audit.php, every step script and the key terms of the standard have to be in both, the English and
 * the Indonesian README must have the same sections, and the version must be the same everywhere.
 *
 * Usage: php check_agents_sync.php
 */
declare(strict_types=1);

$root = dirname(__DIR__);
$skill = (string) file_get_contents("$root/SKILL.md");
$agents = (string) file_get_contents("$root/AGENTS.md");
$problems = [];
$both = function (string $what, string $needle) use ($skill, $agents, &$problems): void {
    foreach (['SKILL.md' => $skill, 'AGENTS.md' => $agents] as $file => $text) {
        if (!str_contains($text, $needle)) {
            $problems[] = "$file does not mention $what ($needle)";
        }
    }
};

// 1. every option audit.php --help lists
$help = (string) shell_exec(escapeshellarg(PHP_BINARY) . ' ' . escapeshellarg("$root/scripts/audit.php") . ' --help 2>&1');
preg_match_all('/^\s+--([a-z][a-z-]*)/m', $help, $m);
foreach (array_unique($m[1]) as $opt) {
    if ($opt !== 'help') {
        $both("the audit.php option --$opt", "--$opt");
    }
}

// 2. every script of the workflow; a new script has to be put in this list (and so in both documents)
$steps = ['audit.php', 'detect.php', 'scan_code.php', 'upgrade_notes.php', 'lint.php', 'scan_logs.php', 'check_libs.php', 'load_classes.php',
    'run_tools.php', 'compare_framework.php', 'validate_notes.php', 'render.php', 'sarif.php', 'history.php', 'update.sh', 'setup.sh'];
$helpers = ['lib.php', 'rules.php', 'rules_en.php', 'rules_evidence.php', 'null_params.php', 'library_notes.php', 'redact.php'];
foreach (array_diff(array_map('basename', glob("$root/scripts/*.{php,sh}", GLOB_BRACE) ?: []), $steps, $helpers) as $script) {
    $problems[] = "scripts/$script is not in tests/check_agents_sync.php: add it to \$steps (and to SKILL.md and AGENTS.md) or to \$helpers";
}
foreach ($steps as $script) {
    if (!is_file("$root/scripts/$script")) {
        $problems[] = "scripts/$script listed in the check does not exist";
    }
    $both("the script $script", $script);
}

// 3. the terms that make up the standard
foreach (['wajib|deprecated|perilaku|info', 'read-only', 'append-only', 'carried_from', 'evidence', 'proof', 'guard_state', 'in_scan', 'coverage',
    'manual_review', 'G<minor>', 'UPGRADING', '--php=docker', 'latest', 'validate_notes.php', 'notes.json', 'overview.json', 'redact'] as $term) {
    $both("the term", $term);
}

// 4. the two READMEs describe the same thing: same sections, and both explain latest vs a specific target
$sections = fn (string $f): int => preg_match_all('/^## /m', (string) file_get_contents("$root/$f"));
if ($sections('README.md') !== $sections('README.id.md')) {
    $problems[] = 'README.md has ' . $sections('README.md') . ' sections, README.id.md has ' . $sections('README.id.md');
}
foreach (['README.md', 'README.id.md'] as $f) {
    $t = (string) file_get_contents("$root/$f");
    foreach (['--target=latest', '--target=8.3', '--php=docker', 'AGENTS.md', 'upgrade_notes.php'] as $needle) {
        if (!str_contains($t, $needle)) {
            $problems[] = "$f does not mention $needle";
        }
    }
}

// 5. one version: plugin.json = newest CHANGELOG section
$version = json_decode((string) file_get_contents("$root/.claude-plugin/plugin.json"), true)['version'] ?? '';
preg_match('/^## (\d+\.\d+\.\d+)/m', (string) file_get_contents("$root/CHANGELOG.md"), $c);
if ($version === '' || ($c[1] ?? '') !== $version) {
    $problems[] = "plugin.json says $version but the newest CHANGELOG section is " . ($c[1] ?? 'missing');
}

foreach ($problems as $p) {
    fwrite(STDERR, "  $p\n");
}
exit($problems === [] ? 0 : 1);
