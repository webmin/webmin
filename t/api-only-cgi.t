#!/usr/bin/perl
# Test API access and referrer checks in init_config() with a temporary configuration.
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Copy qw(copy);
use FindBin;
use Cwd qw(abs_path);
use IPC::Open3;
use Symbol qw(gensym);

my $root = abs_path("$FindBin::Bin/..");
my $dir = tempdir(TMPDIR => 1, CLEANUP => 1);
mkdir("$dir/var") or die $!;
# Root cleanup must not create the lock parent and reset the child exit status.
mkdir("$dir/var/locks") or die $!;
mkdir("$dir/acl") or die $!;

# write_fixture(name, content): write only inside the temporary configuration.
sub write_fixture
{
my ($name, $content) = @_;
open(my $fh, '>', "$dir/$name") or die $!;
print $fh $content;
close($fh) or die $!;
}
write_fixture('config', "os_type=generic-linux\nos_version=0\nlang=en\n".
	"tempdir=$dir/tmp\nrelative_redir=1\n");
write_fixture('miniserv.conf', "root=$root\n");
write_fixture('webmin.acl', "api: acl\nordinary: acl\n");
write_fixture('api.acl', "api_only=virtual-server/remote.cgi\nrpc=1\n");
write_fixture('ordinary.acl', "rpc=1\n");
write_fixture('fixture.pl', <<'PERL');
use WebminCore;
my ($root, $endpoint, $bypass) = @ARGV;
$0 = $root.($ENV{'SCRIPT_NAME'} || '/acl/index.cgi');
$main::allow_api_only = $endpoint;
$main::allow_rpc_only = 1;
$main::no_acl_check = $bypass;
init_config();
print "ENTRY_REACHED rpc=", webmin_user_can_rpc(), "\n";
PERL

my $server_root = $root;
my $script = '/acl/index.cgi';

# request(user, endpoint, [bypass], [cli], [base-user])
# Run the same CGI initialization in a fresh process and capture its response.
sub request
{
my ($user, $endpoint, $bypass, $cli, $base) = @_;
local %ENV = %ENV;
delete @ENV{qw(FOREIGN_MODULE_NAME FOREIGN_ROOT_DIRECTORY
	FOREIGN_MODULE_SEC_CHECK REMOTE_USER_PROTO SERVER_PORT)};
@ENV{qw(WEBMIN_CONFIG WEBMIN_VAR SERVER_ROOT REMOTE_USER BASE_REMOTE_USER
	MINISERV_CONFIG)} =
	($dir, "$dir/var", $server_root, $user, $base || $user, "$dir/miniserv.conf");
if ($cli) {
	# Local commands must keep their existing behavior.
	delete @ENV{qw(SCRIPT_NAME REQUEST_METHOD)};
	}
else {
	# Exercise the normal HTTP entry checks, including the standard error page.
	$ENV{'SCRIPT_NAME'} = $script;
	$ENV{'REQUEST_METHOD'} = 'GET';
	}
my $err = gensym();
my $pid = open3(my $in, my $out, $err, $^X, "-I$root",
	"$dir/fixture.pl", $root, $endpoint || '', $bypass || 0);
close($in);
my $response = do { local $/; <$out> };
my $errors = do { local $/; <$err> };
waitpid($pid, 0);
return ($? >> 8, $response, $errors);
}

# Other entry scripts and unrelated bypass flags cannot opt into this API.
foreach my $case (
	[ 'api', '', 0 ],
	[ 'api', 'other/api.cgi', 0 ],
	[ 'api', '', 1 ],
	[ 'mapped', '', 0, 0, 'api' ]) {
	my ($exit, $out, $err) = request(@$case);
	ok($exit, 'API account is rejected before the page runs');
	unlike($out, qr/ENTRY_REACHED/, 'page body did not execute');
	like($out, qr/This account can only use its assigned API/,
		'reports the API restriction') or diag($err);
	}

my ($exit, $out, $err) = request('api', 'virtual-server/remote.cgi');
is($exit, 0, 'declared API entry script is allowed') or diag($err);
like($out, qr/ENTRY_REACHED rpc=0/, 'API account cannot use general RPC');
($exit, $out, $err) = request('ordinary', '');
is($exit, 0, 'ordinary account is allowed') or diag($err);
like($out, qr/ENTRY_REACHED rpc=1/, 'ordinary RPC permission is retained');
($exit, $out, $err) = request('api', '', 0, 1);
is($exit, 0, 'CLI initialization is unchanged') or diag($err);
like($out, qr/ENTRY_REACHED/, 'CLI body executes');

# Check image requests with a full Referer URL or just the origin.
$script = '/acl/edit_user.cgi';
for my $case (
	[ 'image', 'same-origin', '/mailboxes/view_mail.cgi?idx=0', 0 ],
	[ 'image', 'same-origin', '/prefix/mailbox/reply_mail.cgi', 0 ],
	[ 'image', 'cross-site', '/', 0 ],
	[ '', '', '/mailbox/print_mail.cgi', 0 ],
	[ '', '', '/', 0 ],
	[ 'image', 'same-origin', '/man/view_doc.cgi', 1 ],
	[ 'document', 'same-origin', '/mailboxes/view_mail.cgi', 1 ],
	[ 'document', 'cross-site', '/', 0 ],
	[ 'document', 'cross-site', '/mailbox/detach.cgi/page.html', 0 ],
	[ '', '', '/mailboxes/list_mail.cgi', 1 ]) {
	my ($dest, $site, $path, $allow) = @$case;
	local $ENV{'HTTP_ACCEPT'} = 'image/webp,image/*,*/*;q=0.8';
	local @ENV{qw(HTTP_HOST HTTP_REFERER HTTP_SEC_FETCH_DEST HTTP_SEC_FETCH_SITE)} =
		('example.test', "http://example.test$path", $dest, $site);
	my (undef, $page) = request('ordinary', '');
	like($page, $allow ? qr/ENTRY_REACHED/ : qr/Security Warning/,
	     "request from $path (Sec-Fetch-Site='$site', Sec-Fetch-Dest='$dest')");
	}

# A theme can save the target before Webmin redirects to the root. Use a
# different trigger from Authentic Theme so this tests the theme's declaration.
mkdir("$dir/navigation") or die $!;
mkdir("$dir/lang") or die $!;
copy("$root/lang/en", "$dir/lang/en") or die $!;
write_fixture('miniserv.conf', "root=$root\nextraroot_0=$dir\n");
write_fixture('navigation/theme.info', "spa=1\nnomodcall=reload=1\n");
write_fixture('navigation/child.pl', "use WebminCore;\ninit_config();\n1;\n");
write_fixture('navigation/theme.pl', <<'PERL');
# Real themes can load modules that call init_config() again.
foreign_require('navigation', 'child.pl');
print "Module loaded\n";
sub theme_save_navigation
{
print "Saved: $_[0]\n";
}
1;
PERL
$server_root = $dir;
$script = '/acl/index.cgi';
local @ENV{qw(THEME_DIRS REQUEST_URI HTTP_HOST HTTP_REFERER)} =
	('navigation', "$script?tab=users&reload=1", 'example.test',
	 'http://example.test/mailboxes/view_mail.cgi');

(undef, $out) = request('ordinary', '');
like($out, qr{^Location: /\r?$}m, 'theme without a save hook still redirects');
unlike($out, qr/Saved:|ENTRY_REACHED/, 'no module call when only the trigger is declared');
write_fixture('navigation/config', "functions=theme.pl\n");

for my $case (
	[ 'image', '*/*', 0 ],
	[ '', 'image/webp,image/*,*/*;q=0.8', 0 ],
	[ 'document', 'text/html', 1 ],
	[ '', 'text/html', 1 ]) {
	my ($dest, $accept, $save) = @$case;
	local @ENV{qw(HTTP_SEC_FETCH_DEST HTTP_ACCEPT)} = ($dest, $accept);
	my ($exit, $page, $err) = request('ordinary', '');
	is($exit, 0, 'request completed') or diag($err);
	if ($save) {
		like($page, qr/^Module loaded$/m, 'nested module finished loading before the redirect');
		like($page, qr{^Saved: \Q$ENV{'REQUEST_URI'}\E$}m, 'passes the full local URL');
		like($page, qr{^Location: /\r?$}m, 'navigation redirects to the root');
		unlike($page, qr/ENTRY_REACHED/, 'redirect stops before the page runs');
		}
	else {
		unlike($page, qr/Saved:|Location:/, 'images cannot trigger navigation');
		like($page, qr/ENTRY_REACHED/, 'image request continues normally');
		}
	}
for my $case (
	[ '', $ENV{'REQUEST_URI'}, '' ],
	[ 'navigation', "$script?tab=users", '' ],
	[ 'navigation', $ENV{'REQUEST_URI'}, 'XMLHttpRequest' ],
	[ 'navigation', "$script?xhr=1&reload=1", '' ],
	[ 'navigation', "$script?pjax=1&reload=1", '' ]) {
	local @ENV{qw(THEME_DIRS REQUEST_URI HTTP_X_REQUESTED_WITH)} = @$case;
	my (undef, $page) = request('ordinary', '');
	like($page, qr/ENTRY_REACHED/, 'request without theme navigation runs normally');
	unlike($page, qr/Saved:|Location:/, 'no navigation request was saved');
	}
for my $referer ('http://other.test/', 'http://example.test/') {
	# A sandboxed page has the same host but the browser calls it another site.
	local $ENV{'HTTP_REFERER'} = $referer;
	local $ENV{'HTTP_SEC_FETCH_SITE'} = 'cross-site';
	for my $path ('/acl/index.cgi', '/acl/edit_user.cgi') {
		$script = $path;
		local $ENV{'REQUEST_URI'} = "$script?tab=users&reload=1";
		my (undef, $page) = request('ordinary', '');
		like($page, qr{^Saved: /acl/$}m, "only the module root is saved for an external link to $script");
		like($page, qr{^Location: /\r?$}m, 'nested initialization leaves the redirect to the original request');
		unlike($page, qr/ENTRY_REACHED/, 'external link stops before the page runs');
		}
	}
done_testing();
