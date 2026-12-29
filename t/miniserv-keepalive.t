#!/usr/bin/perl
# Check that an unread request body is never handled as another request. Each
# case runs the real request loop in a child process, without a listening port.
use strict;
use warnings;
no warnings qw(once redefine uninitialized);
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
use IO::Handle;
use Socket;

require "$FindBin::Bin/../miniserv-lib.pl";
$SIG{'PIPE'} = 'IGNORE';

my $root = tempdir(CLEANUP => 1);
foreach my $name ('first', 'second') {
	open(my $fh, '>', "$root/$name.txt") or die "$name.txt : $!";
	print $fh "$name file\n";
	close($fh) or die "$name.txt : $!";
	}

# responses(data): send raw requests on one connection and return all output.
sub responses {
	my ($data) = @_;
	socketpair(my $client, my $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC)
		or die "socketpair failed : $!";
	my $pid = fork();
	die "fork failed : $!" if (!defined($pid));
	if (!$pid) {
		close($client);
		open(STDERR, '>', '/dev/null');
		*miniserv::SOCK = $server;
		*miniserv::log_request = sub { };
		%miniserv::config = ( 'maxconns' => 50 );
		@miniserv::roots = ($root);
		@miniserv::unauth = ('^/');
		$miniserv::use_ssl = 0;
		($miniserv::host, $miniserv::port) = ('webmin.test', 10000);
		while(miniserv::handle_request('127.0.0.1', '127.0.0.1', 0)) { }
		# Skip cleanup of the temporary directory, which the parent owns.
		POSIX::_exit(0);
		}
	close($server);
	syswrite($client, $data);
	shutdown($client, 1);
	local $SIG{'ALRM'} = sub { kill('KILL', $pid); die "server hung" };
	alarm(20);
	my $out = join('', <$client>);
	waitpid($pid, 0);
	alarm(0);
	return $out;
}

# request(method, body, [header, ...]): build one keep-alive request.
sub request {
	my ($method, $body, @headers) = @_;
	return join("\r\n", "$method /first.txt HTTP/1.1", 'Host: webmin.test',
		    'Connection: keep-alive', @headers, '', $body);
}

my $hidden = "GET /second.txt HTTP/1.1\r\nHost: webmin.test\r\n\r\n";
my $length = 'Content-Length: '.length($hidden);
my $chunked = sprintf("%x\r\n%s\r\n0\r\n\r\n", length($hidden), $hidden);

# Bodies that the server does not read must end the connection.
foreach my $case (
	[ 'POST form', 'POST', $hidden, $length, 'Content-Type: text/plain' ],
	[ 'GET', 'GET', $hidden, $length ],
	[ 'HEAD', 'HEAD', $hidden, $length ],
	[ 'chunked GET', 'GET', $chunked, 'Transfer-Encoding: chunked' ]) {
	my ($name, @args) = @$case;
	my $out = responses(request(@args));
	is(scalar(() = $out =~ /^HTTP\/1\.0 /mg), 1,
	   "$name with a body gets one response");
	unlike($out, qr/second file/, "$name body is not run as a request");
	unlike($out, qr/^Connection: Keep-Alive\r$/m,
	       "$name with a body does not keep the connection");
	}

# Requests without a body keep sharing one connection.
foreach my $case ([ 'no body' ], [ 'an empty body', 'Content-Length: 0' ]) {
	my ($name, @headers) = @$case;
	my $out = responses(request('GET', '', @headers).$hidden);
	like($out, qr/^Connection: Keep-Alive\r$/m, "$name keeps the connection");
	like($out, qr/first file\n.*second file\n/s, "$name allows a second request");
	}
done_testing();
