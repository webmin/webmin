#!/usr/bin/perl
# Exercise the real ACME form and save handler on a disposable Linux VM.
use strict;
use warnings;
use Test::More;
use FindBin;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Cwd qw(abs_path getcwd);
use IPC::Open3;
use POSIX ();

plan skip_all => 'requires WEBMIN_ACME_VM_TEST=1 on a Linux VM'
	unless ($ENV{'WEBMIN_ACME_VM_TEST'} && $^O eq 'linux');
my $source = abs_path("$FindBin::Bin/../..");
require "$source/t/test-lib.pl";
my $tmp = tempdir('webmin-acme-XXXXXX', TMPDIR => 1, CLEANUP => 1);
# Only the fixture modules should supply renewals.
my $root = "$tmp/root";
make_path($root);
opendir(my $dh, $source) or die $!;
foreach my $name (readdir($dh)) {
	next if ($name =~ /^\./ || $name eq 'systemd' || -f "$source/$name/acme_renewals.pl");
	symlink("$source/$name", "$root/$name") or die "$name: $!";
	}
closedir($dh);
my $conf = "$tmp/config";
make_path("$conf/acme", "$conf/webmin", "$conf/webmincron/crons", "$tmp/var");
write_text("$conf/config", "lang=en\nos_type=debian-linux\nos_version=13\n".
	"path=/usr/bin:/bin\ntempdir=$tmp/work\n");
write_text("$conf/miniserv.conf", "root=$root\nextraroot_0=$tmp/modules\nport=10000\nlogfile=$tmp/var/miniserv.log\n");
my $expiry = time() + 60 * 3600;
my $start = $expiry - 86400;
my $last = time() - 3 * 3600;
foreach my $mod (qw(site-a site-b private empty)) {
	make_path("$tmp/modules/$mod");
	my $name = $mod eq 'site-a' ? 'Zulu' : "Test $mod";
	write_text("$tmp/modules/$mod/module.info", "desc=$name\ncategory=system\n");
	write_text("$tmp/modules/$mod/acme_renewals.pl", <<PERL);
sub acme_renewal_info {
	return {} if ('$mod' eq 'empty');
	return { requests => '$mod' eq 'site-a', desc => 'Retries may delay renewal.' };
}
sub list_acme_renewals {
	return () if ('$mod' eq 'empty');
	my \@extra = '$mod' eq 'site-b' ? ({ domain => 'soon.example.org',
		managed => 1, expires => $expiry - 3600, window => 86400 }) : ();
	return ({ domain => '$mod.example.org', link => 'cert.cgi?dom=123&mode=lets',
		  names => ['$mod.example.org', '*.$mod.example.org', 'alias.$mod.example.org'],
		  algo => 'ec', size => 384, email_master => 1,
		  renewal_email => '$mod' eq 'site-a' ? 'failure' : 'never',
		  managed => 1, expires => $expiry, window => 86400, success => $last }, \@extra);
}
1;
PERL
	}
write_text("$conf/webmin.acl", "admin: acme webmin\nreader: acme webmin\n".
	"editor: acme\nlimited: acme webmin\nwebonly: webmin\n");
write_text("$conf/acme/reader.acl", "view=1\nedit=0\n");
write_text("$conf/acme/editor.acl", "view=0\nedit=1\n");
write_text("$conf/acme/limited.acl", "view=0\nedit=0\n");
write_text("$conf/acme/config", "other=keep\n");
write_text("$tmp/certbot", "#!/bin/sh\n[ \"\$1\" = --version ] || exit 1\necho certbot 4.0.1\n");
chmod(0755, "$tmp/certbot") or die $!;
write_text("$conf/webmin/config", "letsencrypt_dns_wait=60\nletsencrypt_doms=panel.example.org\n".
	"letsencrypt_cmd=$tmp/certbot\nletsencrypt_after=reload\n");
write_text("$conf/webmincron/crons/100.cron",
	"module=webmin\nfunc=renew_letsencrypt_cert\ninterval=2592000\n");
write_text("$tmp/var/miniserv.lastcrons", "100=".time()."\n");

# Run a Webmin handler as a fixture user with an isolated configuration.
sub run_cgi
{
my ($user, $script, $params, $method) = @_;
$script ||= 'index.cgi';
my $module = $script =~ /_acl\.cgi$/ || $script eq 'edit_user.cgi' ? 'acl' :
	     $script eq 'edit_ssl.cgi' || $script eq 'letsencrypt.cgi' ? 'webmin' : 'acme';
my $save = $method ? $method eq 'POST' :
	$script eq 'save.cgi' || $script eq 'letsencrypt.cgi' || $script eq 'timer.cgi' ||
	$script eq 'save_acl.cgi' || $script eq 'search_logs.cgi';
my $data = join('&', map {
	my $v = $params->{$_};
	$v =~ s/([^a-z0-9])/sprintf("%%%02X",ord($1))/gie;
	"$_=$v";
	} sort keys %{$params || {}});
local %ENV = (
	'PATH' => '/usr/bin:/bin', 'WEBMIN_CONFIG' => $conf,
	'WEBMIN_VAR' => "$tmp/var", 'MINISERV_CONFIG' => "$conf/miniserv.conf",
	'SERVER_ROOT' => $root, 'LIBROOT' => $root, 'REMOTE_USER' => $user,
	'SCRIPT_NAME' => "/$module/$script", 'SERVER_NAME' => 'panel.example.org',
	'SERVER_PORT' => 10000, 'HTTP_HOST' => 'panel.example.org:10000',
	'HTTP_REFERER' => 'http://panel.example.org:10000/acme/',
	'REQUEST_METHOD' => $save ? 'POST' : 'GET',
	'QUERY_STRING' => $save ? '' : $data,
	'CONTENT_TYPE' => 'application/x-www-form-urlencoded',
	'CONTENT_LENGTH' => $save ? length($data) : 0);
my $cwd = getcwd();
chdir("$root/$module") or die $!;
local *CGIERR;
my $pid = open3(my $in, my $out, \*CGIERR, $^X, "-I$root", "$root/$module/$script");
chdir($cwd) or die $!;
print $in $data if ($save);
close($in);
local $/;
my $html = <$out> // '';
my $errors = <CGIERR> // '';
waitpid($pid, 0);
diag($errors) if (!$html);
return $html;
}

# Read the values a browser submits when saving an untouched settings form.
sub edit_form
{
my ($section, $user) = @_;
my $page = run_cgi($user || 'admin', 'edit.cgi', {section => $section});
my %form;
while ($page =~ /<input\b[^>]*name="([\w-]+)"[^>]*>/g) {
	my ($name, $tag) = ($1, $&);
	next if ($tag =~ /type='(?:checkbox|radio)'/ && $tag !~ /\bchecked\b/);
	my ($value) = $tag =~ /value="([^"]*)"/;
	$form{$name} = $value // '';
	}
while ($page =~ /<select\b[^>]*name="(\w+)"[^>]*>(.*?)<\/select>/gs) {
	my ($name, $options) = ($1, $2);
	my ($selected) = $options =~ /(<option\b[^>]*\bselected\b[^>]*>)/;
	($form{$name}) = ($selected || '') =~ /value=['"]?(\w+)/;
	}
is($form{'section'}, $section, "opens the $section form");
ok(!exists($form{'revision'}), 'ordinary settings forms have no revision field');
return \%form;
}

my $page = run_cgi('admin');
like($page, qr/<a [^>]*class="ui--a"[^>]*>panel\.example\.org<\/a>/,
	'single certificate uses a plain text link');
like($page, qr/<a [^>]*title="Request certificate"[^>]*>panel\.example\.org<\/a>/,
	'Webmin link keeps its action title');
unlike($page, qr/Renewal email/, 'no email column for services without a policy');
unlike($page, qr/<details[^>]*><summary>[^<]*<a[^>]*edit_ssl\.cgi/, 'one name needs no disclosure');
like($page, qr/ui_post_header[^>]*>Certbot version 4\.0\.1</, 'full client version in subtitle');
unlike($page, qr/config\.cgi\?module=acme\b/, 'no link to an empty module configuration');
like($page, qr/Every 30 days/, 'reads the actual Webmin cron interval');
like($page, qr/Every 30 days.*?In \d+ (?:weeks|month)&nbsp;<sup class="ui_help" aria-label="Next run [^"]*\d+:\d+/s,
	'interval schedule shows the relative check time and exact next run');
like($page, qr/Renewal schedules.*Recent requests.*Global Options/s, 'activity tabs precede the settings icons');
unlike($page, qr/name="revision"|section=renewal|ui_stats/, 'no inline form, hidden renewal settings or stats');
like($page, qr/<div class="[^"]*vui_ui_block[^"]*">\s*<p class="[^"]*ui--p[^"]*">Each product/,
	'renewal schedules start with a tab introduction');
like($page, qr/<div class="[^"]*vui_ui_block[^"]*">\s*<p class="[^"]*vp-tab-empty[^"]*">No recent certificate requests/,
	'empty history uses a padded tab message');
like($page, qr/ACME Provider/, 'provider label identifies ACME');

# More than five requests used to trigger a separate search field.
write_text("$tmp/var/modules/acme/requests",
	"1797279839\twebmin\tdns\tproduction\ttxt\t168\tnew.example.org, alias.example.org, 192.0.2.1\n".
	"1797279830\twebmin\tweb\tproduction\tdns\t14\tmissing.example.org\n".
	"1797279820\tprivate\tweb\tproduction\tok\t1\thidden.example.org\n".
	join('', map { "179727980$_\trenew\tweb\tproduction\tok\t$_\thost$_.example.org\n" }
		reverse(0..4)));
my $requests = run_cgi('reader', 'index.cgi', {tab => 'requests'});
my ($history) = $requests =~ m{id='div_requests'(.*?</table>)}s;
like($history, qr/vui_ui_block.*limit of 20\./s, 'request introduction shows the default limit');
like($history, qr/<table\b[^>]*data-sortable=['"]1['"]/, 'recent requests use DataTables');
like($history, qr{<thead>.*?>Time<.*?>Product<.*?>Hostnames or IP addresses<}s,
	'request history identifies the product');
unlike($history, qr/data-order-fixed/, 'recent request sorting stays independent');
unlike($history, qr/history_search|hidden\.example\.org/, 'only one filter and authorized sources');
like($history, qr/data-order="1797279839".*data-order="1797279804"/s,
	'requests start newest first and sort by timestamp');
like($history, qr/data-order="168"[^>]*>168 s.*data-order="0"[^>]*>0 s/s,
	'durations sort by seconds including zero');
like($history, qr!<summary>new\.example\.org</summary>.*alias\.example\.org.*192\.0\.2\.1!s,
	'additional requested names and addresses expand below the first');
like($history, qr/Failed.*DNS TXT record/s, 'failed requests retain the reason');
like($history, qr/missing\.example\.org.*could not resolve a DNS record/s,
	'a website lookup failure does not suggest changing the TXT propagation wait');
like($history, qr/\bui_badge_danger ui_badge_small\b/, 'failed requests use small badges');
like($history, qr/\bui_badge_success ui_badge_small\b/, 'issued certificates use small badges');

foreach my $tab (qw(renewals requests)) {
	my $html = run_cgi('admin', 'index.cgi', {tab => $tab});
	like($html, qr!href=['"]\.\./webmin/edit_ssl\.cgi\?mode=lets['"]!,"direct Webmin request link from $tab");
	unlike($html, qr/name="mode"|ui_buttons_form/, "no conflicting mode field or submit form on $tab");
	}
foreach my $user (qw(admin reader limited webonly)) {
	my $ssl = run_cgi($user, 'edit_ssl.cgi', {mode => 'lets'});
	like($ssl, qr/headln2r/, "$user can open Webmin SSL settings");
	my @links = $ssl =~ m!href=['"]\.\./acme/['"]!g;
	my $allowed = $user eq 'admin' || $user eq 'reader';
	is(scalar(@links), $allowed ? 1 : 0, "ACME shortcut respects $user access");
	if ($allowed) {
		like($ssl, qr!headln2r[^>]*>\s*<a [^>]*aria-label="ACME Certificates"[^>]*>\s*<i [^>]*fa-cog!,
		     'labelled gear in the header');
		}
	}
foreach my $section (qw(client provider keys hooks history)) {
	like($page, qr/edit\.cgi\?section=$section/, "index links to $section");
	}
unlike(run_cgi('reader'), qr/edit\.cgi\?section=/, 'viewers see no edit links');
my $editor = run_cgi('editor');
like($editor, qr/edit\.cgi\?section=client/, 'edit-only access shows the icons');
unlike($editor, qr/Recent requests|Renewal schedules/, 'edit-only access hides activity');
like(run_cgi('reader', 'edit.cgi', {section => 'client'}), qr/do not have permission/, 'direct edit checks permissions');
my $client = edit_form('client');
is($client->{'dns_wait'}, 60, 'renders the old setting');
is_deeply([sort keys %$client], [qw(cmd dns_wait section)], 'only client fields submitted');
like(run_cgi('reader', 'save.cgi', $client), qr/do not have permission/, 'save checks permission independently');
my %changed = (%$client, dns_wait => 0);
like(run_cgi('admin', 'save.cgi', {%changed, cmd => "bad path"}), qr/absolute path/,
	'rejects bad last field after a valid DNS change');
is(read_text("$conf/acme/config"), "other=keep\n", 'invalid form saved nothing');
my $hooks = edit_form('hooks');
is($hooks->{'after'}, 'reload', 'inherits the existing request command');
like(run_cgi('admin', 'save.cgi', {%$client, dns_wait => 15}), qr/saved=1/, 'saves the submitted form');
my $keys = edit_form('keys');
is($keys->{'reuse'}, 1, 'submits the selected key reuse option');
my $provider = edit_form('provider');

# Submit the old client form again after Back while other sections save.
# Each CGI runs in a separate process and must preserve the other changes.
my %children;
foreach my $form (\%changed, $hooks, {%$keys, reuse => 0}, $provider) {
	my $pid = fork();
	die "fork: $!" unless defined($pid);
	if (!$pid) {
		my $result = run_cgi('admin', 'save.cgi', $form);
		POSIX::_exit($result =~ /saved=1/ ? 0 : 1);
		}
	$children{$pid} = $form->{'section'};
	}
foreach my $pid (keys %children) {
	waitpid($pid, 0);
	is($?, 0, "concurrent save of $children{$pid} succeeds");
	}
is(edit_form('keys')->{'reuse'}, 0, 'disabled key reuse round trips');
my @urls = read_text("$conf/acme/config") =~ /^letsencrypt_directory_url=/mg;
is(scalar(@urls), 1, 'default provider persists');
like(run_cgi('admin', 'save.cgi', $provider), qr/saved=1/, 'resubmitting unchanged settings succeeds');
@urls = read_text("$conf/acme/config") =~ /^letsencrypt_directory_url=/mg;
is(scalar(@urls), 1, 'resubmission leaves one entry');
like(read_text("$conf/acme/config"), qr/^letsencrypt_dns_wait=0$/m, 'zero delay persists');
like(read_text("$conf/acme/config"), qr/^letsencrypt_after=reload$/m, 'other edit also persists');
like(read_text("$conf/acme/config"), qr/^other=keep$/m, 'unrelated option preserved');
is(edit_form('client')->{'dns_wait'}, 0, 'new request reads saved override');
my $retention = edit_form('history');
is($retention->{'history_limit'}, 20, 'default request history limit');
is($retention->{'events_limit'}, 20, 'default Certbot event limit');
is($retention->{'log_dir'}, '/var/log/letsencrypt', 'default log directory');
my $before = read_text("$conf/acme/config");
like(run_cgi('admin', 'save.cgi', {%$retention, history_limit => 0}), qr/between 1 and 1000/,
	'invalid history limit identifies the allowed range');
is(read_text("$conf/acme/config"), $before, 'invalid limit leaves all settings unchanged');
like(run_cgi('admin', 'save.cgi', {%$retention, history_limit => 5, events_limit => 1001}),
	qr/Certbot event limit/, 'bad second limit identifies the Certbot field');
is(read_text("$conf/acme/config"), $before, 'bad second limit leaves both settings unchanged');
like(run_cgi('admin', 'save.cgi', {%$retention, history_limit => 5, log_dir => "$tmp/missing"}),
	qr/readable ACME log directory/, 'invalid log directory identifies the field');
is(read_text("$conf/acme/config"), $before, 'bad last field preserves all history settings');
like(run_cgi('admin', 'save.cgi', {%$retention, history_limit => 5, events_limit => 50}),
	qr/saved=1/, 'saves both history limits');
like(run_cgi('admin', 'save.cgi', {%$retention, history_limit => 1, events_limit => 2}),
	qr/saved=1/, 'can change and resubmit the same history form after Back');
my $updated = edit_form('history');
is_deeply([@$updated{qw(history_limit events_limit)}], [1, 2], 'both limits reflect the second save');
my $short = run_cgi('reader', 'index.cgi', {tab => 'requests'});
like($short, qr/limit of 1\..*new\.example\.org/s, 'visible history uses the saved limit');
unlike($short, qr/host4\.example\.org/, 'older rows are hidden');

# Exercise the installed certificate reader without contacting an issuer.
my $server = read_text("$conf/miniserv.conf");
write_text("$conf/miniserv.conf", $server."certfile=$tmp/cert.pem\n");
system('openssl', 'req', '-new', '-x509', '-nodes', '-days', '1',
	'-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1',
	'-subj', '/O=IPv6 Test', '-addext', 'subjectAltName=IP:2001:db8::1',
	'-keyout', '/dev/null', '-out', "$tmp/cert.pem") == 0
	or die "Cannot create IPv6 test certificate";
my $webmin_config = read_text("$conf/webmin/config");
write_text("$conf/webmin/config", "letsencrypt_doms=2001:db8::1\n");
like(run_cgi('reader'), qr/IPv6 Test.*ECDSA.*256 bits/s,
	'a compressed IPv6 address matches the installed certificate');
write_text("$conf/webmin/config", "letsencrypt_doms=2001:db8::2\n");
unlike(run_cgi('reader'), qr/IPv6 Test/, 'a different IPv6 address does not match');
write_text("$conf/webmin/config", $webmin_config);

foreach my $key ([ 'RSA', 2048, 'rsa:2048' ],
		 [ 'ECDSA', 256, 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1' ]) {
	my ($type, $bits, @args) = @$key;
	system('openssl', 'req', '-new', '-x509', '-nodes', '-days', '1',
		'-newkey', @args, '-subj', '/CN=panel.example.org',
		'-addext', 'subjectAltName=DNS:panel.example.org,DNS:*.example.org,'.
			   'DNS:ALIAS.example.org,DNS:alias.example.org,IP:192.0.2.1',
		'-keyout', '/dev/null', '-out', "$tmp/cert.pem") == 0
		or die "Cannot create $type test certificate";
	my $html = run_cgi('admin');
	like($html, qr/Key type.*Key size/s, 'separate key columns');
	like($html, qr!<td[^>]*>$type</td>\s*<td[^>]*>$bits bits</td>!,
		"shows the installed $type key and its size");
	my ($details) = $html =~ m!<details[^>]*><summary>(<a[^>]*edit_ssl\.cgi.*?</a></summary>.*?)</details>!s;
	like($details, qr!>panel\.example\.org</a></summary>.*\*\.example\.org.*<br.*ALIAS\.example\.org.*192\.0\.2\.1!s,
		'certificate link expands to all other DNS names and IP addresses');
	is(scalar(() = $details =~ /(?:panel|alias)\.example\.org/ig), 2,
		'common name and repeated alternatives appear only once');
	}

# Even modules that advertise a renewal limit only supply schedules.
make_path("$conf/usermin", "$tmp/usermin");
write_text("$conf/usermin/config", "usermin_dir=$tmp/usermin\n");
write_text("$tmp/usermin/miniserv.conf", "root=$tmp/usermin\n");
write_text("$conf/webmin.acl", "admin: acme webmin usermin site-a site-b empty\n");
my $overview = run_cgi('admin');
my ($schedules) = $overview =~ /id='div_renewals'(.*?)id='div_requests'/s;
my @tables = ($schedules // '') =~ m{(<table\b.*?</table>)}sg;
is(scalar(@tables), 1, 'one renewal table across all services and modules');
like($tables[0], qr/<table\b[^>]*data-sortable=['"]1['"]/, 'renewals use DataTables');
like($tables[0], qr{<thead>.*?>Product<.*?>Certificate<}s, 'renewals identify the product');
my ($body) = $tables[0] =~ m{<tbody>(.*?)</tbody>}s;
ok($body && $body !~ /<td\b(?![^>]*\bvertical-align-top\b)/,
	'expanded hostnames keep every renewal cell at the top');
ok($body && $body !~ /<td\b(?![^>]*\bnowrap\b)/,
	'opening a certificate keeps the other values on one line');
like($body, qr/<td [^>]*data-order="site-a\.example\.org"[^>]*>\s*<details class="inline">/,
	'names expand below the primary name and sort by that name');
like($body, qr/data-order="384"[^>]*>384 bits/, 'key sizes sort numerically');
like($tables[0], qr/data-order-fixed='\[0,"asc"\]'/, 'DataTables keeps the product groups fixed');
like($tables[0], qr/data-column-defs='\[\{"targets":0,"orderable":false\}\]'/,
	'Product has no independent sort control');
my @services = $body =~ m{<tr\b[^>]*>\s*<td\b[^>]*data-order="([^"]*)"[^>]*>\s*([^<]+)</td>}g;
is_deeply(\@services, ['0 test site-b', 'Test site-b', '0 test site-b', 'Test site-b',
	'0 zulu', 'Zulu', '1', 'Webmin', '2', 'Usermin'],
	'services use displayed names A-Z, then Webmin and Usermin even after Zulu');
like($body, qr/soon\.example\.org.*site-b\.example\.org/s, 'earliest expiry first within a module');
like($body, qr/data-order="$start"[^>]*>In 1 day&nbsp;<sup class="ui_help" aria-label="From [^"\n]*\d+:\d+[^"\n]*\nRetries may delay renewal\."/,
	'renewal window sorts by timestamp and shows module guidance below the exact date');
like($body, qr/data-order="$expiry"[^>]*>In 2 days&nbsp;<sup class="ui_help" aria-label="[^"]*\d+:\d+/,
	'expiry sorts by timestamp and shows a relative date with the exact time in help');
like($body, qr/data-order="$last"[^>]*>3 hours ago&nbsp;<sup class="ui_help" aria-label="[^"]*\d+:\d+/,
	'last attempt sorts by timestamp and shows a relative date with the exact time in help');
like($tables[0], qr/Renewal email/, 'visible modules can expose a renewal email policy');
like($tables[0], qr!site-a\.example\.org</a></summary>.*\*\.site-a\.example\.org.*alias\.site-a\.example\.org</span></details>!s,
	'expanded names come from the module owning the certificate');
like($tables[0], qr/site-a\.example\.org.*ECDSA.*384 bits.*On failure.*Also to master administrator/s,
	'key details and failure notifications come from the module');
like($tables[0], qr/site-b\.example\.org.*Never/s, 'disabled renewal email is explicit');
is(scalar(() = $tables[0] =~ /Also to master administrator/g), 1, 'no administrator copy when email is disabled');
unlike($schedules, qr/Test empty|Manage .* providers|edit_newacmes/, 'no empty sections or provider links');
unlike($overview, qr/Module Renewals|section=renewal/, 'module renewal policies stay with their owners');
like($tables[0], qr!href="\.\./site-a/cert\.cgi\?dom=123&amp;mode=lets"!,
	'module link keeps both query parameters');
unlike($tables[0], qr/\bui_link\b/, 'expandable names have no button styling');
like($overview, qr/site-b\.example\.org/, 'second module supplies its own schedule');
unlike($overview, qr/private\.example\.org/, 'schedules from unavailable modules stay private');
foreach my $source (qw(site-a site-b site-b_renew)) {
	write_text("$tmp/var/modules/acme/requests",
		"1797279820\t$source\tweb\tproduction\tok\t1\trequest.example.org\n");
	my $html = run_cgi('admin');
	is($html =~ /request\.example\.org/ ? 1 : 0, $source eq 'site-a' ? 1 : 0,
		"request history respects the module grant for $source");
	}
like(run_cgi('admin', 'edit.cgi', {section => 'renewal'}), qr/do not have permission/,
	'old renewal editor is unavailable');
my $prior = read_text("$conf/acme/config");
like(run_cgi('admin', 'save.cgi', {section => 'renewal', 'renewal_days_site-a' => 7}),
	qr/do not have permission/, 'old renewal submissions are rejected');
is(read_text("$conf/acme/config"), $prior, 'module settings stay unchanged');

# Web validation rejects wildcard names before contacting the provider.
my $result = run_cgi('admin', 'letsencrypt.cgi', {
	dom => '*.example.org', webroot_mode => 2, webroot => $tmp,
	size_def => 1, renew_def => 1 });
like($result, qr!<tt class="ui--tt">\*\.example\.org</tt>!, 'formatted request hostname');
like($result, qr!<tt class="ui--tt">\Q$tmp\E</tt>!, 'formatted website directory');
like($result, qr/Wildcard hostname/, 'request stops at local validation');
like(read_text("$tmp/var/modules/acme/requests"), qr/\A[^\n]*\*\.example\.org\n\z/,
	'Webmin records just one attempt under the saved limit');

# A failed schedule update must leave the existing job and history alone.
my $job = "$conf/webmincron/crons/100.cron";
my $old_job = read_text($job);
my $attempts = read_text("$tmp/var/modules/acme/requests");
rename("$conf/webmin/config", "$conf/webmin/config.old") or die $!;
my $save_error = run_cgi('admin', 'letsencrypt.cgi', {
	dom => 'panel.example.org', webroot_mode => 2, webroot => $tmp,
	size_def => 1, renew_def => 1, save => 1 });
rename("$conf/webmin/config.old", "$conf/webmin/config") or die $!;
like($save_error, qr/Failed to save renewal settings.*Could not read the current Webmin configuration/s,
	'schedule error identifies the failed operation and its cause');
unlike($save_error, qr/Failed to request certificate/, 'saving a schedule does not request a certificate');
is(read_text($job), $old_job, 'existing renewal job is unchanged');
is(read_text("$tmp/var/modules/acme/requests"), $attempts, 'no extra attempt recorded');

# Log access is independent of which modules supply schedules.
my $viewer = 'allmanual_form.cgi';
my $search_cgi = 'search_logs.cgi';
like($overview, qr/allmanual_form\.cgi/, 'a hidden module does not hide the log viewer');
like(run_cgi('admin', $viewer), qr/View Logs/, 'a hidden module allows direct log access');
like(run_cgi('admin', $search_cgi, {q => 'test'}), qr/"matches"/,
	'a hidden module allows log searches');
my $all = 'acme webmin site-a site-b private empty';
write_text("$conf/webmin.acl", "admin: $all\nreader: $all\neditor: $all\n");
foreach my $user (qw(reader editor)) {
	like(run_cgi($user, $viewer), qr/do not have permission/, "$user cannot read client logs");
	like(run_cgi($user, $search_cgi, {q => 'test'}), qr/do not have permission/,
		"$user cannot search client logs");
	}
write_text("$conf/webmin/admin.acl", "disallow=ssl\n");
like(run_cgi('admin', $viewer), qr/do not have permission/, 'SSL permissions also apply to logs');
like(run_cgi('admin', $search_cgi, {q => 'test'}), qr/do not have permission/,
	'SSL permissions also apply to log searches');
write_text("$conf/webmin/admin.acl", "");
my $logs = "$tmp/client logs";
make_path($logs);
like(run_cgi('admin', 'save.cgi', {%$updated, log_dir => $logs}), qr/saved=1/, 'saves a custom directory');
is(edit_form('history')->{'log_dir'}, $logs, 'reads the saved directory back');
like(run_cgi('admin', $viewer), qr/No readable ACME logs/, 'empty log directory');
write_text("$logs/letsencrypt.log.1", "previous run\n");
write_text("$logs/acme.log-20261215", "dated log\n");
write_text("$logs/certbot.log", "other client\n");
write_text("$logs/other.log", "unrelated\n");
symlink("$logs/other.log", "$logs/acme.log") or die $!;
my $line = "2026-12-15 01:02:06,103:INFO:certbot._internal.log:Requesting a certificate for logs.example.org\n";
write_text("$logs/letsencrypt.log", $line."diagnostic </textarea>\nArguments: hidden-value\n");
utime(time(), time()+10, "$logs/letsencrypt.log");
my $index = run_cgi('admin');
like($index, qr/allmanual_form\.cgi/, 'the viewer icon is available');
like($index, qr/Requesting a certificate for logs\.example\.org/, 'recent events use the same directory');
my $view = run_cgi('admin', $viewer);
like($view, qr{<label\b[^>]*for="file"[^>]*>Log file</label>\s*<select\b[^>]*id="file"},
	'the Log file label is associated with the file selector');
like($view, qr{<select[^>]*name="file".*?</form>.*?<textarea[^>]*name="data"[^>]*readonly}s,
	'read-only editor is separate from the file selector');
like($view, qr/diagnostic &lt;\/textarea&gt;/, 'newest log is opened and escaped');
like(run_cgi('admin', $viewer, {log_search => 'diagnostic'}, 'POST'),
	qr/<textarea\b[^>]*readonly/, 'the viewer always returns HTML');
unlike($view, qr/hidden-value|save\.cgi|other\.log|value="acme\.log"/, 'no save, arguments or unrelated files');
like(run_cgi('admin', $viewer, {file => 'letsencrypt.log.1'}), qr/previous run/, 'opens numbered rotations');
like(run_cgi('admin', $viewer, {file => 'acme.log-20261215'}), qr/dated log/, 'opens dated rotations');
like(run_cgi('admin', $viewer, {file => 'certbot.log', data => 'replacement'}), qr/other client/,
	'selecting a file cannot edit the log');
is(read_text("$logs/certbot.log"), "other client\n", 'log contents unchanged');
require JSON::PP;
my $search = sub {
	my ($query) = @_;
	my $response = run_cgi('admin', $search_cgi, {q => $query, file => 'other.log'});
	my ($json) = $response =~ m{Content-type: application/json.*?\r?\n\r?\n(.*)}is;
	return JSON::PP::decode_json($json);
	};
is_deeply($search->(' ')->{'matches'}, [], 'blank searches return no matches');
is_deeply($search->('DIAGNOSTIC')->{'matches'},
	[['letsencrypt.log', ['diagnostic &lt;/textarea&gt;', 2]]], 'returns an escaped preview and line number');
is_deeply($search->('hidden-value')->{'matches'}, [], 'search hides command arguments');
is_deeply($search->('unrelated')->{'matches'}, [], 'search ignores supplied paths and symlinks');
SKIP: {
	skip 'gzip or gunzip unavailable', 4
		if system('command -v gzip >/dev/null && command -v gunzip >/dev/null');
	write_text("$logs/certbot.log.2", "first line\nArguments: hidden-value\nArchive [a+b] & more\n");
	system('gzip', "$logs/certbot.log.2") == 0 or die 'gzip failed';
	write_text("$logs/letsencrypt.log.3.gz", "broken archive");
	my $result = $search->('[a+b] &');
	is_deeply($result->{'matches'}, [['certbot.log.2.gz', ['Archive [a+b] &amp; more', 3]]],
		'searches decompressed logs using literal text');
	like($result->{'notice'}, qr/skipped/, 'unreadable archive reported without losing other matches');
	my ($name, $hit) = @{$result->{'matches'}->[0]};
	my $linked = run_cgi('admin', $viewer, {file => $name, editor_line => $hit->[1]});
	like($linked, qr/readonly[^>]*>first line\n\[redacted\]\nArchive \[a\+b\] &amp; more/,
		'opening the match reads the same redacted archive');
	is_deeply($search->('hidden-value')->{'matches'}, [], 'archive search also respects redaction');
	}
foreach my $name ('../letsencrypt.log', 'other.log', 'acme.log', "$logs/certbot.log") {
	like(run_cgi('admin', $viewer, {file => $name}), qr/selected ACME log is unavailable/,
		"rejects unlisted file $name");
	}
# Exercise the real Webmin Users form and its save handler.
make_path("$conf/acl");
write_text("$conf/acl/admin.acl", "mode=2\nmods=acme\n");
write_text("$conf/webmin.acl", "admin: $all acl\nreader: $all\neditor: $all\nlimited: $all\n");
like(run_cgi('admin', 'edit_user.cgi'), qr/name="mod"[^>]*value="acme"/, 'ACME offered to ordinary users');
unlike(run_cgi('admin', 'edit_user.cgi', {safe => 1}), qr/name="mod"[^>]*value="acme"/,
	'ACME omitted from safe modules');
my $acl_page = run_cgi('admin', 'edit_acl.cgi', {mod => 'acme', user => 'reader'});
like($acl_page, qr/Can edit module configuration\?.*?name="noconfig".*?value="0".*?Yes.*?name="noconfig".*?value="1".*?No/s,
	'standard configuration permission uses Yes for 0 and No for 1');
my @rights = qw(noconfig view requests logs edit_dns_wait edit_provider edit_keys edit_history
		edit_log_dir edit_timer edit_client edit_hooks);
foreach my $key (@rights) {
	my ($selected) = $acl_page =~ /<input\b(?=[^>]*name="\Q$key\E")(?=[^>]*\bchecked\b)[^>]*value="([01])"/;
	is($selected, $key =~ /^(view|requests)$/ ? 1 : 0, "legacy reader default for $key");
	}

# Store the choices through Webmin Users and check the effective saved ACL.
sub grant
{
my ($user, @allow) = @_;
my %options = map { $_ => 0 } @rights;
$options{$_} = 1 foreach (@allow);
delete $options{'edit_hooks'} unless ($options{'edit_hooks'});
my $result = run_cgi('admin', 'save_acl.cgi', { _acl_user => $user, _acl_mod => 'acme', %options });
like($result, qr/Location:/i, "Webmin Users saved @allow for $user");
my %saved = read_text("$conf/acme/$user.acl") =~ /^(\w+)=([01])$/mg;
is_deeply(\%saved, { edit => 0, edit_hooks => 0, %options }, 'only selected rights are granted');
}

grant('reader', 'view');
my $failed_at = time() - 600;
write_text("$tmp/var/modules/acme/requests",
	"$failed_at\trenew\tweb\tproduction\tdns\t14\tpanel.example.org\n");
my $schedule = run_cgi('reader', 'index.cgi', {tab => 'requests'});
like($schedule, qr/Renewal schedules.*site-b\.example\.org/s, 'schedule-only access');
my ($webmin_row) = $schedule =~ m{(panel\.example\.org.*?</tr>)}s;
like($webmin_row, qr/Failed.*data-order="$failed_at"/s,
	'Webmin shows the failed renewal and last attempt without request history access');
unlike($schedule, qr/Recent requests|allmanual_form|edit\.cgi\?section=|timer\.cgi|Certbot version/,
	'no other activity, settings, timers or client version');
grant('reader', 'requests');
my $history_only = run_cgi('reader');
like($history_only, qr/Recent requests/, 'history only');
unlike($history_only, qr/Renewal schedules|allmanual_form|logs\.example\.org/, 'no schedules or client events');
grant('reader', 'logs');
my $logs_only = run_cgi('reader');
like($logs_only, qr/allmanual_form\.cgi/, 'logs are independent of settings access');
unlike($logs_only, qr/Recent requests|Renewal schedules|edit\.cgi\?section=/, 'only the viewer is offered');
like(run_cgi('reader', $search_cgi, {q => 'diagnostic'}), qr/"matches".*diagnostic/s,
	'read-only log search');
write_text("$conf/webmin/reader.acl", "disallow=ssl\n");
like(run_cgi('reader', $viewer), qr/do not have permission/, 'log-only users still need SSL access');
unlike(run_cgi('reader', 'edit_ssl.cgi', {mode => 'lets'}), qr!href=['"]\.\./acme/!, 'no unusable shortcut');
write_text("$conf/webmin/reader.acl", "");

grant('editor', qw(edit_dns_wait edit_history));
my $delegated = run_cgi('editor');
like($delegated, qr/section=client.*section=history/s, 'only partially editable forms are offered');
unlike($delegated, qr/section=(provider|keys|hooks)|allmanual_form|install_pack/, 'other options are hidden');
my $dns = edit_form('client', 'editor');
ok(exists($dns->{'dns_wait'}) && !exists($dns->{'cmd'}), 'DNS only');
my $limits = edit_form('history', 'editor');
ok(exists($limits->{'events_limit'}) && !exists($limits->{'log_dir'}), 'limits only');
my $original = read_text("$conf/acme/config");
like(run_cgi('editor', 'edit.cgi', {section => 'hooks'}), qr/do not have permission/, 'request commands denied');
like(run_cgi('editor', 'save.cgi', $hooks), qr/do not have permission/, 'command changes denied');
is(read_text("$conf/acme/config"), $original, 'denied form leaves settings unchanged');
like(run_cgi('editor', 'save.cgi', {%$dns, dns_wait => 75, cmd => ''}), qr/saved=1/, 'save delegated delay');
like(run_cgi('editor', 'save.cgi', {%$limits, events_limit => 42, log_dir => ''}), qr/saved=1/, 'save delegated limits');
my $again = edit_form('client');
is($again->{'cmd'}, $client->{'cmd'}, 'unchanged client command');
is($again->{'dns_wait'}, 75, 'delay persisted');
my $policy = edit_form('history');
is($policy->{'log_dir'}, $logs, 'unchanged log directory');
is($policy->{'events_limit'}, 42, 'event limit persisted');
grant('editor', qw(edit_client edit_log_dir));
is_deeply(edit_form('client', 'editor'), {section => 'client', cmd => $client->{'cmd'}}, 'client command only');
is_deeply(edit_form('history', 'editor'), {section => 'history', log_dir => $logs}, 'directory only');
write_text("$conf/editor.acl", "readonly=1\n");
like(run_cgi('editor', 'save.cgi', $client), qr/do not have permission/, 'global read-only applies');
write_text("$conf/editor.acl", "");

# Disable configuration, reopen the ACL and change only that switch back.
grant('editor', qw(noconfig view edit_keys));
my $blocked = run_cgi('editor');
like($blocked, qr/Renewal schedules/, 'disabling configuration preserves schedule access');
unlike($blocked, qr/edit\.cgi\?section=/, 'configuration links are hidden');
like(run_cgi('editor', 'edit.cgi', {section => 'keys'}), qr/do not have permission/, 'noconfig applies');
like(run_cgi('editor', 'save.cgi', $keys), qr/do not have permission/, 'noconfig blocks saves');
my $reopened = run_cgi('admin', 'edit_acl.cgi', {mod => 'acme', user => 'editor'});
my @selected = grep {
	$reopened =~ /<input\b(?=[^>]*name="\Q$_\E")(?=[^>]*\bchecked\b)[^>]*value="1"/
	} @rights;
is_deeply(\@selected, [qw(noconfig view edit_keys)], 'the ACL form retains individual grants');
grant('editor', grep { $_ ne 'noconfig' } @selected);
like(run_cgi('editor', 'edit.cgi', {section => 'keys'}), qr/name="algo"/, 'key editing restored');
like(run_cgi('editor', 'edit.cgi', {section => 'hooks'}), qr/do not have permission/, 'commands remain denied');
write_text("$conf/limited.acl", "negative=1\n");
write_text("$conf/acme/limited.acl", "");
like(run_cgi('limited'), qr/do not have permission/, 'negative defaults deny access');
like(run_cgi('admin', 'save.cgi', {%$updated, log_dir => ''}), qr/saved=1/, 'clears custom directory');
is(edit_form('history')->{'log_dir'}, '/var/log/letsencrypt', 'empty directory restores the default');

# Exercise the systemd ACL and command builders without touching the VM's timers.
make_path("$root/systemd", "$conf/systemd");
foreach my $file (qw(module.info defaultacl)) {
	write_text("$root/systemd/$file", read_text("$source/systemd/$file"));
	}
write_text("$root/systemd/systemd-lib.pl", "do '$source/systemd/systemd-lib.pl' or die \$@;\n".<<'PERL');
no warnings 'redefine';
*reload_manager = sub { };
*backquote_logged = sub {
	my ($cmd) = @_;
	$cmd =~ s/\\//g;
	my $dir = $ENV{'WEBMIN_CONFIG'}."/systemd";
	$? = 0;
	return read_file_contents("$dir/$1") || "LoadState=not-found\n"
		if ($cmd =~ /^systemctl show .* (\S+\.timer) /);
	open(my $fh, '>>', "$dir/actions") or die $!;
	print $fh "$cmd\n";
	close($fh);
	$? = -f "$dir/fail" ? 256 : 0;
	return "";
	};
1;
PERL
write_text("$conf/webmin.acl", "admin: $all acl systemd\neditor: $all systemd\nreader: $all systemd\n");
my $actions = "$conf/systemd/actions";
my $unit = 'certbot-renew.timer';
my $start_timer = {timer => $unit, action => 'start'};
my $enable_timer = {timer => $unit, "boot_$unit" => 1};
grant('editor', 'edit_timer');
unlike(run_cgi('admin'), qr/timer\.cgi/, 'no timer controls without a timer');
write_text("$conf/systemd/$unit", "LoadState=loaded\nUnitFileState=disabled\nActiveState=inactive\n");
my $timer_page = run_cgi('editor');
like($timer_page, qr/action='timer\.cgi'.*?method='post'.*?Start Certbot Renewal Timer/s,
	'timer-only access offers start via POST');
like($timer_page, qr/name="boot_certbot-renew.timer" value="0" checked/, 'boot setting is independent');
unlike($timer_page, qr/edit\.cgi\?section=|Stop Certbot/, 'only available timer controls are shown');
unlike(run_cgi('reader'), qr/timer\.cgi/, 'viewing requests does not grant timer access');
like(run_cgi('reader', 'timer.cgi', $start_timer), qr/do not have permission/, 'ACME permission required');
write_text("$conf/editor.acl", "readonly=1\n");
like(run_cgi('editor', 'timer.cgi', $start_timer), qr/do not have permission/, 'read-only blocks timer changes');
write_text("$conf/editor.acl", "");
grant('editor', qw(noconfig edit_timer));
like(run_cgi('editor', 'timer.cgi', $start_timer), qr/do not have permission/, 'noconfig blocks timer changes');
grant('editor', 'edit_timer');
like(run_cgi('editor', 'timer.cgi', $start_timer, 'GET'), qr/do not have permission/, 'timer requires POST');
like(run_cgi('editor', 'timer.cgi', {timer => 'other.timer', action => 'start'}),
	qr/do not have permission/, 'cannot target another unit');
like(run_cgi('editor', 'timer.cgi', {timer => $unit, "boot_$unit" => 'bad'}),
	qr/do not have permission/, 'invalid radio value cannot disable the timer');
write_text("$conf/systemd/editor.acl", "start=0\nboot=0\n");
like(run_cgi('editor', 'timer.cgi', $start_timer), qr/do not have permission/, 'systemd start denied');
like(run_cgi('editor', 'timer.cgi', $enable_timer), qr/do not have permission/, 'systemd boot change denied');
write_text("$conf/systemd/editor.acl", "");
ok(!-e $actions, 'viewing the page and denied actions leave timers unchanged');
like(run_cgi('editor', 'timer.cgi', $start_timer), qr/Location:/, 'start timer');
like(run_cgi('editor', 'timer.cgi', $enable_timer), qr/Location:/, 'enable at boot');
write_text("$conf/systemd/$unit", "LoadState=loaded\nUnitFileState=enabled\nActiveState=active\n");
like(run_cgi('editor'), qr/Stop Certbot Renewal Timer.*?name="boot_certbot-renew.timer" value="1" checked/s,
	'active timer shows stop and the current startup setting');
like(run_cgi('editor', 'timer.cgi', {timer => $unit, action => 'stop'}), qr/Location:/, 'stop timer');
like(run_cgi('editor', 'timer.cgi', {timer => $unit, "boot_$unit" => 0}), qr/Location:/, 'disable at boot');
write_text("$conf/systemd/$unit", "LoadState=not-found\n");
write_text("$conf/systemd/certbot.timer", "LoadState=masked\nUnitFileState=masked\nActiveState=inactive\n");
my $masked = run_cgi('editor');
like($masked, qr/Unmask Certbot Renewal Timer/, 'masked timer offers explicit unmasking');
unlike($masked, qr/Start Certbot|Start at boot/, 'no implicit unmasking');
my $unmask = {timer => 'certbot.timer', action => 'unmask'};
write_text("$conf/systemd/editor.acl", "mask=0\n");
like(run_cgi('editor', 'timer.cgi', $unmask), qr/do not have permission/, 'systemd mask permission required');
write_text("$conf/systemd/editor.acl", "");
like(run_cgi('editor', 'timer.cgi', $unmask), qr/Location:/, 'unmask timer');
is_deeply([read_text($actions) =~ /^systemctl (\w+ \S+)/mg],
	[ "start $unit", "enable $unit", "stop $unit", "disable $unit", "unmask certbot.timer" ],
	'each action changes only the requested timer setting');
write_text("$conf/systemd/fail", "1\n");
like(run_cgi('editor', 'timer.cgi', $unmask), qr/Could not update certbot.timer/, 'systemd failure reported');

# Exercise the package form without submitting it or installing a package.
grant('reader', 'view');
make_path("$conf/software");
write_text("$conf/software/config", "package_system=debian\nupdate_system=apt\n");
write_text("$conf/webmin.acl", "admin: acme webmin software\nreader: acme webmin software\n");
unlike(run_cgi('admin'), qr/install_pack\.cgi/, 'installed client needs no package prompt');
write_text("$conf/acme/config", "letsencrypt_cmd=$tmp/missing\n");
my ($warning) = run_cgi('admin') =~ m{ui_alert_box alert alert-warning.*?ui_alert_body['"]>(.*?)</div>}s;
like($warning, qr{<form\b[^>]*install_pack\.cgi.*?value="certbot".*?Install Now.*?</form>}s,
	'warning contains the Certbot installation form');
unlike(run_cgi('reader'), qr/install_pack\.cgi|The configured client|No ACME client|Built-in ACME client/,
	'schedule-only users see no client warnings or installation prompt');
write_text("$conf/software/config", "package_system=debian\nupdate_system=*\n");
unlike(run_cgi('admin'), qr/ui_alert_box alert alert-warning|install_pack\.cgi/,
	'no empty installation warning when package installation is unavailable');
done_testing();
