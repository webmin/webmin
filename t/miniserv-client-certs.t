#!/usr/bin/perl
# Test client certificates with one MiniServ process per connection.
use strict;
use warnings;
use Test::More;
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);
use IO::Socket::INET;

eval { require Net::SSLeay; 1 } or plan skip_all => 'Net::SSLeay not installed';
system('openssl version >/dev/null 2>&1') == 0 or
	plan skip_all => 'openssl command not installed';
Net::SSLeay::SSLeay_add_ssl_algorithms();
Net::SSLeay::load_error_strings();
$SIG{'PIPE'} = 'IGNORE';

require File::Spec->rel2abs(
	File::Spec->catfile(dirname(__FILE__), '..', 'miniserv-lib.pl'));

my $dir = tempdir(CLEANUP => 1);

# Run OpenSSL or fail the test.
sub openssl
{
system("openssl ".join(' ', map { quotemeta($_) } @_)." >$dir/out 2>&1") == 0 or
	die "openssl $_[0] failed : ".slurp("$dir/out");
}

# Read one or more files.
sub slurp
{
local (@ARGV, $/) = @_;
return join('', <>);
}

# Write a file.
sub spew
{
my ($file, $data) = @_;
open(my $fh, '>', $file) or die "$file : $!";
print $fh $data;
close($fh) or die "$file : $!";
}

# Create a self-signed CA or server certificate.
sub make_ca
{
my ($name) = @_;
openssl('req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', 2,
	'-subj', "/O=Test/CN=$name", '-keyout', "$dir/$name.key",
	'-out', "$dir/$name.crt");
}

# Sign a client certificate with the given CA.
sub make_client
{
my ($name, $ca) = @_;
openssl('req', '-new', '-newkey', 'rsa:2048', '-nodes',
	'-subj', "/O=Test/CN=$name", '-keyout', "$dir/$name.key",
	'-out', "$dir/$name.csr");
openssl('x509', '-req', '-in', "$dir/$name.csr", '-CA', "$dir/$ca.crt",
	'-CAkey', "$dir/$ca.key", '-set_serial', 2, '-days', 2,
	'-out', "$dir/$name.crt");
}

# Generate a PEM bundle with distinct CA names.
sub many_cas
{
my ($count) = @_;
my $bio = Net::SSLeay::BIO_new_file("$dir/ca.key", 'r');
my $key = Net::SSLeay::PEM_read_bio_PrivateKey($bio);
my $pem = '';
foreach my $i (1 .. $count) {
	my $cert = Net::SSLeay::X509_new();
	my $name = Net::SSLeay::X509_get_subject_name($cert);
	foreach my $part ([ 'O', "Example Certification Authority Company $i" ],
			  [ 'OU', 'Example Trust Network Services' ],
			  [ 'CN', "Example Root Certification Authority $i" ]) {
		Net::SSLeay::X509_NAME_add_entry_by_txt(
			$name, $part->[0], &Net::SSLeay::MBSTRING_UTF8,
			$part->[1]);
		}
	Net::SSLeay::X509_set_issuer_name($cert, $name);
	Net::SSLeay::X509_gmtime_adj(Net::SSLeay::X509_get_notBefore($cert), 0);
	Net::SSLeay::X509_gmtime_adj(
		Net::SSLeay::X509_get_notAfter($cert), 86400);
	Net::SSLeay::X509_set_pubkey($cert, $key);
	Net::SSLeay::X509_sign($cert, $key, Net::SSLeay::EVP_sha256());
	$pem .= Net::SSLeay::PEM_get_string_X509($cert);
	Net::SSLeay::X509_free($cert);
	}
return $pem;
}

# Run the test against a server that replies 1 for a verified client, 0 otherwise.
sub with_server
{
my ($config, $code) = @_;
my $listen = IO::Socket::INET->new(Listen => 5, LocalAddr => '127.0.0.1') or
	die "listen : $!";
my $server = fork();
defined($server) or die "fork : $!";
if (!$server) {
	no warnings 'once';
	$SIG{'CHLD'} = 'IGNORE';
	%miniserv::config = (keyfile => "$dir/server.key",
			     certfile => "$dir/server.crt",
			     dhparams_file => "$dir/none", %$config);
	$miniserv::use_ssl = $miniserv::client_certs = 1;
	miniserv::setup_ssl_contexts();
	while (my $sock = $listen->accept()) {
		next if (fork());
		my ($ssl) = miniserv::ssl_connection_for_ip($sock, 0);
		if ($ssl) {
			Net::SSLeay::write(
				$ssl, $miniserv::verified_client ? 1 : 0);
			Net::SSLeay::shutdown($ssl);
			}
		POSIX::_exit(0);
		}
	POSIX::_exit(0);
	}
$code->($listen->sockport());
kill('TERM', $server);
waitpid($server, 0);
}

# Set up the client's certificate and TLS version.
sub client_ctx
{
my ($name, $version) = @_;
my $ctx = Net::SSLeay::CTX_new();
if ($version) {
	Net::SSLeay::CTX_set_min_proto_version($ctx, $version);
	Net::SSLeay::CTX_set_max_proto_version($ctx, $version);
	}
if ($name) {
	Net::SSLeay::CTX_use_PrivateKey_file(
		$ctx, "$dir/$name.key", &Net::SSLeay::FILETYPE_PEM);
	Net::SSLeay::CTX_use_certificate_file(
		$ctx, "$dir/$name.crt", &Net::SSLeay::FILETYPE_PEM);
	}
return $ctx;
}

# Return the reply or TLS error, session and advertised CA names.
sub request
{
my ($port, $ctx, $session) = @_;
my $sock = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $port,
				 Timeout => 10) or die "connect : $!";
Net::SSLeay::ERR_clear_error();
my $ssl = Net::SSLeay::new($ctx);
Net::SSLeay::set_fd($ssl, fileno($sock));
Net::SSLeay::set_session($ssl, $session) if ($session);
my $ok = Net::SSLeay::connect($ssl) == 1;
my $list = Net::SSLeay::get_client_CA_list($ssl);
my @names = map { Net::SSLeay::X509_NAME_oneline(
			Net::SSLeay::sk_X509_NAME_value($list, $_)) }
		0 .. ($list ? Net::SSLeay::sk_X509_NAME_num($list) : 0) - 1;
# Read the TLS 1.3 ticket along with the reply.
my $reply = $ok ? Net::SSLeay::read($ssl) : undef;
if (!defined($reply) || $reply eq '') {
	$reply = Net::SSLeay::ERR_error_string(Net::SSLeay::ERR_get_error());
	}
my $new = Net::SSLeay::get1_session($ssl);
Net::SSLeay::shutdown($ssl) if ($ok);
Net::SSLeay::free($ssl);
return ($reply, $new, \@names);
}

make_ca($_) foreach ('server', 'ca', 'extra', 'stranger');
make_client('user', 'ca');
make_client('extra-user', 'extra');
make_client('stranger-user', 'stranger');
# Webmin stores the CA certificate and key together.
spew("$dir/ca.pem", slurp("$dir/ca.crt", "$dir/ca.key"));

subtest 'client reconnects with its previous session' => sub {
	my %versions = ('TLS 1.2' => 0x0303, 'TLS 1.3' => 0x0304);
	with_server({ ca => "$dir/ca.pem" }, sub {
		my ($port) = @_;
		foreach my $v (sort keys %versions) {
			foreach my $c ([ undef, 0 ], [ 'user', 1 ],
				       [ 'stranger-user', 0 ]) {
				my ($name, $expect) = @$c;
				my $ctx = client_ctx($name, $versions{$v});
				my $label = "$v, ".($name || 'no certificate');
				my ($reply, $session) = request($port, $ctx);
				is($reply, $expect, "$label, first connection");
				($reply) = request($port, $ctx, $session);
				is($reply, $expect, "$label, reconnection");
				}
			}
		});
	};

subtest 'trusted CAs are sent to the client' => sub {
	# LibreSSL omits CA names in TLS 1.3.
	my $v = 0x0303;
	with_server({ ca => "$dir/ca.pem" }, sub {
		my ($reply, undef, $names) =
			request($_[0], client_ctx('user', $v));
		is($reply, 1, 'certificate is accepted');
		is_deeply($names, [ '/O=Test/CN=ca' ], 'CA is listed');
		});
	with_server({ ca => "$dir/ca.pem", extracas => "$dir/extra.crt" }, sub {
		my ($reply, undef, $names) =
			request($_[0], client_ctx('extra-user', $v));
		is($reply, 1, 'certificate from an extra CA is accepted');
		is_deeply([ sort @$names ],
			  [ '/O=Test/CN=ca', '/O=Test/CN=extra' ],
			  'extra CA is listed too');
		});
	};

subtest 'very many trusted CAs' => sub {
	spew("$dir/many.pem", slurp("$dir/ca.crt").many_cas(700));
	with_server({ ca => "$dir/many.pem" }, sub {
		my ($reply) = request($_[0], client_ctx('user'));
		is($reply, 1, 'certificate is accepted');
		($reply) = request($_[0], client_ctx());
		is($reply, 0, 'connection without a certificate works');
		});
	};

done_testing();
