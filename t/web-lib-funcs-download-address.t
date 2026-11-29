#!/usr/bin/perl
# Check that a download to a refused address stops before anything connects.

use strict;
use warnings;
use Test::More;
use Errno ();
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);
use Socket ();

# Record connection attempts and keep every one of them off the network.
my ($connects, @dests) = (0);
BEGIN {
	*CORE::GLOBAL::connect = sub (*$) {
		$connects++;
		push(@dests, Socket::inet_ntoa(
			(Socket::unpack_sockaddr_in($_[1]))[1]));
		$! = Errno::ECONNREFUSED();
		return 0;
		};
}

my $root = File::Spec->rel2abs(File::Spec->catdir(dirname(__FILE__), '..'));
require "$root/web-lib-funcs.pl";

# Load the real Upload and Download library without a Webmin installation.
my $mode;
no warnings qw(redefine once);
local $INC{'WebminCore.pm'} = 1;
local %main::gconfig = ();
local *main::init_config = sub { };
# get_module_acl(...): supply the address policy saved for the user.
local *main::get_module_acl = sub {
	return ( download => 1, mode => 3, download_address_mode => $mode );
	};
local *main::foreign_check = sub { return 0; };
local *main::supports_users = sub { return 0; };
local *main::is_readonly_mode = sub { return 0; };
local *main::check_in_http_cache = sub { return undef; };
local *main::text = sub { return join(' ', @_); };
# error(message): a CGI stops here, but the test has to carry on.
local *main::error = sub { die join(' ', @_)."\n"; };
do "$root/updown/updown-lib.pl";
die $@ if ($@);

# try_download(protocol, host): run one download as download.cgi stores it,
# and return its error and the number of connection attempts.
my $dir = tempdir(CLEANUP => 1);
sub try_download
{
my ($proto, $host) = @_;
my %down = ( url_0 => "$proto://$host/file", proto_0 => $proto,
	     host_0 => $host, port_0 => 80, page_0 => '/file', ssl_0 => 0,
	     dir => $dir, webmin_user => 'fixture' );
($connects, @dests) = (0);
my $err = eval { main::do_download(\%down) };
# The refusal ended the download while its timeout was still running.
alarm(0);
return ($@ || $err, $connects);
}

foreach my $proto ('http', 'ftp') {
	$mode = 'public';
	my ($err, $tried) = try_download($proto, '127.0.0.1');
	like($err, qr/non-public IP address 127\.0\.0\.1/,
	     "$proto download to a private address is refused");
	is($tried, 0, "nothing connects to the refused $proto address");
	}

# An allowed address is still connected to, under either policy.
$mode = 'public';
is((try_download('http', '8.8.8.8'))[1], 1, 'public address is connected to');
$mode = 'all';
is((try_download('http', '127.0.0.1'))[1], 1,
   'private address is connected to when all addresses are allowed');

# Some systems read a leading zero as octal, making this text 127.0.0.1. The
# policy must judge the address that the connection would really go to.
$mode = 'public';
try_download('http', '0177.0.0.1');
is_deeply([ grep { main::is_non_public_ipaddress($_) } @dests ], [ ],
	  'no connection goes to a private address written with a zero');

done_testing();
