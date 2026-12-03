#!/usr/bin/perl
# Check the program and library search paths when Webmin starts and saves
# its settings.
use strict;
use warnings;
no warnings qw(once redefine);
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/..";
use WebminCore;

our %gconfig;
my $root = "$FindBin::Bin/..";
my $tmp = tempdir(CLEANUP => 1);
local @ENV{qw(WEBMIN_CONFIG WEBMIN_VAR FOREIGN_MODULE_NAME FOREIGN_ROOT_DIRECTORY)} =
	($tmp, $tmp, 'webmin', $root);
local $ENV{'MINISERV_CONFIG'} = "$tmp/miniserv.conf";
local $ENV{'PATH'} = 'bin:/usr/bin:.:/bin';
open(my $cfg, '>', "$tmp/config") or die $!;
print {$cfg} "os_type=linux\npath=:/opt/My Tools:.:bin:/bin\n",
	     "ld_env=TEST_LIBRARY_PATH\nld_path=:/opt/lib:lib\n";
close($cfg) or die $!;
init_config();
is($gconfig{'path'}, '/opt/My Tools:/bin', 'reads absolute configured directories');
is($ENV{'PATH'}, '/opt/My Tools:/bin:/usr/bin', 'merges absolute system directories in order');
is($ENV{'TEST_LIBRARY_PATH'}, '/opt/lib', 'reads absolute library directories');

# Post the textarea through the real save handler, without restarting MiniServ.
local $INC{'./webmin-lib.pl'} = 1;
local *show_restart_page = sub { };
local *webmin_log = sub { };
local $ENV{'REQUEST_METHOD'} = 'POST';
my $form = 'itype=linux&path=%0D%0A%2Fbin%0D%0A.%0D%0Abin%0D%0A%2Fusr%2Fbin'.
	   '&ld_path=%0D%0A%2Flib%0D%0Alib';
local $ENV{'CONTENT_LENGTH'} = length($form);
local *STDIN;
open(STDIN, '<', \$form) or die $!;
do "$root/webmin/change_os.cgi";
die $@ if $@;
my %saved;
read_file("$tmp/config", \%saved);
is($saved{'path'}, '/bin:/usr/bin', 'blank lines and relative entries are omitted on save');
is($saved{'ld_path'}, '/lib', 'library directories are saved the same way');
local $ENV{'PATH'} = '/opt/system';
delete $main::read_file_cache{"$tmp/config"};
init_config();
is($gconfig{'path'}, $saved{'path'}, 'next request reads the saved search path');
is($ENV{'PATH'}, '/bin:/usr/bin', 'system directories stay out when disabled');

# Reopen the settings form without querying the host operating system.
{
local *detect_operating_system = sub { };
local *list_operating_systems = sub { };
local *ui_print_header = sub { };
local *ui_print_footer = sub { };
my $html;
local *STDOUT;
open(STDOUT, '>', \$html) or die $!;
do "$root/webmin/edit_os.cgi";
die $@ if $@;
my ($value) = $html =~ m{<textarea\b[^>]*\bname="path"[^>]*>(.*?)</textarea>}s;
is($value, "/bin\n/usr/bin", 'reopened form shows one directory per line');
}

done_testing();
