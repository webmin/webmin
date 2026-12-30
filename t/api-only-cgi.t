#!/usr/bin/perl
# Test API access and referrer checks in init_config() with a temporary configuration.
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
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
	($dir, "$dir/var", $root, $user, $base || $user, "$dir/miniserv.conf");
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
	[ 'document', 'same-origin', '/mailboxes/view_mail.cgi', 1 ]) {
	my ($dest, $site, $path, $allow) = @$case;
	local $ENV{'HTTP_ACCEPT'} = 'image/webp,image/*,*/*;q=0.8';
	local @ENV{qw(HTTP_HOST HTTP_REFERER HTTP_SEC_FETCH_DEST HTTP_SEC_FETCH_SITE)} =
		('example.test', "http://example.test$path", $dest, $site);
	my (undef, $page) = request('ordinary', '');
	like($page, $allow ? qr/ENTRY_REACHED/ : qr/Security Warning/,
	     "request from $path (Sec-Fetch-Site='$site', Sec-Fetch-Dest='$dest')");
	}

# The theme opens a saved URL later, so an image in an email must not save one.
$script = '/acl/index.cgi';
for my $case (
	[ 'image', '*/*', 0 ],
	[ '', 'image/webp,image/*,*/*;q=0.8', 0 ],
	[ 'document', 'text/html', 1 ],
	[ '', 'text/html', 1 ]) {
	my ($dest, $accept, $count) = @$case;
	local @ENV{qw(REQUEST_URI SESSION_ID HTTP_HOST HTTP_REFERER HTTP_SEC_FETCH_DEST HTTP_ACCEPT)} =
		("$script?xnavigation=1", 'abcdef123456', 'example.test',
		 'http://example.test/mailboxes/view_mail.cgi', $dest, $accept);
	my ($exit, $page, $err) = request('ordinary', '');
	if ($count) {
		is($exit, 0, 'navigation request completed') or diag($err);
		like($page, qr{^Location: /\r?$}m, 'navigation redirects to the root');
		unlike($page, qr/ENTRY_REACHED/, 'redirect stops before the page runs');
		}
	my @saved = glob("$dir/tmp*/.theme_*");
	is(scalar(@saved), $count,
	   "saved URLs (Sec-Fetch-Dest='$dest', Accept='$accept')");
	unlink(@saved);
	}
done_testing();
