#!/usr/local/bin/perl
# Change the Certbot renewal timer independently of module renewal schedules.

use strict;
use warnings;
require './acme-lib.pl';
our (%in, %text);

&ReadParse();
&error_setup($text{'timer_error'});
&error($text{'err_denied'}) unless (($ENV{'REQUEST_METHOD'} // '') eq 'POST');
my %access = &acme_access();
my $name = $in{'timer'} // '';
my ($timer) = grep { $_->{'name'} eq $name } &acme_certbot_timers(\%access);
my %boot = (0 => 'disable', 1 => 'enable');
my $action = $in{'action'} || $boot{$in{"boot_$name"} // ''};
my $run = $timer && $action && $timer->{'actions'}->{$action};
&error($text{'err_denied'}) unless ($run);
my ($ok) = $run->($name);
&error(&text('err_timer', &html_escape($name))) unless ($ok);
&webmin_log("timer_$action", "timer", $name);
&redirect("index.cgi");
