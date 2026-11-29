#!/usr/bin/perl
# Exercise temporary writes and locks through real symlinks in a scratch directory.

use strict;
use warnings;
use Test::More;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);

my $script = File::Spec->rel2abs(
	File::Spec->catfile(dirname(__FILE__), '..', 'web-lib-funcs.pl'));
require $script;

# Keep Webmin configuration and external commands out of these filesystem tests.
no warnings qw(redefine once);
local %main::gconfig = ();
local *main::get_module_acl = sub { return (); };
local *main::is_readonly_mode = sub { return 0; };
local *main::translate_filename = sub { return $_[0]; };
local *main::can_lock_file = sub { return 1; };
local *main::get_lock_links_dir = sub { return undef; };
local *main::has_command = sub { return undef; };
local *main::is_selinux_enabled = sub { return 0; };
local *main::error = sub { die join(' ', @_)."\n"; };

foreach my $opener (qw(open_tempfile open_lock_tempfile)) {
	foreach my $kind (qw(self absolute-self chain dangling
			    directory directory-retarget)) {
		subtest "$opener through $kind" => sub {
			my $root = abs_path(tempdir(CLEANUP => 1));
			my $file = "$root/link";
			my $target = $file;
			if ($kind eq 'self' || $kind eq 'absolute-self') {
				# Cyclic links must not trap the opener in repeated resolution.
				symlink($kind eq 'self' ? 'link' : $file, $file)
					or die "symlink: $!";
				}
			else {
				# A valid chain must write and lock its final target.
				$target = "$root/target";
				if ($kind =~ /^directory/) {
					# Only the parent directory is a link, not the file itself.
					mkdir("$root/real") or die "mkdir: $!";
					symlink('real', $file) or die "symlink: $!";
					$file .= '/target';
					$target = "$root/real/target";
					}
				else {
					# Follow two file links, including a missing final target.
					symlink('next', $file) or die "symlink: $!";
					symlink('target', "$root/next") or die "symlink: $!";
					}
				if ($kind ne 'dangling') {
					# Cover replacement as well as creation of a missing target.
					open(my $fh, '>', $target) or die "create: $!";
					print $fh "old\n";
					close($fh) or die "close: $!";
					}
				}

			# A regression should fail promptly instead of hanging the suite.
			my $opened;
			my $completed = eval {
				local $SIG{ALRM} = sub { die "Timed out opening symlink\n"; };
				alarm(3);
				$opened = main->can($opener)->('main::TESTFILE', ">$file", 1);
				alarm(0);
				1;
				};
			my $err = $@;
			alarm(0);
			ok($completed, 'opener returns without looping') or diag($err);
			ok($opened, 'opens a temporary file');
			return if (!$opened);

			# Complete the write and verify real lock creation and removal.
			if ($opener eq 'open_lock_tempfile') {
				ok(-f "$target.lock", 'locks the write target');
				}
			main::print_tempfile('main::TESTFILE', "updated\n");
			if ($kind eq 'directory-retarget') {
				# Closing must still use the directory selected at open time.
				mkdir("$root/other") or die "mkdir: $!";
				unlink("$root/link") or die "unlink: $!";
				symlink('other', "$root/link") or die "symlink: $!";
				}
			my $closed = eval { main::close_tempfile('main::TESTFILE') };
			ok($closed, 'commits the write') or diag($@);
			return if (!$closed);
			open(my $read, '<', $target) or die "read: $!";
			is(<$read>, "updated\n", 'writes the intended target');
			close($read) or die "close: $!";
			ok(!-e "$target.lock", 'leaves no lock file');
			if ($kind eq 'chain' || $kind eq 'dangling') {
				# Following a valid chain must not replace either symlink.
				is(readlink($file), 'next', 'preserves the first link');
				is(readlink("$root/next"), 'target', 'preserves the second link');
				}
			elsif ($kind =~ /^directory/) {
				# Do not replace the directory link or write to its new target.
				is(readlink("$root/link"),
					$kind eq 'directory' ? 'real' : 'other',
					'preserves the directory link');
				ok(!-e "$root/other/target", 'does not write to the new directory')
					if ($kind eq 'directory-retarget');
				}
			};
		}
	}

subtest 'temporary name already in use' => sub {
	my $dir = abs_path(tempdir(CLEANUP => 1));
	my $file = "$dir/config";
	open(my $original, '>', $file) or die $!;
	close($original) or die $!;
	chmod(0644, $file) or die $!;
	plan skip_all => 'requires Unix file permissions'
		unless ((stat($file))[2] & 07777) == 0644;

	# An exclusive open can fail because the temporary name is in use.
	my $tmp = main::open_tempfile($file);
	open(my $existing, '>', $tmp) or die $!;
	close($existing) or die $!;
	chmod(0600, $tmp) or die $!;
	my $opened = main::open_tempfile('main::TESTFILE', ">$file", 1);
	ok(!$opened && $!{EEXIST}, 'a name collision reports the open error');
	is((stat($tmp))[2] & 07777, 0600, 'existing file keeps its permissions');
};

subtest 'permissions of a new file' => sub {
	my $dir = abs_path(tempdir(CLEANUP => 1));
	my $file = "$dir/config";
	open(my $probe, '>', "$dir/probe") or die $!;
	close($probe) or die $!;
	chmod(0640, "$dir/probe") or die $!;
	plan skip_all => 'requires Unix file permissions'
		unless ((stat("$dir/probe"))[2] & 07777) == 0640;

	# With no file to copy permissions from, the umask decides.
	my $mask = umask(0027);
	my $opened = main::open_tempfile('main::TESTFILE', ">$file", 1);
	umask($mask);
	$opened or die $!;
	main::print_tempfile('main::TESTFILE', "new\n");
	main::close_tempfile('main::TESTFILE') or die $!;
	is((stat($file))[2] & 07777, 0640, 'new file follows the umask');

	# Replacing it copies its permissions, whatever the umask is.
	chmod(0600, $file) or die $!;
	main::open_tempfile('main::TESTFILE', ">$file", 1) or die $!;
	main::print_tempfile('main::TESTFILE', "again\n");
	main::close_tempfile('main::TESTFILE') or die $!;
	is((stat($file))[2] & 07777, 0600, 'replaced file keeps its permissions');
};

done_testing();
