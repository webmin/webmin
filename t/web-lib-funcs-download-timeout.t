#!/usr/bin/perl
# Check stalled and incomplete responses without contacting a network service.
use strict;
use warnings;
no warnings qw(once redefine);
use FindBin;
use File::Temp qw(tempdir);
use Test::More;
use Socket;
use Time::HiRes qw(sleep);
use POSIX ();

require "$FindBin::Bin/../web-lib-funcs.pl";
require "$FindBin::Bin/test-lib.pl";
local %main::gconfig;
local *main::get_module_acl = sub { () };
local *main::get_buffer_size = sub { 1024 };
local *main::has_command = sub { 0 };
local $main::error_must_die = 1;
my $tmp = tempdir(CLEANUP => 1);
# Each write is smaller than the read buffer. The timer must still restart.
my $block = 'x' x 100;
my $stall_headers = 0;
my $limits = { header => 1, body => 1 };
my $handler;

# Simulate a download with optional pauses before each block of data.
sub download
{
my ($dest, $timeout, @pauses) = @_;
socketpair(my $client, my $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die $!;
my $pid = fork();
die $! unless defined $pid;
if (!$pid) {
	close($client);
	$server->autoflush(1);
	# The client may already have closed a connection that timed out.
	local $SIG{PIPE} = 'IGNORE';
	print $server "HTTP/1.0 200 OK\r\n";
	if ($stall_headers) {
		# Wait for the client to close without sending the remaining headers.
		my $read = '';
		vec($read, fileno($server), 1) = 1;
		POSIX::_exit(select($read, undef, undef, 4) > 0 ? 0 : 1);
		}
	print $server "Content-Length: 300\r\n\r\n";
	for my $pause (@pauses) {
		sleep($pause);
		print $server $block;
		}
	POSIX::_exit(0);
	}
close($server);
local *main::make_http_connection = sub { { fh => $client } };
my ($error, $done);
main::http_download('fixture.invalid', 80, '/', $dest, \$error,
	sub { $done++ if $_[0] == 4; $handler = $SIG{ALRM} if $_[0] == 3 },
	0, undef, undef, $timeout, 0, 1);
ok(!defined(fileno($client)), 'connection closed');
is(alarm(0), 0, 'no timer left running');
waitpid($pid, 0);
is($?, 0, 'client closed before the server gave up') if ($stall_headers);
return ($error, $done);
}

my $out = '';
my $file = "$tmp/download";
write_text($file, 'previous');
for my $dest (\$out, $file) {
	my ($error, $done) = download($dest, { body => 1 }, 0, 1.5, 0);
	is($error, 'Download timed out', 'stalled response fails');
	ok(!$done, 'no completion callback on timeout');
	}
my ($error, $done) = download($file, $limits, 0);
is($error, 'Download incomplete', 'early close fails');
ok(!$done, 'no completion callback on early close');
is(read_text($file), 'previous', 'failed downloads did not replace an existing file');
is(scalar(@main::temporary_files), 0, 'discarded files are no longer pending cleanup');
$stall_headers = 1;
for my $timeout (1, $limits) {
	($error) = download($file, $timeout, 0, 0, 0);
	is($error, 'Download timed out', 'stalled headers fail');
	}
$stall_headers = 0;
($error, $done) = download($file, $limits, 0.5, 0.5, 0.5);
is($error, undef, 'each new block renews the timeout');
is($done, 1, 'retry completes once');
is($handler, \&main::download_timeout, 'Webmin restores its download handler after headers');
is(read_text($file), $block x 3, 'all blocks saved on retry');
# Remote commands can send headers and then stay silent until they finish.
for my $timeout (undef, 0, 1, { header => 1 }) {
	$out = '';
	($error, $done) = download(\$out, $timeout, 1.5, 0, 0);
	is($error, undef, 'without a body limit the download completes');
	is($out, $block x 3, 'returns the complete response');
	}

# Only a hash ref applies to the redirect target. A number uses the default.
my @targets;
for my $timeout (undef, 0, 1, $limits) {
	socketpair(my $client, my $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die $!;
	syswrite($server, "HTTP/1.0 302 Found\r\nLocation: http://other.invalid/\r\n\r\n");
	close($server);
	no warnings 'redefine';
	local *main::http_download = sub { push(@targets, $_[9]) };
	main::complete_http_download({ fh => $client }, \$out, \my $error, undef,
		0, 'fixture.invalid', 80, undef, 0, 1, $timeout);
	}
is_deeply(\@targets, [ undef, undef, undef, $limits ], 'redirect timeouts');
done_testing();
