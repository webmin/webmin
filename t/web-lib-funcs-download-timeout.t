#!/usr/bin/perl
# A server that stops sending part way through a response must not block the
# caller forever. No network access is needed.
use strict;
use warnings;
no warnings qw(once redefine uninitialized);
use Test::More;
use FindBin;
use File::Temp qw(tempdir);
use IO::Handle;
use Socket;
use Time::HiRes ();

require "$FindBin::Bin/../web-lib-funcs.pl";

local %main::gconfig;
local *main::get_buffer_size = sub { 1024 };
local *main::open_tempfile = sub {
	no strict 'refs';
	return open(*{"main::$_[0]"}, $_[1]);
	};
local *main::print_tempfile = sub {
	no strict 'refs';
	print { *{"main::$_[0]"} } $_[1];
	};
local *main::close_tempfile = sub {
	no strict 'refs';
	return close(*{"main::$_[0]"});
	};
local *main::error = sub { die "error: @_\n"; };

my $headers = "HTTP/1.0 200 OK\r\nContent-length: 3072\r\n\r\n";
my $block = "x" x 1024;

# A regression would hang, so stop the whole test in that case
my $parent = $$;
my $watchdog = fork();
defined($watchdog) or die "fork: $!";
if (!$watchdog) {
	sleep(60);
	kill('KILL', $parent);
	exit(0);
	}

# plain_handle(pause, blocks): return a connection to a server that sends this
# many blocks, pausing before each one, and then keeps the connection open.
my @servers;
sub plain_handle
{
my ($pause, $blocks) = @_;
socketpair(my $client, my $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC)
	or die "socketpair: $!";
my $pid = fork();
defined($pid) or die "fork: $!";
if (!$pid) {
	close($client);
	$server->autoflush(1);
	print $server $headers;
	foreach (1 .. $blocks) {
		Time::HiRes::sleep($pause);
		print $server $block;
		}
	# A complete response ends with a close, as in HTTP/1.0
	sleep(60) if ($blocks < 3);
	kill('KILL', $$);
	}
close($server);
push(@servers, $pid);
return { 'fh' => $client };
}

# tls_handle(pause, blocks): the same for a TLS connection.
my @tls;
sub tls_handle
{
my ($pause, $blocks) = @_;
@tls = ( $headers, ( [ $pause, $block ] ) x $blocks );
push(@tls, [ 60, '' ]) if ($blocks < 3);
open(my $fh, '<', \my $empty) or die $!;
return { 'fh' => $fh, 'ssl_con' => 22, 'ssl_ctx' => 11 };
}
local *Net::SSLeay::free = sub { };
local *Net::SSLeay::CTX_free = sub { };
local *Net::SSLeay::read = sub {
	my $next = shift(@tls);
	return $next if (!ref($next));
	Time::HiRes::sleep($next->[0]);
	return $next->[1];
	};

my $dir = tempdir(CLEANUP => 1);
foreach my $type ([ 'HTTP', \&plain_handle ], [ 'HTTPS', \&tls_handle ]) {
	my ($name, $handle) = @$type;
	foreach my $dest ('variable', 'file') {
		# download(pause, blocks, [&callback]): returns the error, the
		# data received and the number of seconds taken.
		my $download = sub {
			my ($pause, $blocks, $cb) = @_;
			my ($out, $err) = ('', undef);
			my $file = "$dir/out";
			my $start = Time::HiRes::time();
			$main::download_timed_out = undef;
			main::complete_http_download(
				$handle->($pause, $blocks),
				$dest eq 'file' ? $file : \$out, \$err, $cb,
				0, undef, undef, undef, undef, 1, 2);
			my $took = Time::HiRes::time() - $start;
			if ($dest eq 'file') {
				open(my $in, '<', $file) or die $!;
				local $/;
				$out = <$in>;
				}
			return ($err, $out, $took);
			};

		subtest "$name to a $dest" => sub {
			my @steps;
			my ($err, $out, $took) = $download->(0, 1,
				sub { push(@steps, $_[0]); });
			is($err, 'Download timed out', 'a stalled body is an error');
			cmp_ok($took, '<', 10, 'the caller gets control back');
			ok(!(grep { $_ == 4 } @steps), 'it is not reported as complete');

			# 3 blocks take longer than the timeout in total
			($err, $out, $took) = $download->(0.9, 3);
			is($err, undef, 'a slow but steady body is accepted');
			cmp_ok($took, '>', 2, 'it took longer than the timeout');
			is(length($out), 3072, 'all the data is received');
			is(alarm(0), 0, 'no alarm is left running');
			};
		}
	}

subtest 'callers without an error variable' => sub {
	$main::download_timed_out = undef;
	my $out;
	eval {
		main::complete_http_download(plain_handle(0, 1), \$out, undef,
			undef, 0, undef, undef, undef, undef, 1, 1);
		};
	is($@, "error: Download timed out\n", 'the error page is shown');
	};

subtest 'other read errors are passed on' => sub {
	local *main::read_http_connection = sub { die "TLS failure\n"; };
	$main::download_timed_out = undef;
	eval { main::read_http_body({ }, 1024, 5); };
	is($@, "TLS failure\n", 'the original error is kept');
	is(alarm(0), 0, 'the alarm is cancelled');
	};

kill('KILL', $watchdog, @servers);
waitpid($_, 0) foreach ($watchdog, @servers);
done_testing();
