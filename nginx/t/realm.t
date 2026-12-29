#!/usr/bin/perl
# Check that Nginx realms are saved as a single auth_basic argument.

use strict;
use warnings;
use Test::More;
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Cwd qw(abs_path);

my $root = abs_path(File::Spec->catdir(dirname(__FILE__), '..', '..'));
my $tmp = abs_path(tempdir(CLEANUP => 1));
my $conf = "$tmp/nginx.conf";
make_path("$tmp/config/nginx", "$tmp/var");

sub write_text
{
my ($file, $text) = @_;
open(my $fh, '>', $file) or die "$file: $!";
print $fh $text;
close($fh) or die "$file: $!";
}

sub read_text
{
my ($file) = @_;
open(my $fh, '<', $file) or die "$file: $!";
local $/;
return <$fh>;
}

write_text("$tmp/config/config", "os_type=unix\nos_version=1\n");
write_text("$tmp/config/miniserv.conf", "root=$root\n");
write_text("$tmp/config/nginx/config",
	"nginx_config=$conf\nnginx_cmd=/bin/true\n");
my $start = "http {\n\tserver {\n\t\tlisten 80;\n\t}\n}\n";
write_text($conf, $start);
$ENV{'WEBMIN_CONFIG'} = "$tmp/config";
$ENV{'WEBMIN_VAR'} = "$tmp/var";
$ENV{'FOREIGN_MODULE_NAME'} = 'nginx';
$ENV{'FOREIGN_ROOT_DIRECTORY'} = $root;
$ENV{'REMOTE_USER'} = 'root';
unshift(@INC, $root);
require "$root/nginx/nginx-lib.pl";
{ no warnings 'once'; $main::error_must_die = 1; }

# save_realm(value)
# Save the realm in the server block and return any validation error.
sub save_realm
{
my ($value) = @_;
main::flush_config_cache();
main::unflush_file_lines($conf);
my $http = main::find("http", main::get_config());
my $server = main::find("server", $http);
eval { main::nginx_realm_parse("auth_basic", $server,
			       { 'auth_basic' => $value }) };
my $err = $@;
main::flush_config_file_lines() if (!$err);
return $err;
}

foreach my $bad ("x';autoindex on;#\"", "a\nb", "a\\") {
	(my $show = $bad) =~ s/[^ -~]/?/g;
	ok(save_realm($bad), "rejects realm '$show'");
	is(read_text($conf), $start, "rejecting '$show' leaves the config unchanged");
	}

foreach my $good ("Private", "Staff area", "Bob's files", "50% off; today",
		  "\$host; autoindex on", "Area \${host}", "a{", "a}", "'a",
		  "Say \"hi\"") {
	write_text($conf, $start);
	is(save_realm($good), '', "accepts realm '$good'");
	main::flush_config_cache();
	my $server = main::find("server", main::find("http", main::get_config()));
	is_deeply([ map { [ $_->{'name'}, @{$_->{'words'}} ] }
			@{$server->{'members'}} ],
		  [ [ "listen", "80" ], [ "auth_basic", $good ] ],
		  "reads back '$good' unchanged as a single auth_basic argument");
	}

done_testing();
