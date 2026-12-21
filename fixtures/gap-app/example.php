<?php
// Fixture for the generated (UPGRADING) rules. A line marked FIND must be reported, a line marked ok must not.
$a = gapfx_old($x);                  // FIND deprecated function
$b = gapfx_new($x);                  // ok    the suggested replacement is not a finding
$c = GAPFX_LEGACY_MODE;              // FIND deprecated constant
$d = gapfx_removed();                // FIND removed function
$e = gapfx_sum($x, 3);               // FIND behaviour change (informational)
$f = gapfx_define('A', 1, true);     // ok    a bullet about one way of calling it goes to manual_review, not to a rule
$w = new Widget();
$w->oldMethod();                     // FIND deprecated method
$w->newMethod();                     // ok
$g = gapext_connect();               // FIND removed extension
$h = ini_get('gapfx.strict_mode');   // FIND ini default changed
$i = gapfx_shiny();                  // ok    new function, not a change
$j = strtoupper('x');                // ok
