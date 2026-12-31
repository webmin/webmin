#!/usr/bin/perl
# Exercise the Custom Commands editor with a temporary module configuration.
use strict;
use warnings;
use Test::More;
use Cwd qw(abs_path);
use FindBin;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use IPC::Open2;

my $root = abs_path("$FindBin::Bin/..");
require "$root/t/test-lib.pl";
my $dir = abs_path(tempdir(CLEANUP => 1));
chmod(0755, $dir) or die $!;
make_path("$dir/var/locks", "$dir/custom", "$dir/home");
write_text("$dir/config", "os_type=generic-linux\nos_version=0\nlang=en\n".
	"tempdir=$dir/tmp\nrelative_redir=1\nlog=1\nlogfiles=1\n");
write_text("$dir/miniserv.conf", "root=$root\n");
write_text("$dir/webmin.acl", "editor: custom\n");
write_text("$dir/custom/editor.acl", "edit=0\ncmds=1\n");
chdir("$root/custom") or die $!;

# Open or save through the CGI as a user limited to this editor.
sub request
{
my ($path, $data, $mode) = @_;
my $save = defined($data);
my $script = $save ? 'save.cgi' : 'view.cgi';
$mode //= '';
write_text("$dir/custom/1.edit", "$dir/$path\nNotes\n\n\n$mode\n\n\n0\n0\n1\n\n");
local %ENV = (PATH => $ENV{'PATH'}, WEBMIN_CONFIG => $dir, WEBMIN_VAR => "$dir/var",
	SERVER_ROOT => $root, MINISERV_CONFIG => "$dir/miniserv.conf",
	REMOTE_USER => 'editor', SCRIPT_NAME => "/custom/$script",
	REQUEST_METHOD => $save ? 'POST' : 'GET', QUERY_STRING => $save ? '' : 'id=1',
	HTTP_HOST => 'webmin.test', HTTP_REFERER => 'http://webmin.test/custom/');
my $body = '';
if ($save) {
	$body = "--form\r\nContent-Disposition: form-data; name=\"id\"\r\n\r\n1\r\n".
		"--form\r\nContent-Disposition: form-data; name=\"data\"\r\n\r\n$data\r\n--form--\r\n";
	$ENV{'CONTENT_TYPE'} = 'multipart/form-data; boundary=form';
	$ENV{'CONTENT_LENGTH'} = length($body);
	}
my $pid = open2(my $out, my $in, $^X, $script);
print $in $body;
close($in);
local $/;
my $html = <$out>;
waitpid($pid, 0);
return $html;
}

write_text("$dir/notes", 'original');
symlink('notes', "$dir/editor.txt") or die $!;
like(request('$REMOTE_USER.txt'), qr/original/, 'reads through an administrator link in an expanded path');
request('$REMOTE_USER.txt', 'updated', 640);
is(read_text("$dir/notes"), 'updated', 'saves through that link');
ok(-l "$dir/editor.txt", 'keeps the link');
is((stat("$dir/notes"))[2] & 0777, 0640, 'applies the configured mode');
like(request('missing/file'), qr/<textarea/, 'shows an empty form when the folder is missing');

subtest 'Files in a user-owned directory' => sub {
	my ($uid, $gid) = (getpwnam('nobody'))[2,3];
	plan skip_all => 'root and nobody required' if ($> || !$uid);
	my $home = "$dir/home";
	chown($uid, $gid, $home) or die $!;
	like(request('home/plain', 'first'), qr/^Location:/m, 'creates a file');
	is((stat("$home/plain"))[4], $uid, 'the user owns the new file');
	like(request('home/plain'), qr/first/, 'reads it back');
	symlink('plain', "$home/own") or die $!;
	request('home/own', 'second');
	is(read_text("$home/plain"), 'second', 'saves through a user link');

	symlink('../notes', "$home/file") or die $!;
	symlink('..', "$home/folder") or die $!;
	symlink('home/folder', "$dir/editor") or die $!;
	for my $path (qw(home/file home/folder/notes $REMOTE_USER/notes)) {
		write_text("$dir/notes", 'private');
		chmod(0600, "$dir/notes") or die $!;
		my $page = request($path);
		like($page, qr/not allowed to edit/, "$path reports the denied read");
		unlike($page, qr/private|<textarea/, "$path shows neither the contents nor a blank editor");
		like(request($path, 'changed'), qr/Write to .* failed/, "$path reports the failed save");
		is(read_text("$dir/notes"), 'private', "$path leaves the file intact");
		}
	like(read_text("$dir/var/webmin.log"), qr{save\.cgi "save".* edit='[^']*/home/plain'}, 'the change is logged');
	my @diffs = map { read_text($_) } glob("$dir/var/diffs/*/*/*");
	ok((grep { /first/ } @diffs), 'the log includes the text that was saved');
	};
done_testing();
