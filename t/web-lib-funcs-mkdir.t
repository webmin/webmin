#!/usr/bin/perl
use strict;
use warnings;
no warnings 'once';
use Errno qw(EEXIST);
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

require "$FindBin::Bin/../web-lib-funcs.pl";
require "$FindBin::Bin/../mailboxes/boxes-lib.pl";
local $main::readonly_mode_cache = 0;
local $main::null_file = '/dev/null';
my $root = tempdir(CLEANUP => 1);
my $dir = "$root/parent/child";

ok(!main::make_dir($dir, 0700), 'reports a missing parent');
ok(main::make_dir($dir, 0750, 1), 'recursive creation makes the parents');
ok(main::make_dir($dir, 0700), 'an existing directory still succeeds');
is((stat($dir))[2] & 0777, 0750, 'existing permissions are preserved');

# mkdir sees the link itself, but the directory check sees its missing target.
my $link = "$root/link";
symlink('missing', $link) or die $!;
my $made = main::make_dir($link, 0700);
my $err = 0 + $!;
ok(!$made, 'rejects a dangling link');
is($err, EEXIST, 'preserves the mkdir error');

# The mailbox caller must stop if a file occupies its cache directory path.
local $main::user_module_config_directory = $root;
open(my $fh, '>', "$root/maildircache") or die $!;
close($fh) or die $!;
chmod(0600, "$root/maildircache") or die $!;
is(main::get_maildir_cachefile('Maildir'), undef, 'no unusable cache path');
is((stat("$root/maildircache"))[2] & 0777, 0600, 'existing file is untouched');

done_testing();
