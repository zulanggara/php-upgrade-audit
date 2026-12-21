<?php
/**
 * Rules for PHP versions newer than the hand-written catalogue (rules.php), generated from php-src UPGRADING.
 *
 * Every PHP release documents its backward incompatible changes, deprecations and removals in the UPGRADING file of
 * its php-src branch. For each minor after RULES_COVER up to the target this reads that file, takes the bullets of
 * the sections that matter and turns the symbols named in them (functions, methods, constants, class constants,
 * INI directives, removed extensions) into scanner rules. They are low confidence and marked "gap": the point is
 * that nothing is silently skipped, not that every bullet is understood. Bullets that name no symbol are returned
 * as a manual review list. php -l and class loading on the target PHP do not depend on any of this.
 *
 * Usage (inspection): php upgrade_notes.php --target=8.6.1 [--offline] > notes.json
 * PHP_UPGRADE_AUDIT_UPGRADING_URL replaces the php-src URL ({branch} is PHP-8.6 or master), e.g. for tests.
 */
declare(strict_types=1);

require_once __DIR__ . '/lib.php';

const UPGRADING_URL = 'https://raw.githubusercontent.com/php/php-src/{branch}/UPGRADING';
const UPGRADING_PAGE = 'https://github.com/php/php-src/blob/{branch}/UPGRADING';
const UPGRADING_MAX_MANUAL = 300;
/** Words that look like function calls in prose but are language constructs or placeholders. */
const UPGRADING_STOPWORDS = ['isset', 'empty', 'unset', 'list', 'array', 'exit', 'die', 'echo', 'print', 'eval', 'include', 'require',
    'declare', 'function', 'fn', 'match', 'new', 'static', 'self', 'parent', 'callable', 'foo', 'bar', 'baz'];

if (PHP_SAPI === 'cli' && realpath($_SERVER['SCRIPT_FILENAME'] ?? '') === __FILE__) {
    handleHelp($argv, <<<'HELP'
Rules generated from php-src UPGRADING for PHP versions newer than the hand-written catalogue.

Usage: php scripts/upgrade_notes.php --target=<version> [--offline] > notes.json

  --target   PHP version you move to. Only the minors after the catalogue (rules.php) are read.
  --offline  Use the cache in tools/.upgrading only; no request is made.
HELP);
    printJson(gapRules(targetFrom($argv), opt($argv, 'offline') !== null));
}

/**
 * @return array{rules: array, manual: array, sources: array, minors: array, errors: array}
 */
function gapRules(string $target, bool $offline = false): array
{
    $targetMinor = targetMinor($target);
    $result = ['rules' => [], 'manual' => [], 'sources' => [], 'minors' => [], 'errors' => []];
    if (version_compare($targetMinor, RULES_COVER, '<=')) {
        return $result;
    }
    $missing = [];
    $stopMajor = null;
    foreach (gapMinorsToRead($targetMinor) as [$minor, $mayBeMissing]) {
        // Minors of a major are consecutive: after the first one that does not exist, the rest of that major is skipped.
        if ($stopMajor !== null && explode('.', $minor)[0] === $stopMajor) {
            continue;
        }
        $src = fetchUpgrading("PHP-$minor", $offline);
        if ($src['text'] === null) {
            $missing[$minor] = [$mayBeMissing, $src];
            if ($mayBeMissing) {
                $stopMajor = explode('.', $minor)[0];
            }
            continue;
        }
        addUpgrading($result, $minor, $src);
    }
    // A minor without a release branch yet (the target may be in development): php-src master holds its notes. The
    // file names its own version in the first line, and that version is what the rules are labelled with: master is
    // PHP 8.7 today, not 9.0, and calling it 9.0 would hide the changes of 8.7.
    $masterMinor = null;
    if ($missing !== []) {
        $master = fetchUpgrading('master', $offline);
        $masterMinor = $master['text'] !== null && preg_match('/^PHP (\d+\.\d+) UPGRADE NOTES/m', $master['text'], $m) ? $m[1] : null;
        if ($masterMinor !== null && version_compare($masterMinor, RULES_COVER, '>') && version_compare($masterMinor, $targetMinor, '<=') && !in_array($masterMinor, $result['minors'], true)) {
            addUpgrading($result, $masterMinor, ['from' => ($master['from'] ?? '') . ', master (in development)'] + $master);
            unset($missing[$masterMinor]);
        }
    }
    foreach ($missing as $minor => [$mayBeMissing, $src]) {
        if (!$mayBeMissing) {
            $why = $src['error'] . ($masterMinor !== null && $masterMinor !== $minor ? " (php-src master is PHP $masterMinor)" : '');
            $result['errors'][] = "PHP $minor: $why";
            $result['sources'][] = ['minor' => $minor, 'url' => $src['url'], 'ok' => false, 'error' => $why];
        }
    }
    usort($result['sources'], fn ($x, $y) => version_compare($x['minor'], $y['minor']));
    return $result;
}

/** Rules and manual review items of one UPGRADING file, added to $result. */
function addUpgrading(array &$result, string $minor, array $src): void
{
    $bullets = parseUpgrading($src['text']);
    $made = 0;
    $manual = 0;
    $n = 0;
    foreach ($bullets as $b) {
        $rules = rulesFromBullet($b, $minor, ++$n, $src['url']);
        if ($rules === []) {
            if (in_array($b['cat'], ['bc', 'dep', 'removed'], true)) {
                $manual++;
                if (count($result['manual']) < UPGRADING_MAX_MANUAL) {
                    $result['manual'][] = ['minor' => $minor, 'section' => $b['title'], 'ext' => $b['ext'], 'text' => cut($b['text'], 420), 'url' => $src['url']];
                }
            }
            continue;
        }
        $made += count($rules);
        array_push($result['rules'], ...$rules);
    }
    $result['minors'][] = $minor;
    $result['sources'][] = ['minor' => $minor, 'url' => $src['url'], 'ok' => true, 'from' => $src['from'], 'bullets' => count($bullets), 'rules' => $made, 'manual_review' => $manual];
}

/**
 * Minors to read, as [minor, may be missing]. Inside the major of RULES_COVER the list is exact. Across a major
 * (8.5 -> 9.1) the minors that follow RULES_COVER and the minors of the new major are probed until one is missing.
 *
 * @return list<array{0: string, 1: bool}>
 */
function gapMinorsToRead(string $targetMinor): array
{
    [$coverMajor, $coverMinor] = array_map('intval', explode('.', RULES_COVER));
    [$targetMajor, $targetNumber] = array_map('intval', explode('.', $targetMinor));
    $out = [];
    if ($targetMajor === $coverMajor) {
        for ($m = $coverMinor + 1; $m <= $targetNumber; $m++) {
            $out[] = ["$coverMajor.$m", false];
        }
        return $out;
    }
    for ($m = $coverMinor + 1; $m <= $coverMinor + 15; $m++) {
        $out[] = ["$coverMajor.$m", true];
    }
    for ($major = $coverMajor + 1; $major <= $targetMajor; $major++) {
        $last = $major === $targetMajor ? $targetNumber : 15;
        for ($m = 0; $m <= $last; $m++) {
            $out[] = ["$major.$m", $major !== $targetMajor || $m !== $targetNumber];
        }
    }
    return $out;
}

/**
 * UPGRADING of one php-src branch ("PHP-8.6" or "master"). Cached for a day in tools/.upgrading (the cache is used
 * however old when $offline).
 *
 * @return array{text: ?string, url: string, from: ?string, error: ?string}
 */
function fetchUpgrading(string $branch, bool $offline): array
{
    $custom = getenv('PHP_UPGRADE_AUDIT_UPGRADING_URL') ?: null;
    $cacheDir = dirname(__DIR__) . '/tools/.upgrading';
    $page = str_replace('{branch}', $branch, UPGRADING_PAGE);
    $cacheFile = "$cacheDir/$branch.txt";
    if ($custom === null && is_file($cacheFile) && ($offline || filemtime($cacheFile) > time() - 86400)) {
        $text = (string) file_get_contents($cacheFile);
        if ($text !== '') {
            return ['text' => $text, 'url' => $page, 'from' => 'cache', 'error' => null];
        }
    }
    if ($offline) {
        return ['text' => null, 'url' => $page, 'from' => null, 'error' => 'offline and not in the cache (tools/.upgrading)'];
    }
    $ctx = stream_context_create(['http' => ['timeout' => 12, 'user_agent' => 'php-upgrade-audit']]);
    $text = @file_get_contents(str_replace('{branch}', $branch, $custom ?? UPGRADING_URL), false, $ctx);
    if (is_string($text) && str_contains($text, 'UPGRADE NOTES')) {
        if ($custom === null && (is_dir($cacheDir) || @mkdir($cacheDir, 0755, true)) && is_writable($cacheDir)) {
            @file_put_contents($cacheFile, $text);
        }
        return ['text' => $text, 'url' => $page, 'from' => $custom === null ? 'network' : 'override', 'error' => null];
    }
    return ['text' => null, 'url' => $page, 'from' => null, 'error' => 'php-src has no UPGRADING for this branch yet, or php-src could not be reached'];
}

/**
 * Bullets of the sections that matter. A section is "N. Title" between two lines of "=", the extension is a
 * "- Name:" line and a bullet starts with "  . " (continuation lines are indented further).
 *
 * @return list<array{cat: string, title: string, ext: string, text: string}>
 */
function parseUpgrading(string $text): array
{
    $lines = preg_split('/\R/', $text) ?: [];
    $cat = null;
    $title = '';
    $ext = '';
    $cur = null;
    $out = [];
    $flush = function () use (&$cur, &$out, &$cat, &$title, &$ext): void {
        if ($cur !== null && $cat !== null && trim($cur) !== '') {
            $out[] = ['cat' => $cat, 'title' => $title, 'ext' => $ext, 'text' => trim(preg_replace('/\s+/', ' ', $cur))];
        }
        $cur = null;
    };
    for ($i = 0, $n = count($lines); $i < $n; $i++) {
        $line = $lines[$i];
        if (preg_match('/^={10,}\s*$/', $line) && isset($lines[$i + 2]) && preg_match('/^\d+\.\s+(.+?)\s*$/', $lines[$i + 1], $m) && preg_match('/^={10,}\s*$/', $lines[$i + 2])) {
            $flush();
            $title = $m[1];
            $cat = upgradingCategory($title);
            $ext = '';
            $i += 2;
            continue;
        }
        if ($cat === null) {
            continue;
        }
        if (preg_match('/^- (.+?):\s*$/', $line, $m)) {
            $flush();
            $ext = $m[1];
        } elseif (preg_match('/^  [.\-*] (.*)$/', $line, $m)) {
            $flush();
            $cur = $m[1];
        } elseif ($cur !== null && preg_match('/^\s{3,}\S/', $line)) {
            $cur .= ' ' . trim($line);
        } else {
            $flush();
            // A removed-extension list is often "- ext/foo" or a plain line without a bullet marker.
            if ($cat === 'removed' && preg_match('/^- (?!.*:\s*$)(.+)$/', $line, $m)) {
                $cur = $m[1];
                $flush();
            }
        }
    }
    $flush();
    return $out;
}

function upgradingCategory(string $title): ?string
{
    return match (true) {
        (bool) preg_match('/backward incompatible/i', $title) => 'bc',
        (bool) preg_match('/deprecat/i', $title) => 'dep',
        (bool) preg_match('/removed/i', $title) => 'removed',
        (bool) preg_match('/changed functions/i', $title) => 'changed',
        (bool) preg_match('/ini file/i', $title) => 'ini',
        default => null,
    };
}

/**
 * Scanner rules for the symbols a bullet names (none when it names no symbol).
 *
 * @return list<array>
 */
function rulesFromBullet(array $b, string $minor, int $n, string $url): array
{
    $text = $b['text'];
    $sym = bulletSymbols(subjectText($text), $b['cat'], $text);
    if ($sym['func'] === [] && $sym['method'] === [] && $sym['const'] === [] && $sym['class_const'] === [] && $sym['ini'] === [] && $sym['ext'] === []) {
        return [];
    }
    // A bullet about one way of using something ("Passing a 3rd argument to define()", "Using \"_\" as a constant name")
    // is not a finding for every call of that function: it goes to the manual review list instead of a rule.
    $whole = !preg_match('/^(Passing|Calling|Using|Providing|Returning|Implementing|Defining|Declaring|Accessing|Creating|Extending|It is (now )?deprecated)\b/i', $text);
    if (!$whole && in_array($b['cat'], ['bc', 'dep'], true)) {
        return [];
    }
    $gone = $whole && (bool) preg_match('/\b(has|have|was|were|is|are)( now| been)? removed\b|\bno longer (exists?|available|defined)\b/i', $text);
    $sev = match ($b['cat']) {
        'removed' => 'wajib',
        'dep' => preg_match('/deprecat/i', $text) ? 'deprecated' : 'info',
        'ini' => 'perilaku',
        'bc' => $gone ? 'wajib' : 'info',
        default => 'info',
    };
    $label = "PHP $minor UPGRADING" . ($b['ext'] !== '' ? " ({$b['ext']})" : '');
    $summary = cut($text, 150);
    $base = [
        'sev' => $sev, 'ver' => $minor, 'conf' => 'rendah', 'gap' => true,
        'title' => "$label: $summary",
        'fix' => 'Butir ini diambil otomatis dari UPGRADING php-src dan belum diperiksa manual. Baca butirnya, cocokkan dengan kode yang ditandai, dan buktikan di PHP ' . $minor . ' sebelum menyimpulkan.',
        'en' => ["$label: $summary", 'This item was taken automatically from php-src UPGRADING and has not been reviewed by hand. Read it, compare it with the flagged code, and prove it on PHP ' . $minor . ' before concluding.'],
        'ref' => $url,
        'evidence' => [['kind' => 'php-src', 'title' => "PHP $minor UPGRADING: {$b['title']}" . ($b['ext'] !== '' ? " / {$b['ext']}" : ''), 'url' => $url, 'quote' => cut($text, 300)]],
    ];
    $id = fn (string $kind): string => sprintf('G%s-%03d%s', str_replace('.', '', $minor), $n, $kind);
    $rules = [];
    if ($sym['func'] !== []) {
        $rules[] = ['id' => $id('F'), 'kind' => 'func', 'names' => $sym['func']] + $base;
    }
    foreach ($sym['method'] as $class => $names) {
        $rules[] = ['id' => $id('M' . (count($rules) + 1)), 'kind' => 'method', 'names' => $names, 'only_if_mentioned' => $class] + $base;
    }
    if ($sym['const'] !== []) {
        $rules[] = ['id' => $id('C'), 'kind' => 'const', 'names' => $sym['const']] + $base;
    }
    foreach ($sym['class_const'] as $class => $names) {
        $rules[] = ['id' => $id('K' . (count($rules) + 1)), 'kind' => 'class_const', 'class' => $class, 'names' => $names] + $base;
    }
    if ($sym['ini'] !== []) {
        $rules[] = ['id' => $id('I'), 'kind' => 'ini', 'names' => $sym['ini']] + $base;
    }
    if ($sym['ext'] !== []) {
        $rules[] = ['id' => $id('E'), 'kind' => 'func_prefix', 'prefixes' => array_map(fn ($e) => $e . '_', $sym['ext'])] + $base;
    }
    return $rules;
}

/**
 * Symbols named in a bullet.
 *
 * @return array{func: list<string>, method: array<string, list<string>>, const: list<string>, class_const: array<string, list<string>>, ini: list<string>, ext: list<string>}
 */
function bulletSymbols(string $text, string $cat, string $full = ''): array
{
    $out = ['func' => [], 'method' => [], 'const' => [], 'class_const' => [], 'ini' => [], 'ext' => []];
    $full = $full === '' ? $text : $full;
    $rest = $text;
    // Class::method() and Class->method()
    if (preg_match_all('/\b([A-Z][A-Za-z0-9_\\\\]*)(?:::|->)([a-zA-Z_][a-zA-Z0-9_]*)\(\)/', $rest, $m, PREG_SET_ORDER)) {
        foreach ($m as [, $class, $name]) {
            if (!str_starts_with($name, '__')) {
                $out['method'][shortClass($class)][] = strtolower($name);
            }
        }
        $rest = preg_replace('/\b[A-Z][A-Za-z0-9_\\\\]*(?:::|->)[a-zA-Z_][a-zA-Z0-9_]*\(\)/', ' ', $rest);
    }
    $methodSubject = $out['method'] !== [] && preg_match('/^\s*[A-Za-z\\\\]+(?:::|->)\w+\(\)/', $text);
    // Class::CONSTANT
    if (preg_match_all('/\b([A-Z][A-Za-z0-9_\\\\]*)::([A-Z][A-Z0-9_]{2,})\b(?!\()/', $rest, $m, PREG_SET_ORDER)) {
        foreach ($m as [, $class, $name]) {
            $out['class_const'][strtolower(shortClass($class))][] = $name;
        }
        $rest = preg_replace('/\b[A-Z][A-Za-z0-9_\\\\]*::[A-Z][A-Z0-9_]{2,}\b/', ' ', $rest);
    }
    // functions (not in a bullet about a method: "SplFileObject::next() ... prior current() call" names a method)
    if (!$methodSubject && preg_match_all('/(?<![\w>:\\\\$])([a-z][a-z0-9_]{2,})\(\)/', $rest, $m)) {
        foreach ($m[1] as $name) {
            if (!in_array($name, UPGRADING_STOPWORDS, true) && !str_starts_with($name, '__')) {
                $out['func'][] = $name;
            }
        }
    }
    // Constants and INI directives are taken only where the text says something is going away or changing.
    if (in_array($cat, ['dep', 'removed', 'bc', 'ini'], true)) {
        if (preg_match_all('/(?<![\w:$\\\\])([A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+)\b/', $rest, $m)) {
            foreach ($m[1] as $name) {
                if (!preg_match('/^(E_[A-Z]+|PHP_EOL|(INT|UINT|LONG|SIZE|SSIZE|UTF|ISO|HTTPS?|CVE|RFC)_.*)$/', $name)) {
                    $out['const'][] = $name;
                }
            }
        }
        if (preg_match_all('/(?<![\w\/.$\\\\-])([a-z][a-z0-9_]*(?:\.[a-z0-9_]+)+)(?![\w\/(\\\\-])/', $rest, $m)) {
            foreach ($m[1] as $name) {
                if (!preg_match('/\.(php|c|h|md|txt|so|dll|xml|json|ini|inc)$/', $name) && !preg_match('/^(e|i)\.g$/', $name)) {
                    $out['ini'][] = $name;
                }
            }
        }
    }
    if ($cat === 'removed' && preg_match_all('#\bext/([a-z0-9_]+)#', $rest, $m)) {
        $out['ext'] = $m[1];
    }
    foreach (['func', 'const', 'ini', 'ext'] as $k) {
        $out[$k] = array_values(array_unique($out[$k]));
    }
    foreach (['method', 'class_const'] as $k) {
        foreach ($out[$k] as $class => $names) {
            $out[$k][$class] = array_values(array_unique($names));
        }
    }
    return $out;
}

/**
 * The part of a bullet that names what changes, without the URLs and without the replacement it recommends
 * ("Use is_int() instead", "Convert objects with get_object_vars()"): the replacement is not a finding.
 */
function subjectText(string $text): string
{
    $text = preg_replace('#https?://\S+#', ' ', $text);
    $text = preg_replace('/\bRFC:\s*/', ' ', (string) $text);
    $keep = [];
    foreach (preg_split('/(?<=[.;])\s+(?=[A-Z*])/', (string) $text) ?: [] as $sentence) {
        if (preg_match('/^(Please\s+)?(use|prefer|consider|call|see|migrate|replace|convert|switch|instead)\b/i', $sentence)) {
            continue;
        }
        if (preg_match('/^(.*?)\b(use|using|prefer|replace[ds]?\s+(by|with)|convert)\b[^.]*?\binstead\b/i', $sentence, $m)) {
            $sentence = $m[1];
        } elseif (preg_match('/^(.*?)\b(convert|should be replaced|use)\b[^.]*\bbefore\b/i', $sentence, $m)) {
            $sentence = $m[1];
        }
        $keep[] = $sentence;
    }
    return implode(' ', $keep);
}

/** "Dom\Document" -> "Document" */
function shortClass(string $class): string
{
    $p = strrpos($class, '\\');
    return $p === false ? $class : substr($class, $p + 1);
}

/** Text cut at a word boundary. */
function cut(string $text, int $max): string
{
    $text = trim($text);
    if (mb_strlen($text) <= $max) {
        return $text;
    }
    $c = mb_substr($text, 0, $max);
    $sp = mb_strrpos($c, ' ');
    return rtrim($sp !== false && $sp > $max * 0.6 ? mb_substr($c, 0, $sp) : $c, " ,;:.") . '…';
}
