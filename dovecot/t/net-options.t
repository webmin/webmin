#!/usr/bin/perl
# Checks that the networking page only reads and changes the global ssl and
# listen settings, and not the ones that belong to a single listener.

use strict;
use warnings;
use Test::More;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use IPC::Open3 ();

my $bindir = abs_path($0);
$bindir =~ s{/[^/]+$}{};
my $rootdir = abs_path("$bindir/../..") or die "rootdir: $!";
my $tmp = abs_path(tempdir(CLEANUP => 1));
my $confdir = "$tmp/etc";
my $vardir = "$tmp/var";
my $dovedir = "$tmp/dovecot";
make_path("$confdir/dovecot", "$vardir/modules", "$dovedir/conf.d");

# write_file(path, content)
# Creates a test file with the given content
sub write_file
{
my ($path, $data) = @_;
open(my $fh, ">", $path) or die "$path: $!";
print $fh $data;
close($fh) or die "$path: $!";
}

# read_file(path)
# Returns the contents of a file
sub read_file
{
my ($path) = @_;
open(my $fh, "<", $path) or die "$path: $!";
local $/;
my $data = <$fh>;
close($fh);
return $data;
}

write_file("$confdir/config", "os_type=generic-linux\nos_version=0\n");
write_file("$confdir/var-path", "$vardir\n");
write_file("$confdir/miniserv.conf", "root=$rootdir\n");
write_file("$confdir/webmin.acl", "root: dovecot\n");
write_file("$confdir/dovecot/config",
	   "dovecot=/bin/true\ndovecot_config=$dovedir/dovecot.conf\n");

# run_cgi(script, query-string)
# Runs one of the module's pages as root and returns its output
sub run_cgi
{
my ($script, $query) = @_;
local %ENV = ( %ENV,
	       WEBMIN_CONFIG => $confdir,
	       WEBMIN_VAR => $vardir,
	       REMOTE_USER => 'root',
	       BASE_REMOTE_USER => 'root',
	       REQUEST_METHOD => 'GET',
	       SERVER_ROOT => $rootdir,
	       SCRIPT_NAME => "/dovecot/$script",
	       QUERY_STRING => $query );
my $pid = IPC::Open3::open3(my $in, my $out, undef, $^X,
			    "$rootdir/dovecot/$script");
close($in);
local $/;
my $output = <$out> // '';
waitpid($pid, 0);
return $output;
}

# setup_config(main, master, ssl)
# Writes a config that is split up like in the Debian package
sub setup_config
{
my ($main, $master, $ssl) = @_;
write_file("$dovedir/dovecot.conf", $main."!include conf.d/*.conf\n");
write_file("$dovedir/conf.d/10-master.conf", $master);
write_file("$dovedir/conf.d/10-ssl.conf", $ssl);
}

# save_net(ssl, listen-mode)
# Submits the networking page
sub save_net
{
my ($ssl, $mode) = @_;
return run_cgi("save_net.cgi",
	       "protocols=imap&ssl=$ssl&listen_mode=$mode&listen=");
}

# selected(html, name)
# Returns the value of the selected radio button for some field
sub selected
{
my ($html, $name) = @_;
foreach my $tag ($html =~ /<input\b[^>]*>/gi) {
	next if ($tag !~ /\bname="\Q$name\E"/ || $tag !~ /\bchecked\b/);
	return $1 if ($tag =~ /\bvalue="([^"]*)"/);
	}
return undef;
}

chdir("$rootdir/dovecot") or die "chdir: $!";

# Listeners with the ssl option commented out, as in the default config
my $commented = <<'EOF';
service imap-login {
  inet_listener imaps {
    #port = 993
    #ssl = yes
  }
}
EOF
setup_config("", $commented, "ssl_min_protocol = TLSv1.2\n");
save_net("required", 0);
is(read_file("$dovedir/conf.d/10-master.conf"), $commented,
   'ssl is not added to a listener with a commented out option');
like(read_file("$dovedir/dovecot.conf"), qr/^ssl = required$/m,
     'ssl is added to the main config');
is(selected(run_cgi("edit_net.cgi", ""), "ssl"), "required",
   'saved ssl value is shown');

# Listeners with their own options
my $enabled = <<'EOF';
service imap-login {
  inet_listener imap {
    listen = 127.0.0.1
  }
  inet_listener imaps {
    ssl = yes
  }
}
EOF
setup_config("#listen = *, ::\n", $enabled, "ssl = no\n");
my $html = run_cgi("edit_net.cgi", "");
is(selected($html, "ssl"), "no", 'global ssl value is shown');
is(selected($html, "listen_mode"), 0, 'listen address is shown as default');

save_net("required", 2);
is(read_file("$dovedir/conf.d/10-master.conf"), $enabled,
   'options of the listeners are kept when saving');
is(read_file("$dovedir/conf.d/10-ssl.conf"), "ssl = required\n",
   'global ssl value is updated');
like(read_file("$dovedir/dovecot.conf"), qr/^#listen = \*, ::\nlisten = \*$/m,
     'global listen address is added');

save_net("", 0);
is(read_file("$dovedir/conf.d/10-master.conf"), $enabled,
   'options of the listeners are kept when choosing the defaults');
is(read_file("$dovedir/conf.d/10-ssl.conf"), "",
   'global ssl value is removed');
unlike(read_file("$dovedir/dovecot.conf"), qr/^listen/m,
       'global listen address is removed');

done_testing();
