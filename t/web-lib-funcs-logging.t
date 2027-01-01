#!/usr/bin/perl
# Check Webmin action details across consecutive audit entries.
use strict;
use warnings;
no warnings 'once';
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Basename qw(dirname);
use Cwd qw(abs_path);

my $root = abs_path(dirname(__FILE__).'/..');
require "$root/web-lib-funcs.pl";
require "$root/t/test-lib.pl";

# Load the real log reader without initializing a host Webmin installation.
{
    local $INC{'WebminCore.pm'} = 1;
    no warnings 'redefine';
    local *main::init_config = sub { };
    local *main::get_module_acl = sub { return (); };
    require "$root/webminlog/webminlog-lib.pl";
}

my $tmp = tempdir('webmin-audit-XXXXXX', DIR => '/tmp', CLEANUP => 1);
local $ENV{'WEBMIN_VAR'} = $tmp;
local $main::webmin_logfile = "$tmp/webmin.log";
local %main::gconfig = (log => 1, logfiles => 1);
local @main::locked_file_diff;
local $main::action_id_count = 0;
local $main::remote_user = 'fixture';
local $main::scriptname = 'fixture.cgi';

# Only host/module metadata is stubbed; serialization and parsing stay real.
no warnings 'redefine';
local *main::is_readonly_mode = sub { return 0; };
local *main::get_module_name = sub { return 'fixture'; };
local *main::get_module_variable = sub { return undef; };
local *main::get_module_info = sub { return (desc => 'Fixture'); };

# A submission with no details must leave no placeholder for completion.
main::webmin_log('submit', 'vm', 'fixture', {});
is(scalar(@main::locked_file_diff), 0, 'first action leaves an empty detail queue');
main::additional_log('exec', undef, 'libvirt API: fixture', 'safe input');
main::webmin_log('complete', 'vm', 'fixture', {});
is(scalar(@main::locked_file_diff), 0, 'completion clears all queued details');
main::webmin_log('another', 'vm', 'fixture', {});
my @lines = split(/\n/, read_text($main::webmin_logfile));
is(scalar(@lines), 3, 'all three action entries remain present');
my @actions = map { { id => (split(/\s+/, $_))[0] } } @lines;
is_deeply([main::list_diffs($actions[0])], [], 'submission has no details');
my @diffs = main::list_diffs($actions[1]);
is(scalar(@diffs), 1, 'completion has exactly one command detail');
is($diffs[0]->{'type'}, 'exec', 'the detail is the real command');
is($diffs[0]->{'diff'}, 'libvirt API: fixture', 'command data is preserved');
is($diffs[0]->{'input'}, 'safe input', 'command input remains attached');
is_deeply([main::list_diffs($actions[2])], [], 'later actions inherit no blank record');

# Rollback needs the state before the first change to each path.
{
    local $main::gconfig{'logfullfiles'} = 1;
    my $file = "$tmp/empty";
    my $target = "$tmp/new";
    write_text($file, '');
    for my $value ('first', 'second') {
        main::lock_file($target) or die $!;
        write_text($target, $value);
        main::unlock_file($target);
    }
    main::lock_file($file) or die $!;
    unlink($file) or die $!;
    symlink($target, $file) or die $!;
    main::unlock_file($file);
    main::lock_file($file) or die $!;
    main::unlock_file($file);
    main::webmin_log('update', undef, undef, {});
    my @lines = split(/\n/, read_text($main::webmin_logfile));
    my $action = main::parse_logline($lines[-1]);
    my %original = map { $_->{'file'} => [$_->{'type'}, $_->{'data'} // ''] }
                       main::list_files($action);
    is_deeply($original{$file}, [0, ''], 'rollback remembers the empty file replaced by a link');
    is_deeply($original{$target}, [-1, ''], 'rollback remembers the new file was absent');
}

# Existing empty records are ignored in both supported directory layouts.
for my $layout ('old', 'new') {
    my $id = '1700000000.123.'.($layout eq 'old' ? '0' : '1');
    my $base = $layout eq 'old' ? "$tmp/diffs/17000/$id" : "$tmp/diffs/$id";
    make_path($base);
    write_text("$base/0", " \n");
    write_text("$base/1", "");
    write_text("$base/2", "create /fixture/empty-file\n");
    write_text("$base/3", "exec \nreal command");
    my @records = main::list_diffs({id => $id});
    is_deeply([map { $_->{'type'} } @records], [qw(create exec)],
        "$layout layout skips invalid records but keeps empty file creation");
    is($records[-1]->{'diff'}, 'real command', "$layout layout preserves following details");
}
# Actions without a parser description remove markup from the logged name.
{
    local $main::parser_cache{'fixture'} = 0;
    my $action = { module => 'fixture', action => 'create', type => 'table',
                   object => q{<img src=x onerror=alert(1)>Sales&Co} };
    is(main::get_action_description($action), 'create table Sales&amp;Co',
        'fallback descriptions are sanitized');
}

# Read database audit records back from the log before rendering.
{
    local @INC = ($tmp, @INC);
    local *mysql::text = \&main::text;
    local *postgresql::text = \&main::text;
    write_text("$tmp/mysql-lib.pl", "1;\n");
    write_text("$tmp/postgresql-lib.pl", "1;\n");
    {
        package mysql;
        do "$root/mysql/log_parser.pl" or die $@ || $!;
    }
    {
        package postgresql;
        do "$root/postgresql/log_parser.pl" or die $@ || $!;
    }
    my $name = q{<img src=x onerror=alert(1)>Sales&Co};
    my $db = q{<svg/onload=alert(1)>Reports, "2026"};
    for my $module ('mysql', 'postgresql') {
        local $main::parser_cache{$module} = 1;
        local %main::text;
        main::read_file("$root/$module/lang/en", \%main::text);
        main::webmin_log('create', 'table', $name, { db => $db }, $module);
        my @lines = split(/\n/, read_text($main::webmin_logfile));
        my $action = main::parse_logline($lines[-1]);
        is(main::get_action_description($action),
            'Created table <tt>Sales&amp;Co</tt> in database <tt>Reports, &quot;2026&quot;</tt>',
            "$module keeps formatting but removes markup from names");
    }
}
# Action scripts receive both forms of repeated CGI fields as plain text.
{
    local $main::gconfig{'action_script_dir'} = "$tmp/hooks";
    local $main::null_file = '/dev/null';
    make_path("$tmp/hooks");
    write_text("$tmp/hooks/record", <<'HOOK');
#!/usr/bin/env perl
open(my $out, '>', "$ENV{WEBMIN_VAR}/hook.out") or die $!;
print {$out} "$ENV{ACTION_PARAM_DB}\n$ENV{ACTION_PARAM_TABLE}\n";
print {$out} "$ENV{ACTION_PARAM_TRANSFER_SOURCE}\n$ENV{ACTION_PARAM_DATE_TIMEZONE}\n";
open(my $calls, '>>', "$ENV{WEBMIN_VAR}/hook.calls") or die $!;
my @null = stat('/dev/null');
my @streams = map {
    my @st = stat($_);
    @st && $st[0] == $null[0] && $st[1] == $null[1] ? 'null' : 'other';
} (\*STDIN, \*STDOUT, \*STDERR);
print {$calls} join('|', @streams, @ARGV), "\n";
HOOK
    chmod(0700, "$tmp/hooks/record") or die $!;
    # BIND and PHP forms submit names that some shells do not pass on.
    local $ENV{'QUERY_STRING'} = 'db=Sales+%26+Ops&table=one&table=two'.
        '&transfer-source=192.0.2.4&date.timezone=UTC';
    for my $array_mode (0, 1) {
        my %fields;
        main::ReadParse(\%fields, 'GET', 0, $array_mode);
        main::webmin_log('create', 'table', 'fixture', \%fields);
        is(read_text("$tmp/hook.out"), "Sales & Ops\none two\n192.0.2.4\nUTC\n",
            "hook receives decoded parameters in array mode $array_mode");
        unlink("$tmp/hook.out") or die $!;
    }
    # A long SQL command can exceed the OS limit for a child environment.
    SKIP: {
        my $limit = eval { POSIX::sysconf(POSIX::_SC_ARG_MAX()) };
        skip 'no argument size limit available', 1 unless $limit && $limit > 0;
        local $main::gconfig{'logmodules'} = 'other';
        main::webmin_log('exec', 'table', 'fixture', { cmd => 'x' x $limit });
        ok(-e "$tmp/hook.out", 'an oversized parameter still allows the hook to run');
    }

    # An untyped action visits the base once and keeps its empty arguments.
    write_text("$tmp/hook.calls", '');
    main::webmin_log('kill', undef, undef);
    my @calls = split(/\n/, read_text("$tmp/hook.calls"));
    is(scalar(@calls), 1, 'an untyped action runs the base hook once');
    is($calls[0], 'null|null|null|kill||', 'hook streams and local arguments');

    write_text("$tmp/hook.calls", '');
    my $name = q{O'Brien & Sons ($5)};
    main::webmin_log('save', 'table', "$name\nNorth\0second\nvalue", undef,
                     'module', 'host', 'remote.cgi', '127.0.0.1');
    is(read_text("$tmp/hook.calls"),
        "null|null|null|save|table|$name North||module|host|remote.cgi|127.0.0.1\n",
        'remote hook arguments keep their original positions');
    like((split(/\n/, read_text($main::webmin_logfile)))[-1], qr/"\Q$name\E North/,
         'a line break in the object stays on one log line');
}

done_testing();
