#!/usr/bin/perl
# Shell and SQL quoting, and psql errors, in the PostgreSQL module.

use strict;
use warnings;
no warnings 'once';
use Test::More;
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);
use Cwd qw(abs_path);

BEGIN {
	# Stub the load-time dependencies of postgresql-lib.pl so that its
	# helpers can be tested without a Webmin installation or a database.
	$INC{'WebminCore.pm'} = 1;
	package WebminCore;
	sub import
	{
	my $caller = caller;
	no strict 'refs';
	*{$caller.'::init_config'} = sub { };
	*{$caller.'::get_module_acl'} = sub { return ( ); };
	}
}

my $root = abs_path(File::Spec->catdir(dirname(__FILE__), '..'));
chdir($root) or die "chdir($root): $!";
do './postgresql/postgresql-lib.pl' or die $@ || $!;
$main::module_name = 'postgresql';

# shell_words(command)
# Splits a command into words the way /bin/sh would. The payloads below only
# echo, so a quoting failure shows up as extra words rather than side effects.
sub shell_words
{
my ($cmd) = @_;
open(my $fh, '-|', '/bin/sh', '-c',
     'for a in '.$cmd.'; do printf "%s\0" "$a"; done') or die $!;
local $/;
my $out = <$fh>;
close($fh);
return split(/\0/, $out);
}

subtest 'DBI receives one quoted database name' => sub {
	my $dsn;
	local *TestPgDriver::connect = sub { $dsn = $_[1]; die "captured\n"; };
	local $main::driver_handle = bless { }, 'TestPgDriver';
	local $main::postgres_sameunix = 0;
	local %main::config = ( host => 'localhost', port => 5432 );
	eval { main::execute_sql_safe(q{Sam's sales\archive;2026}, 'select 1') };
	is($dsn, q{dbname='Sam\'s sales\\\\archive;2026';host=localhost;port=5432},
	   'spaces, quotes, backslashes and punctuation stay in the name');
};

subtest 'SQL file runner quotes the database name' => sub {
	no warnings 'redefine';
	my $tmp = tempdir(CLEANUP => 1);
	my $file = "$tmp/input.sql";
	open(my $fh, '>', $file) or die $!;
	print $fh "select 1;\n";
	close($fh);
	my $cmd;
	local $main::postgres_sameunix = 0;
	local $main::postgres_login = 'pg admin;echo x';
	local %main::config = ( 'psql' => '/usr/bin/psql',
				'host' => 'db;echo x',
				'port' => '5432;echo x' );
	local *main::is_readonly_mode = sub { 0 };
	local *main::supports_psql_restrict = sub { 1 };
	local *main::supports_pgpass = sub { 1 };
	local *main::generate_miniserv_websocket_token = sub { 'abc123' };
	local *main::quote_path = sub { "'$_[0]'" };
	local *main::command_with_login = sub { $_[0] };
	local *main::clean_language = sub { };
	local *main::reset_environment = sub { };
	local *main::backquote_logged = sub { $cmd = $_[0]; return ''; };
	my $db = 'x;echo injected;#';
	main::execute_sql_file($db, $file);
	$cmd =~ s/ 2>&1$// or die "Unexpected command $cmd";
	my @words = shell_words($cmd);
	is($words[-1], "dbname='$db'", 'the database is one quoted shell word');
	is($words[-2], '--', 'the database cannot be read as a psql option');
	ok((grep { $_ eq 'pg admin;echo x' } @words),
	   'the login is one shell word');
	ok((grep { $_ eq 'db;echo x' } @words), 'the host is one shell word');
	ok((grep { $_ eq '5432;echo x' } @words), 'the port is one shell word');

	local $main::config{'sslmode'} = 'require';
	main::execute_sql_file($db, $file);
	$cmd =~ s/ 2>&1$//;
	$words[-1] .= " sslmode=require";
	is_deeply([ shell_words($cmd) ], \@words,
		  'SSL mode stays with the database and preserves the host and port');
};

subtest 'backups keep the database name out of the options' => sub {
	no warnings 'redefine';
	my $cmd;
	local $main::postgres_sameunix = 0;
	local %main::config = (dump_cmd => 'pg_dump', rstr_cmd => 'pg_restore',
			      sslmode => 'verify_ca');
	local *main::quote_path = sub { "'$_[0]'" };
	local *main::supports_pgpass = sub { 1 };
	local *main::command_with_login = sub { $_[0] };
	local *main::clean_language = sub { };
	local *main::reset_environment = sub { };
	local *main::backquote_logged = sub { $cmd = $_[0]; return ''; };
	main::backup_database('--file=x', '/tmp/out.sql', 'p', [ ], undef, 0);
	my @words = shell_words($cmd =~ /^\( \((.*?) \|\|/);
	is_deeply([ @words[-2, -1] ], [ '--', "dbname='--file=x' sslmode=verify-ca" ],
		  'pg_dump receives the literal database name and SSL mode together');
	main::restore_database('host=x', '/tmp/in.post');
	@words = shell_words($cmd =~ /^(.*) 2>&1$/);
	is_deeply([ @words[-3, -2] ], [ '-d', "dbname='host=x' sslmode=verify-ca" ],
		  'pg_restore receives the literal database name and SSL mode together');
};

subtest 'failed dumps are reported' => sub {
	no warnings 'redefine';
	my $tmp = tempdir(CLEANUP => 1);
	my $dump = "$tmp/pg_dump";
	my $me = getpwuid($<);
	# set_dump(commands) installs a client that writes a header first.
	my $set_dump = sub {
		open(my $fh, '>', $dump) or die $!;
		print $fh "#!/bin/sh\necho '-- PostgreSQL dump'\n$_[0]\n";
		close($fh);
		chmod(0755, $dump);
	};
	local $main::postgres_login = $me;
	local $main::text{'backup_err'} = 'Failed to backup database';
	local *main::quote_path = sub { quotemeta($_[0]) };
	local *main::supports_pgpass = sub { 1 };
	local *main::has_command = sub { 1 };
	local *main::command_with_login = sub { "PGPASSFILE=/dev/null $_[0]" };
	local *main::command_as_user = sub { '/bin/sh -c '.quotemeta($_[2]) };
	local $ENV{'LANGUAGE'} = 'de';
	local *main::clean_language = sub { $ENV{'LANGUAGE'} = ''; };
	local *main::reset_environment = sub { $ENV{'LANGUAGE'} = 'de'; };
	local *main::backquote_logged = sub { return `$_[0]`; };
	for my $case ([ 'password login', 0, undef ],
		      [ 'postgres user', 1, undef ],
		      [ 'password login and writer user', 0, $me ],
		      [ 'postgres user and writer user', 1, $me ]) {
		my ($name, $sameunix, $user) = @$case;
		local $main::postgres_sameunix = $sameunix;
		for my $compress (0, 1) {
			my $backup = sub {
				local %main::config = (dump_cmd => $_[0] || $dump);
				return main::backup_database('testdb', "$tmp/out", 'p',
							     [ ], $user, $compress);
			};
			my $label = "$name, compression $compress";
			$set_dump->('echo "Zugriff verweigert" >&2; exit 1');
			is($backup->(), "Zugriff verweigert\n",
			   "$label: a translated error is returned");
			$set_dump->('echo "language: $LANGUAGE" >&2; exit 1');
			is($backup->(), "language: \n",
			   "$label: the dump runs without the system language");
			is($ENV{'LANGUAGE'}, 'de',
			   "$label: the language is restored");
			$set_dump->('exit 1');
			is($backup->(), 'Failed to backup database',
			   "$label: a failure without a message is reported");
			$set_dump->('kill -9 $$');
			ok($backup->(), "$label: a killed dump is reported");
			ok($backup->("$tmp/missing"),
			   "$label: a missing dump command is reported");
			$set_dump->('echo "warning: circular foreign keys" >&2');
			is($backup->(), undef,
			   "$label: a warning alone does not fail a dump");
			my $cat = $compress ? 'gzip -dc' : 'cat';
			is(`$cat <$tmp/out`, "-- PostgreSQL dump\n",
			   "$label: the dump is written unchanged");
			}
		}
};

# sent_sql(sql, [param, ...])
# Returns the SQL that execute_sql_safe would send over DBI.
sub sent_sql
{
my ($sql, @params) = @_;
my $sent;
local *TestPgDbh::prepare = sub { $sent = $_[1]; die "captured\n"; };
local *TestPgDriver::connect = sub { return bless { }, 'TestPgDbh'; };
local $main::driver_handle = bless { }, 'TestPgDriver';
local $main::postgres_sameunix = 0;
local %main::config = ( );
eval { main::execute_sql_safe('db', $sql, @params) };
return $sent;
}

# server_value(sql-literal)
# Reads a sent literal the way PostgreSQL 9.1 and later do. Plain strings keep
# backslashes as they are, while E'...' strings treat them as escapes.
sub server_value
{
my ($lit) = @_;
if ($lit =~ /^'(.*)'$/s) {
	(my $v = $1) =~ s/''/'/g;
	return $v;
	}
$lit =~ /^E'(.*)'$/s or return undef;
my $v = $1;
my %esc = ( 'n' => "\n", 'r' => "\r", 't' => "\t", 'b' => "\b", 'f' => "\f" );
$v =~ s/\\(.)|''/defined($1) ? ($esc{$1} \/\/ $1) : "'"/gse;
return $v;
}

subtest 'Quoted literals reach the server unchanged' => sub {
	foreach my $value ("a\\b", "a\\\\b", "q'\\z", "plain") {
		my $sent = sent_sql("alter user u with password ".
				    main::pg_quote_lit($value));
		my ($lit) = $sent =~ /with password (.*)$/s;
		is(server_value($lit), $value,
		   "the server stores $value exactly");
		}
};

subtest 'psql parameters reach the server unchanged' => sub {
	no warnings 'redefine';
	my $cmd;
	local $main::driver_handle = undef;
	local $main::postgres_sameunix = 0;
	local $main::postgres_login = 'postgres';
	local %main::config = ( 'psql' => '/usr/bin/psql' );
	local *main::quote_path = sub { "'$_[0]'" };
	local *main::supports_pgpass = sub { 1 };
	local *main::foreign_check = sub { 0 };
	local *main::generate_miniserv_websocket_token = sub { 'abc123' };
	local *main::command_with_login = sub {
		$cmd = $_[0];
		return "printf 'x\\n'";
		};
	foreach my $value ("a\\b", "c\$d\ne", "q'\\z") {
		main::execute_sql_safe('db', 'select ?', $value);
		my @words = shell_words($cmd);
		my ($i) = grep { $words[$_] eq '-c' } (0..$#words);
		my ($lit) = $words[$i+1] =~ /^select (.*)$/s;
		is(server_value($lit), $value, "the server reads $value exactly");
		}
};

subtest 'Typed SQL can bypass backslash doubling' => sub {
	is(sent_sql("select 'a\\b'"), "select 'a\\\\b'",
	   'library SQL still has its backslashes doubled');
	local $main::disable_postgresql_escaping = 1;
	is(sent_sql("select 'a\\b'"), "select 'a\\b'",
	   'SQL run with escaping disabled is sent as typed');
	my $src = do { local (@ARGV, $/) = ('postgresql/exec.cgi'); <> };
	like($src, qr/disable_postgresql_escaping = 1;\s*\n\s*\$d = &execute_sql_logged/,
	     'the Execute SQL page runs typed SQL that way');
};

subtest 'psql results and errors are read correctly' => sub {
	no warnings 'redefine';
	my $psql;
	local $main::driver_handle = undef;
	local $main::postgres_sameunix = 0;
	local $main::postgres_login = 'postgres';
	local %main::config = ( 'psql' => '/usr/bin/psql' );
	local *main::quote_path = sub { "'$_[0]'" };
	local *main::supports_pgpass = sub { 1 };
	local *main::foreign_check = sub { 0 };
	local *main::generate_miniserv_websocket_token = sub { 'abc123' };
	local *main::entities_to_ascii = sub { $_[0] };
	local *main::html_escape = sub { $_[0] };
	local *main::text = sub { join(' ', @_) };
	local *main::error = sub { die join('', @_)."\n" };
	my $seen;
	local *main::command_with_login = sub { $seen = $_[0]; return $psql; };

	# A successful query still returns its rows
	$psql = q{printf '<table>\n<tr>\n<th>v</th>\n</tr>\n<tr>\n<td>1</td>\n</tr>\n</table>\n'};
	my $rv = main::execute_sql_safe('db', 'select 1 as v');
	is_deeply($rv->{'data'}, [ [ 1 ] ], 'a successful query returns its rows');
	my @words = shell_words($seen);
	is_deeply([ @words[-2, -1] ], [ '--', "dbname='db'" ], 'psql gets a literal database name');

	# psql splits a value with newlines over several lines. The whole value
	# must be read, and the next value must stay in its own column.
	$psql = q{printf '<table border="1">\n  <tr>\n    <th align="center">v</th>\n}.
		q{    <th align="center">w</th>\n  </tr>\n  <tr valign="top">\n}.
		q{    <td align="left">a<br />\nb<br />\n</td>\n}.
		q{    <td align="left">x</td>\n  </tr>\n</table>\n'};
	$rv = main::execute_sql_safe('db', 'select v, w from t');
	is_deeply($rv->{'data'}, [ [ "a\nb\n", 'x' ] ],
		  'a value with newlines is read whole');

	# psql prints an empty value as a non-breaking space, and NULL as the
	# null marker it is given. They must come back as DBI returns them,
	# while stored text that looks like a marker stays text.
	{
	my @marks;
	local *main::generate_miniserv_websocket_token = sub {
		return sprintf("%032x", scalar(@marks) + 1);
		};
	local *main::command_with_login = sub {
		my ($null) = $_[0] =~ /-P null=(\S+)/;
		$null //= '';
		push(@marks, $null);
		return q{printf '<table>\n<tr>\n<th>e</th>\n<th>n</th>\n}.
		       q{<th>t</th>\n<th>u</th>\n</tr>\n}.
		       q{<tr>\n<td align="left">&nbsp; </td>\n}.
		       qq{<td align="left">$null</td>\n}.
		       q{<td align="left">__webmin_sql_null__</td>\n}.
		       q{<td align="left">null_00000000000000000000000000000009</td>\n}.
		       q{</tr>\n</table>\n'};
		};
	my $want = [ [ '', undef, '__webmin_sql_null__',
		       'null_00000000000000000000000000000009' ] ];
	$rv = main::execute_sql_safe('db', 'select e, n, t, u from t');
	is_deeply($rv->{'data'}, $want,
		  'empty values, NULL and marker-like text are read correctly');
	main::execute_sql_safe('db', 'select e, n, t, u from t');
	isnt($marks[0], $marks[1], 'each query uses a new null marker');
	}

	# A failed login where the first address is refused and the FATAL error
	# for the next one comes on a later line
	$psql = q{printf 'psql: error: connection to server at "localhost" (::1), port 5432 failed: Connection refused\n}.
		q{\tIs the server running on that host and accepting TCP/IP connections?\n}.
		q{connection to server at "localhost" (127.0.0.1), port 5432 failed: FATAL:  password authentication failed for user "app"\n'; exit 2};
	my $ok = eval { main::execute_sql_safe('db', 'select 1'); 1 };
	ok(!$ok, 'the failed login is an error');
	like($@, qr/password authentication failed/,
	     'the error includes the reason from the later line');
};

done_testing();
