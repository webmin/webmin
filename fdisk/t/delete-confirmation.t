#!/usr/bin/perl
# Render the real partition confirmation form with a fictional disk.
use strict;
use warnings;
use Test::More;
use FindBin;

require "$FindBin::Bin/../../web-lib-funcs.pl";
require "$FindBin::Bin/../../ui-lib.pl";
local $INC{'./fdisk-lib.pl'} = 1;
sub list_disks_partitions {
	return { device => '/dev/test', parts => [ { device => '/dev/test1' } ] };
}
sub can_edit_disk { 1 }
sub mount::device_name { 'Test partition' }
sub theme_ui_print_header { }
sub theme_ui_print_footer { }

our %text = (delete_ok => 'Delete Now', delete_rusure => 'Delete $1?');
local $ENV{'REQUEST_METHOD'} = 'GET';
local $ENV{'QUERY_STRING'} = 'disk=0&part=0&delete=Delete';
my $html;
{
	local *STDOUT;
	open(STDOUT, '>', \$html) or die $!;
	do "$FindBin::Bin/../save_part.cgi";
	die $@ if $@;
}
my ($button) = $html =~ /(<input\b[^>]*\btype=['"]submit['"][^>]*>)/i;
like($button, qr/\bname=['"]confirm['"]/, 'Delete submits the confirm field');
like($button, qr/\bvalue=['"]Delete Now['"]/, 'Delete shows the translated label');
done_testing();
