#!/usr/local/bin/perl
# Return matching lines from ACME client logs as JSON.

use strict;
use warnings;
require './acme-lib.pl';
our (%in);

&ReadParse();
my @files = &accessible_acme_logs();
&print_json(&search_acme_logs($in{'q'} // '', @files));
