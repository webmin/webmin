#!/usr/bin/perl
# Check that the LDAP root password file is never readable by other users.

use strict;
use warnings;
use Test::More;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);

# Record the permissions of the new file as it takes the place of the old.
my ($watched, $rename_mode);
BEGIN {
	*CORE::GLOBAL::rename = sub {
		$rename_mode = (stat($_[0]))[2] & 07777
			if (defined($watched) && $_[1] eq $watched);
		return CORE::rename($_[0], $_[1]);
		};
}

my $root = File::Spec->rel2abs(File::Spec->catdir(dirname(__FILE__), '..'));
require "$root/web-lib-funcs.pl";

# Load the real LDAP client library without a Webmin installation.
no warnings qw(redefine once);
local $INC{'WebminCore.pm'} = 1;
local %main::gconfig = ();
local *main::init_config = sub { };
local *main::get_module_acl = sub { return (); };
local *main::is_readonly_mode = sub { return 0; };
local *main::has_command = sub { return undef; };
local *main::is_selinux_enabled = sub { return 0; };
local *main::error = sub { die join(' ', @_)."\n"; };
do "$root/ldap-client/ldap-client-lib.pl";
die $@ if ($@);

# save(file): save a password as save_server.cgi does, and return the
# permissions the file had when it replaced the old one.
sub save
{
my ($file) = @_;
local $main::config{'secret'} = $file;
($watched, $rename_mode) = ($file);
main::save_rootbinddn_secret('fixture-password');
return $rename_mode;
}

my $dir = abs_path(tempdir(CLEANUP => 1));
my $mask = umask(0022);
is(save("$dir/new.secret"), 0600, 'new password file is private when written');
is(umask(), 0022, 'umask is put back after the save');

SKIP: {
	# Only root can take ownership, which the save does before writing.
	skip 'needs root', 1 if ($> != 0);
	open(my $fh, '>', "$dir/old.secret") or die $!;
	close($fh) or die $!;
	chmod(0644, "$dir/old.secret") or die $!;
	is(save("$dir/old.secret"), 0600,
	   'readable password file is made private before it is written');
	}
umask($mask);

done_testing();
