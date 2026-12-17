#!/usr/bin/perl
# Regression tests for Certbot requests and output parsing in Webmin SSL.

use strict;
use warnings;
use Test::More;
use File::Basename qw(dirname);
use File::Spec;

our %config;
our $module_config_directory = "/etc/webmin/webmin";

sub foreign_require { }
sub acme::get_acme_settings { return {}; }
sub acme::get_acme_client { return undef; }
sub acme::record_acme_request { }

my $script = File::Spec->rel2abs(
	File::Spec->catfile(dirname(__FILE__), '..',
			    'webmin', 'letsencrypt-lib.pl'));
do $script or die "failed to load $script: $@ $!";

my $output = "Python 3.13 warning\ncertbot 4.0.1\n";
sub backquote_command { $? = 0; return $output; }
is(get_certbot_version("certbot"), '4.0.1', 'display version includes patch level');
is(get_certbot_major_version("certbot"), '4.0', 'feature checks still use major and minor');
$output = "letsencrypt 0.40.2-1\n";
is(get_certbot_version("letsencrypt"), '0.40.2-1', 'keeps the packaged client version');
$output = "unknown";
is(get_certbot_version("certbot"), undef, 'no version for unknown output');

# A wildcard in web mode stops at local validation even with valid EAB values.
sub unique { return @_; }
sub check_ipaddress { return 0; }
{
	our ($letsencrypt_cmd, %text);
	local $letsencrypt_cmd = 'certbot';
	local $text{'letsencrypt_eeabline'} = 'Invalid account binding';
	my @args = ('*.example.org', undef, undef, undef, 'web', undef,
		    undef, undef, undef, 'https://ca.example.org/directory');
	my $failure = [0, $text{'letsencrypt_eeabline'}];
	foreach my $case (['CR', "\r"], ['LF', "\n"], ['CRLF', "\r\n"]) {
		my ($name, $break) = @$case;
		my $value = "first".$break."second";
		is_deeply([request_letsencrypt_cert(@args, $value, 'key')],
			  $failure, "rejects $name in EAB key ID");
		is_deeply([request_letsencrypt_cert(@args, 'id', $value)],
			  $failure, "rejects $name in EAB HMAC key");
		}
	my ($ok, $error) = request_letsencrypt_cert(@args, 'id', 'key');
	like($error, qr/Wildcard hostname/, 'single-line EAB values pass validation');
}

my $certbot_out = <<'EOF';
Successfully received certificate.
Certificate is saved at: /etc/letsencrypt/live/test.example/fullchain.pem
Key is saved at:         /etc/letsencrypt/live/test.example/privkey.pem
This certificate expires on 2026-09-25.
EOF

is(main::get_letsencrypt_output_pem_path($certbot_out),
   '/etc/letsencrypt/live/test.example/fullchain.pem',
   'certbot output path stops at the first PEM path');

my $ipv6_out = <<'EOF';
Successfully received certificate.
Certificate is saved at: /etc/letsencrypt/live/2001:db8::1/fullchain.pem
Key is saved at:         /etc/letsencrypt/live/2001:db8::1/privkey.pem
EOF

is(main::get_letsencrypt_output_pem_path($ipv6_out),
   '/etc/letsencrypt/live/2001:db8::1/fullchain.pem',
   'IPv6 certificate names can still contain colons');

my $wrapped_out = <<'EOF';
Certificate is saved at: /etc/letsencrypt/live/wrapped.example/
 fullchain.pem
EOF

is(main::get_letsencrypt_output_pem_path($wrapped_out),
   '/etc/letsencrypt/live/wrapped.example/fullchain.pem',
   'wrapped PEM paths are normalized');

done_testing();
