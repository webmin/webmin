#!/usr/bin/perl
use strict;
use warnings;
no warnings qw(once redefine);
use FindBin;
use File::Temp qw(tempdir);
use Test::More;
use lib "$FindBin::Bin/../..";
use WebminCore qw(open_readfile open_execute_command);

our ($module_var_directory, %config, %text);
$module_var_directory = tempdir(CLEANUP => 1);
do "$FindBin::Bin/../acme-funcs.pl" or die $@ || $!;
open(my $lang, '<', "$FindBin::Bin/../lang/en") or die $!;
while (<$lang>) {
	chomp;
	my ($name, $value) = split(/=/, $_, 2);
	$text{$name} = $value;
	}
close($lang);
sub text { return $text{$_[0]}; }
sub html_escape { return $_[0]; }
sub get_acme_client { return '/usr/bin/certbot'; }
sub parse_http_url { return $_[0] =~ m{^https://} ? ('example.com', 443, '/', 1) : (); }

my $defaults = acme_defaults({}, {});
is_deeply([ @$defaults{qw(dns_wait algo reuse)} ], [10, 'rsa', 1], 'fresh install defaults');
my %old = (letsencrypt_cmd => '/old/client', letsencrypt_dns_wait => 60,
	letsencrypt_algo => 'ecdsa', letsencrypt_after => 'reload',
	letsencrypt_directory_url => 'https://example.com/dir',
	letsencrypt_eab_kid => 'account', letsencrypt_eab_hmac => 'fixture');
my $settings = acme_defaults(\%old, {letsencrypt_cmd => '', letsencrypt_reuse => 0});
is($settings->{'dns_wait'}, 60, 'upgrade keeps the configured wait');
is($settings->{'cmd'}, '', 'automatic discovery overrides a legacy path');
is($settings->{'reuse'}, 0, 'disabled key reuse is preserved');
my %in = (%$settings, dns_wait => 0, history_limit => 250, events_limit => 35, eab_hmac => '');
is_deeply([ acme_sections() ], [qw(client provider keys hooks history)], 'only shared ACME settings');
my ($client, $err) = acme_settings_changes({%in, section => 'client'}, $settings);
is($err, undef, 'complete client form accepted');
is_deeply($client, {letsencrypt_cmd => '', letsencrypt_dns_wait => 0}, 'only client fields saved');
my $saved = acme_defaults(\%old, $client);
is($saved->{'dns_wait'}, 0, 'zero delay overrides old wait');
is($saved->{'after'}, 'reload', 'unchanged command inherited');
my ($provider) = acme_settings_changes({%in, section => 'provider'}, $settings);
is($provider->{'letsencrypt_eab_hmac'}, 'fixture', 'empty password keeps the existing key');
my ($cleared) = acme_settings_changes({%in, section => 'provider', clear_eab => 1}, $settings);
is(acme_defaults(\%old, $cleared)->{'eab_hmac'}, '', 'removing binding overrides legacy key');
my ($limit) = acme_settings_changes({%in, section => 'history'}, $settings);
is_deeply($limit, { letsencrypt_history_limit => 250, letsencrypt_events_limit => 35,
	letsencrypt_log_dir => '/var/log/letsencrypt' }, 'history settings include the default log directory');
my $invalid = acme_defaults({}, {letsencrypt_history_limit => 'bad', letsencrypt_events_limit => -5});
is_deeply([@$invalid{qw(history_limit events_limit)}], [20, 20], 'invalid limits use their defaults');
foreach my $case ([client => dns_wait => -1], [renewal => 'renewal_days_virtual-server' => 7],
	[history => history_limit => 0], [history => history_limit => 1001], [history => history_limit => '1.5'],
	[history => events_limit => 0], [history => events_limit => 1001], [history => events_limit => '1.5'],
	[history => log_dir => 'relative'], [history => log_dir => "$module_var_directory/.."],
	[keys => algo => 'unknown'], [keys => reuse => 2], [hooks => after => "first\nsecond"],
	[provider => directory_url => 'invalid'], [provider => directory_url => 'https://other.example.com'],
	[provider => eab_kid => 'changed'], [unknown => reuse => 1]) {
	my ($section, $key, $value) = @$case;
	my ($result, $error) = acme_settings_changes({%in, section => $section, $key => $value}, $settings);
	ok(!$result && $error, "rejects the whole $section form on bad $key");
	}

# Exercise the shared request entry point, including early exits, with no network.
{
	package webmin;
	our ($module_config_directory, %config);
	$module_config_directory = $main::module_var_directory;
	sub foreign_require { }
	sub acme::get_acme_settings { return main::acme_defaults({}, {}); }
	sub acme::get_acme_client { return undef; }
	sub acme::record_acme_request { main::record_acme_request(@_); }
	sub unique { return @_; }
	sub check_ipaddress { return 0; }
	do "$FindBin::Bin/../../webmin/letsencrypt-lib.pl" or die $@ || $!;
}
my ($ok, $msg) = webmin::request_letsencrypt_cert(['*.example.org'], undef, undef, undef, 'web');
ok(!$ok && $msg =~ /wildcard/i, 'original preflight failure returned');
my ($first) = list_acme_requests();
is($first->[4], 'wildcard', 'preflight failures are recorded');
{
	local *webmin::run_letsencrypt_request = sub { return (0, "NXDOMAIN fixture-private-output"); };
	webmin::request_letsencrypt_cert(['example.org'], undef, undef, undef, 'dns',
		0, undef, undef, undef, 'https://private-url.example.com', 'private-id',
		'private-key', 0, 'virtualmin_renew');
}
my ($latest) = list_acme_requests();
is_deeply([ @$latest[1..4] ], ['virtualmin_renew','dns','custom','dns'], 'renewal, method and reason');
unlike(join(' ', @$latest), qr/private/, 'omits raw output, directory URL and credentials');
foreach my $case (['web', 'A', 'dns'], ['dns', 'TXT', 'txt']) {
	my ($method, $type, $reason) = @$case;
	local *webmin::run_letsencrypt_request = sub {
		return (0, "DNS problem: NXDOMAIN looking up $type for example.org");
		};
	webmin::request_letsencrypt_cert(['example.org'], undef, undef, undef, $method);
	my ($request) = list_acme_requests();
	is($request->[4], $reason, "$type lookup failure records the right reason");
	}
is((stat("$module_var_directory/requests"))[2] & 0777, 0600, 'private history');
{
	local *webmin::run_letsencrypt_request = sub { return (1, 'cert', 'key', 'chain'); };
	for my $n (1..22) {
		my @rv = webmin::request_letsencrypt_cert("host$n.example.org");
		is_deeply(\@rv, [1, 'cert', 'key', 'chain'], 'success return values unchanged') if ($n == 1);
		}
}
my @rows = list_acme_requests();
is(scalar(@rows), 20, 'keeps the most recent 20 attempts by default');
is($rows[0]->[6], 'host22.example.org', 'newest first');
is($rows[-1]->[6], 'host3.example.org', 'discards oldest requests');
{
	local %config = %$limit;
	local *webmin::run_letsencrypt_request = sub { return (1, 'cert', 'key', 'chain'); };
	webmin::request_letsencrypt_cert("next.example.org");
	is(scalar(list_acme_requests()), 21, 'a larger limit keeps more than 20 attempts');
	$config{'letsencrypt_history_limit'} = 2;
	is(scalar(list_acme_requests()), 2, 'a lower limit immediately restricts the visible history');
	webmin::request_letsencrypt_cert("latest.example.org");
	$config{'letsencrypt_history_limit'} = 1000;
	is_deeply([map { $_->[6] } list_acme_requests()], ['latest.example.org', 'next.example.org'],
		'writing after a reduction keeps just the newest attempts');
	$config{'letsencrypt_history_limit'} = 1;
	webmin::request_letsencrypt_cert("only.example.org");
	$config{'letsencrypt_history_limit'} = 100;
	is_deeply([map { $_->[6] } list_acme_requests()], ['only.example.org'], 'minimum keeps one attempt');
}

my $log = <<'LOG';
2026-12-15 01:02:03,100:DEBUG:certbot._internal.main:Arguments: private-value
2026-12-15 01:02:04,101:DEBUG:certbot._internal.display.obj:Notifying user: Renewing an existing certificate for example.org and *.example.org
2026-12-15 01:02:05,102:DEBUG:certbot._internal.display.obj:Notifying user:
Successfully received certificate.
private-value
2026-12-15 01:02:06,103:ERROR:certbot._internal.log:Some challenges have failed.
LOG
my @events = acme_certbot_events($log, 20);
is_deeply([map { $_->{'text'} } @events],
	['Certificate validation failed', 'Certificate issued', 'Renewing a certificate for example.org'],
	'only recognized Certbot events and the first name are displayed');
is_deeply([acme_certbot_events($log, 1)], [$events[0]], 'a limit of one shows the most recent event');
{
	local %config = (letsencrypt_log_dir => $module_var_directory);
	my $file = "$module_var_directory/acme.sh.log";
	open(my $fh, '>', $file) or die $!;
	print $fh $log;
	close($fh);
	is_deeply([list_acme_logs()], ['acme.sh.log'], 'only ACME logs are listed');
	is_deeply([read_acme_log('acme.sh.log', 32)], [substr($log, -32), 1],
		'large log reads return the newest bytes with a truncation flag');
	like(acme_log_text($log), qr/Some challenges have failed/, 'diagnostics remain visible');
	unlike(acme_log_text($log), qr/Arguments:|: private-value/, 'client arguments are hidden');
	my $private = "-----BEGIN PRIVATE KEY-----\nfixture\n-----END PRIVATE KEY-----\n".
		"Authorization: fixture\n\"token\": \"fixture\"\n";
	unlike(acme_log_text($private), qr/fixture/, 'private keys and authentication fields are hidden');
	is_deeply(search_acme_logs('  CERTIFICATE.  ', list_acme_logs())->{'matches'},
		[['acme.sh.log', ['Successfully received certificate.', 4]]],
		'search is literal and case insensitive and uses the displayed line number');
	is_deeply(search_acme_logs('Arguments:', list_acme_logs())->{'matches'}, [],
		'search cannot find redacted arguments');
	is_deeply(search_acme_logs('   ', list_acme_logs())->{'matches'}, [], 'no empty search');
	SKIP: {
		skip 'gzip or gunzip unavailable', 5
			if system('command -v gzip >/dev/null && command -v gunzip >/dev/null');
		local $main::readonly_mode_cache = 1;
		local $WebminCore::null_file = '/dev/null';
		my $qfile = quotemeta($file);
		system("gzip -c $qfile >$qfile.1.gz") == 0 or die 'gzip failed';
		is((read_acme_log('acme.sh.log.1.gz', 4096))[0], $log, 'reads compressed rotations');
		is_deeply([read_acme_log('acme.sh.log.1.gz', 32)], [substr($log, -32), 1],
			'compressed rotations also return the newest bytes');
		is(scalar(@{search_acme_logs('challenges', list_acme_logs())->{'matches'}}), 2,
			'search includes both the current file and compressed rotations');
		{
			local $ENV{'PATH'} = $module_var_directory;
			is_deeply([read_acme_log('acme.sh.log.1.gz', 4096)], [],
				'skips compressed logs when gunzip is unavailable');
		}
		truncate("$file.1.gz", (-s "$file.1.gz") - 4) or die $!;
		is_deeply([read_acme_log('acme.sh.log.1.gz', 4096)], [],
			'discards partial output when a compressed log is truncated');
		}
	open($fh, '>', $file) or die $!;
	print $fh "past the cutoff\n", "a" x (1024*1024), "\n", "match\n" x 201;
	close($fh);
	my $result = search_acme_logs('match', 'acme.sh.log');
	is(scalar(@{$result->{'matches'}}), 200, 'limits large result sets');
	is($result->{'matches'}->[0][1][1], 202, 'starts with the last matching line in the visible text');
	like($result->{'notice'}, qr/1 MiB/, 'partial search is visible');
	is_deeply(search_acme_logs('past the cutoff', 'acme.sh.log')->{'matches'}, [],
		'no links to lines outside the displayed text');
	open($fh, '>', $file) or die $!;
	print $fh $private, "prefix" x 60, "match\r\nlast match\r\n";
	close($fh);
	my $hits = search_acme_logs('match', 'acme.sh.log')->{'matches'};
	is_deeply([map { $_->[1][1] } @$hits], [5, 4], 'uses line numbers after redaction');
	like($hits->[1][1][0], qr/match$/, 'snippet includes matches far along a long line');
}
{
	local %config = %$limit;
	my @many = acme_certbot_events($log x 15, acme_history_limit('events_limit'));
	is(scalar(@many), 35, 'the saved event limit can exceed 20 independently of request retention');
}
done_testing();
