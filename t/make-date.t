#!/usr/bin/perl
# Check that make_date shows each time with the UTC offset in effect at that
# time, so summer times are right in winter and winter times in summer.
use strict;
use warnings;
use Test::More;
use POSIX qw(tzset);
use FindBin;
use Cwd qw(abs_path);

eval "use DateTime; use DateTime::Locale; use DateTime::TimeZone; 1" or
	plan(skip_all => 'DateTime is not installed');
$ENV{'TZ'} = 'Europe/Berlin';
tzset();
my $root = abs_path("$FindBin::Bin/..");
require "$root/web-lib-funcs.pl";

# 12:00 UTC is 13:00 in Berlin in January and 14:00 in July
foreach my $case ([ 1768478400, '13:00', 'winter' ],
		  [ 1784116800, '14:00', 'summer' ]) {
	my ($secs, $want, $name) = @$case;
	is(main::make_date($secs, { 'locale' => 'en-GB',
				    'get' => 'timeshort' }),
	   $want, "$name time uses the offset in effect at that time");
	}

done_testing();
