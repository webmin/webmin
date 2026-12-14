#!/usr/local/bin/perl
# freeze_zone.cgi
# Apply changes to one zone only using the ndc command
use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
our (%access, %text, %in);

require './bind8-lib.pl';    ## no critic
&ReadParse();
$access{'ro'} && &error($text{'restart_ecannot'});
$access{'apply'} || &error($text{'restart_ecannot'});
my $zone = &get_zone_name_or_error($in{'zone'}, $in{'view'});
my ($dom, $out, $ok);
if ($zone->{'view'}) {
	# Reload a zone in a view
	$dom = $zone->{'name'};
	&can_edit_zone($zone) || &error($text{'restart_ecannot'});
	($out, $ok) = &try_cmd("freeze ".quotemeta($dom)." IN ".quotemeta($zone->{'view'}));
	}
else {
	# Just reload one top-level zone
	$dom = $zone->{'name'};
	&can_edit_zone($zone) || &error($text{'restart_ecannot'});
	($out, $ok) = &try_cmd("freeze ".quotemeta($dom)." 2>&1 </dev/null");
	}
if (!$ok || $out =~ /failed|not found|error/i) {
	&error(&text('restart_endc', "<tt>".&html_escape($out)."</tt>"));
	}
&webmin_log("freeze", $dom);
&redirect(&redirect_url($zone->{'type'}, $in{'zone'}, $in{'view'}));

