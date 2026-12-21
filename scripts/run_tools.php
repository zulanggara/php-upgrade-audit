<?php
/**
 * Run PHPCompatibility (phpcs) and Rector --dry-run on a repo. Read-only:
 * config and cache go to the output folder, never into the repo. Rector never runs without --dry-run.
 *
 * Usage: php run_tools.php <repo> --out=<dir> [--cache=<dir>] [--target=8.5.12] [--only=phpcompat|rector] [--exclude=a,b]
 */
declare(strict_types=1);

ini_set('display_errors', 'stderr');
require __DIR__ . '/lib.php';

handleHelp($argv, <<<'HELP'
Run PHPCompatibility (phpcs) and Rector --dry-run on a repo. Config and caches go to --out, never into the
repo; Rector never runs without --dry-run. Normally called by audit.php.

Usage: php scripts/run_tools.php <repo> --out=<dir> [--cache=<dir>] [--target=8.5.12] [--only=phpcompat|rector]
                                 [--exclude=a,b] [--memory=2G]

  --out     Folder for phpcompat.json, rector.json and the generated Rector config.
  --only    Run one tool only.
  --memory  memory_limit for both tools (default 2G). Raise it when Rector stops with "Allowed memory size".
HELP);

$repo = $argv[1] ?? '';
$outDir = opt($argv, 'out');
if ($repo === '' || !is_dir($repo) || $outDir === null) {
    usageError($repo === '' || !is_dir($repo) ? 'no repo folder given.' : '--out=<dir> is required.', 'scripts/run_tools.php');
}
if (toolsVendor() === null) {
    fwrite(STDERR, "Error: " . SETUP_HINT . "\n");
    exit(EXIT_ENV);
}
$repo = rtrim(realpath($repo), '/');
@mkdir($outDir, 0700, true);
$outDir = realpath($outDir);
$target = targetFrom($argv);
$minor = targetMinor($target);
$only = opt($argv, 'only');
$excludes = excludesFrom($argv);
$memory = opt($argv, 'memory', '2G');
$bin = realpath(__DIR__ . '/../tools/vendor/bin');

if ($only === null || $only === 'phpcompat') {
    // Absolute patterns relative to the repo, so a repo whose own path contains "/vendor/" is still scanned.
    $ignore = implode(',', array_map(fn ($e) => "$repo/$e/*", $excludes));
    // Register the standards explicitly: the Composer plugin that normally does it is skipped when Composer
    // runs as root or with plugins disabled, and phpcs would then report "PHPCompatibility is not installed".
    $standards = implode(',', array_filter([toolsVendor() . '/phpcompatibility/php-compatibility', toolsVendor() . '/phpcsstandards/phpcsutils'], 'is_dir'));
    $cmd = [PHP_BINARY, '-d', 'memory_limit=' . $memory, "$bin/phpcs", '--runtime-set', 'installed_paths', $standards,
        '--standard=PHPCompatibility', '--runtime-set', 'testVersion', $minor,
        '--extensions=' . implode(',', PHP_EXTS), "--ignore=$ignore", '--report=json', '-q', '--no-cache', '--parallel=8', $repo];
    [$code, $stdout, $stderr] = run($cmd, $outDir);
    $raw = json_decode($stdout, true);
    $messages = [];
    foreach ($raw['files'] ?? [] as $path => $f) {
        foreach ($f['messages'] as $msg) {
            $messages[] = [
                'file' => substr($path, strlen($repo) + 1),
                'line' => $msg['line'],
                'type' => $msg['type'],
                'source' => preg_replace('/^PHPCompatibility\./', '', $msg['source']),
                'message' => $msg['message'],
            ];
        }
    }
    writeJson("$outDir/phpcompat.json", [
        'tool' => 'phpcompat',
        'testVersion' => $minor,
        'note' => version_compare($minor, RULES_COVER, '>') ? "PHPCompatibility only knows the changes of the PHP versions in its release; for PHP $minor check the generated UPGRADING rules and the runtime proof as well." : null,
        'ok' => is_array($raw),
        'stderr' => $raw === null ? substr($stderr . $stdout, 0, 2000) : null,
        'totals' => $raw['totals'] ?? null,
        'peak_memory_mb' => peakChildMemoryMb(),
        'messages' => $messages,
    ]);
}

if ($only === null || $only === 'rector') {
    $constant = 'UP_TO_PHP_' . str_replace('.', '', $minor);
    // A target newer than the installed Rector knows: use its newest set and say so (setup.sh installs the newest Rector).
    $levelFile = toolsVendor() . '/rector/rector/src/Set/ValueObject/LevelSetList.php';
    $available = is_file($levelFile) && preg_match_all('/const (UP_TO_PHP_\d+)\b/', (string) file_get_contents($levelFile), $lv) ? array_unique($lv[1]) : [];
    $rectorNote = null;
    if ($available !== [] && !in_array($constant, $available, true)) {
        $num = fn (string $c): int => (int) substr($c, 10);
        usort($available, fn ($a, $b) => $num($a) <=> $num($b));
        $below = array_values(array_filter($available, fn ($c) => $num($c) <= $num($constant)));
        $chosen = $below === [] ? $available[0] : end($below);
        $rectorNote = "The installed Rector has no set for PHP $minor; it ran $chosen. Re-run scripts/setup.sh to get a newer Rector.";
        $constant = $chosen;
    }
    $skip = var_export(array_map(fn ($e) => "$repo/$e/*", $excludes), true);
    $repoLit = var_export($repo, true);
    $cacheLit = var_export(opt($argv, 'cache', $outDir . '/rector-cache'), true);
    $config = <<<PHP
    <?php
    use Rector\\Config\\RectorConfig;
    use Rector\\Set\\ValueObject\\LevelSetList;

    return RectorConfig::configure()
        ->withPaths([$repoLit])
        ->withSkip($skip)
        ->withSets([LevelSetList::$constant])
        ->withCache($cacheLit);
    PHP;
    file_put_contents("$outDir/rector-audit.php", $config);
    $cmd = [PHP_BINARY, '-d', 'memory_limit=' . $memory, "$bin/rector", 'process', '--dry-run', '--config=' . "$outDir/rector-audit.php",
        '--output-format=json', '--no-progress-bar'];
    [$code, $stdout, $stderr] = run($cmd, $outDir);
    $raw = json_decode(substr($stdout, (int) strpos($stdout, '{')), true);
    $byRule = [];
    $files = [];
    foreach ($raw['file_diffs'] ?? [] as $d) {
        $rel = str_starts_with($d['file'], $repo . '/') ? substr($d['file'], strlen($repo) + 1) : $d['file'];
        $rules = array_map(fn ($r) => substr($r, (int) strrpos($r, '\\') + 1), $d['applied_rectors'] ?? []);
        $files[] = ['file' => $rel, 'rules' => $rules];
        foreach ($rules as $r) {
            $byRule[$r] = ($byRule[$r] ?? 0) + 1;
        }
    }
    arsort($byRule);
    writeJson("$outDir/rector.json", [
        'tool' => 'rector',
        'set' => $constant,
        'note' => $rectorNote,
        'ok' => is_array($raw),
        'stderr' => $raw === null ? substr($stderr . $stdout, 0, 2000) : null,
        'hint' => $raw === null && str_contains($stderr . $stdout, 'Allowed memory size') ? "Rector ran out of memory ($memory). Re-run audit.php with --memory=4G (or more), or --skip=rector." : null,
        'changed_files' => $raw['totals']['changed_files'] ?? count($files),
        'peak_memory_mb' => peakChildMemoryMb(),
        'errors' => array_map(fn ($e) => ['file' => isset($e['file']) ? str_replace($repo . '/', '', $e['file']) : null, 'message' => $e['message'] ?? ''], $raw['errors'] ?? []),
        'by_rule' => $byRule,
        'files' => $files,
    ]);
}

/** Peak resident memory of the tool processes run so far (audit.php runs one tool per call), in MB. */
function peakChildMemoryMb(): ?int
{
    $kb = getrusage(1)['ru_maxrss'] ?? null; // RUSAGE_CHILDREN; kilobytes on Linux, bytes on macOS
    return $kb === null ? null : (int) round(PHP_OS_FAMILY === 'Darwin' ? $kb / 1048576 : $kb / 1024);
}

/** Run a process with the output folder as cwd; returns [exit code, stdout, stderr]. */
function run(array $cmd, string $cwd): array
{
    $proc = proc_open($cmd, [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes, $cwd);
    $stdout = stream_get_contents($pipes[1]);
    $stderr = stream_get_contents($pipes[2]);
    fclose($pipes[1]);
    fclose($pipes[2]);
    return [proc_close($proc), (string) $stdout, (string) $stderr];
}
