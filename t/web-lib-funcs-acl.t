#!/usr/bin/perl
# Unit tests for ACL helpers in web-lib-funcs.pl.

use strict;
use warnings;
use Test::More;
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);

my $script = File::Spec->rel2abs(
	File::Spec->catfile(dirname(__FILE__), '..', 'web-lib-funcs.pl'));
require $script;
require(dirname($script).'/t/test-lib.pl');

subtest 'module defaults are evaluated separately for each user' => sub {
	our ($config_directory, @root_directories, $no_miniserv_userdb);
	local $config_directory = tempdir(CLEANUP => 1);
	local @root_directories = ($config_directory);
	local $no_miniserv_userdb = 1;
	mkdir("$config_directory/example") or die $!;
	write_text("$config_directory/example/defaultacl", "admin=1\n");
	write_text("$config_directory/example/negativeacl", "admin=0\n");
	write_text("$config_directory/limited.acl", "negative=1\n");
	write_text("$config_directory/staff.acl", "rpc=0\n");

	my %admin = get_module_acl('admin', 'example');
	is($admin{'admin'}, 1, 'administrator starts with module defaults');
	my %limited = get_module_acl('limited', 'example');
	is($limited{'admin'}, 0, 'restricted user gets restricted defaults');
	%admin = get_module_acl('admin', 'example');
	is($admin{'admin'}, 1, 'administrator without a global ACL keeps access');
	my %staff = get_module_acl('staff', 'example');
	is($staff{'admin'}, 1, 'a global ACL without negative keeps module defaults');
};

subtest 'physical restore is enabled when supported' => sub {
	no warnings 'redefine';
	my $calls = 0;
	local *main::backquote_command = sub {
		$calls++;
		return "setfacl 2.4.0 -- set file access control lists\n".
		       "Usage: setfacl [-bkndRLP] { -m|-M|-x|-X ... } file ...\n".
		       "       setfacl [-P] --restore=file\n".
		       "  -P, --physical          physical walk, do not follow symbolic links\n".
		       "      --restore=file      restore ACLs (inverse of `getfacl -R')\n";
		};

	is(main::get_setfacl_restore_command('/usr/bin/setfacl'),
	   '/usr/bin/setfacl -P --restore=-',
	   'uses physical restore with setfacl 2.4.0 and later');
	is(main::get_setfacl_restore_command('/usr/bin/setfacl'),
	   '/usr/bin/setfacl -P --restore=-',
	   'keeps using physical restore on later calls');
	is($calls, 1, 'caches the capability check');
};

subtest 'older setfacl remains supported' => sub {
	no warnings 'redefine';
	local *main::backquote_command = sub {
		return "setfacl 2.3.2 -- set file access control lists\n".
		       "Usage: setfacl [-bkndRLP] { -m|-M|-x|-X ... } file ...\n".
		       "  -P, --physical          physical walk, do not follow symbolic links\n".
		       "      --restore=file      restore ACLs (inverse of `getfacl -R')\n";
		};

	is(main::get_setfacl_restore_command('/usr/local/bin/setfacl'),
	   '/usr/local/bin/setfacl --restore=-',
	   'does not pass incompatible -P option to older versions');
};

done_testing();
