use strict;
use warnings;
use Test::More;
use FindBin;

# Run the real table parser and CGI against synthetic command output only.
BEGIN { $INC{'WebminCore.pm'} = 1 }
our (%in, %text, $module_config_directory);
$module_config_directory = '/mock';
open my $lang, '<', "$FindBin::Bin/../lang/en" or die $!;
while (<$lang>) { $text{$1} = $2 if /^(\w+)=(.*)/ }
close $lang;
sub init_config {}
sub get_module_acl { (partitions=>1,datasets=>1,destroy_table=>1) }
sub foreign_require {}
sub ReadParse {}
sub error_setup {}
sub error { die "$_[0]\n" }
sub quote_path { $_[0] }
sub has_command { $_[0] =~ /^(gpart|dumpfs|growfs|zpool|fstyp)$/ }
sub html_escape { $_[0] }
sub urlize { $_[0] }
sub nice_size { "$_[0] bytes" }
sub text { join ' ', @_ }
sub ui_print_header {}
sub ui_print_footer {}
sub ui_form_start { "<form action='$_[0]'>" }
sub ui_form_end { '' }
sub ui_buttons_start { '' }
sub ui_buttons_end { '' }
sub ui_buttons_row { "$_[0] $_[1]\n" }
sub ui_table_start { '' }
sub ui_table_end { '' }
sub ui_table_row { "$_[0] = $_[1]\n" }
sub ui_alert_box { $_[0] }
sub ui_textbox { "$_[0] $_[1]" }
sub ui_checkbox { join ' ', @_ }
sub ui_select { '' }
my (%hidden, @writes, @logs, @status, $locked);
sub ui_hidden { $hidden{$_[0]} = $_[1]; return '' }
sub ui_confirmation_form { ui_hidden(@$_) foreach @{ $_[2] }; return $_[1].($_[4] // '') }
sub fdisk::device_status { @status }
sub webmin_log { push @logs, [@_] }
sub lock_file { $locked = 1 }
sub unlock_file { $locked = 0 }

require "$FindBin::Bin/../bsdfdisk-lib.pl";
local $INC{'./bsdfdisk-lib.pl'} = 1;
no warnings qw(once redefine);
local *main::backup_partition_tables = sub { undef };
local *main::_disk_devices = sub { qw(ada0 da1) };
my (@mounted, %zfs);
sub mount::list_mounted { @mounted }
local *main::get_all_zfs_info = sub { \%zfs };
my $tables = <<'TABLES';
=> 40 960 ada0 GPT (4M)
    40 100 - free - (400K)
   140 300 2 freebsd-ufs (1200K)
   440 50 - free - (200K)
   490 450 3 freebsd-zfs (1800K)
   940 60 - free - (240K)

=> 1 999 da1 MBR (500K)
    1 600 1 freebsd (300K)
  601 399 - free - (200K)

=> 0 600 da1s1 BSD (300K)
    0 100 - free - (50K)
  100 200 4 freebsd-ufs (100K)
  300 300 - free - (150K)
TABLES
my $type = 'freebsd-ufs';
my ($mode, $uuid, $fs, $fail, $changed, $modified, $actual) =
    ('r0w0e0', 'abcdef01-1234-5678-9876-123456789012', 'ufs', '', '', 'false', undef);
my ($fragments, $clean, $fsid, $dry_runs) = (250, 1, '1234abcd', 0);
my ($pool_size, $extra, $pool_id) = (1048576, 524288, '12345678901234567890');
my ($leaf_extra,$alias);
my $live_guid='112233445566778899';
my $pool_status = <<'STATUS';
  pool: zroot
 state: ONLINE
config:

        NAME           STATE     READ WRITE CKSUM
        zroot          ONLINE       0     0     0
          /dev/ada0p3  ONLINE       0     0     0

errors: No known data errors
STATUS
sub backquote_command {
    my ($cmd) = @_;
    $? = 0;
    return '' if $cmd eq 'swapinfo -k 2>/dev/null';
    return '' if $cmd eq 'zpool status 2>/dev/null';
    return $pool_status if $cmd eq 'zpool status -P 2>/dev/null';
    return $pool_status if $cmd eq 'zpool status -P zroot 2>/dev/null';
    if ($cmd eq 'zpool status -g zroot 2>/dev/null') {
        my $status=$pool_status;
        $status =~ s{mirror-0|raidz2-0}{1234567};
        $status =~ s{/dev/ada1p3}{333333};
        $status =~ s{/dev/ada2p3}{444444};
        $status =~ s{/dev/\S+}{$live_guid};
        return $status;
    }
    return "gpt/data N/A ada0p3\ngptid/$uuid N/A ada0p3\n" if $cmd eq 'glabel status -s 2>/dev/null';
    if ($cmd eq 'zpool list -HpvP -o name,expandsize,health zroot 2>/dev/null') {
        return "zroot\t-\tONLINE\n\t/dev/ada0p3\t$leaf_extra\tONLINE\n\t/dev/ada1p3\t-\tONLINE\n";
    }
    if ($cmd eq 'zpool list -Hp -o name,guid,health,readonly,size,expandsize,checkpoint zroot 2>/dev/null') {
        my $readonly = $fail eq 'readonly' ? 'on' : 'off';
        return "zroot\t$pool_id\tONLINE\t$readonly\t$pool_size\t$extra\t-\n";
    }
    if ($cmd =~ m{^dumpfs -s /dev/(ada0p2|da1s1d) 2>/dev/null$}) {
        $? = 256 if $fail eq 'dumpfs';
        return <<DUMP;
magic   19540119 (UFS2)
superblock location 65536 id [ $fsid 00000011 ]
ncg 2 size $fragments blocks 10
fsize 4096 shift 12 mask 0xfffff000
cgrotor 0 fmod 0 ronly 0 clean $clean
flags soft-updates+journal
DUMP
    }
    if ($cmd =~ m{^growfs -N /dev/(ada0p2|da1s1d) 2>&1$}) {
        $dry_runs++;
        $mode = 'r1w1e1' if $fail eq 'mounted_during_test';
        $? = 512 if $fail eq 'dry';
        return 'active snapshot' if $fail eq 'dry';
        return 'test passed';
    }
    if ($cmd =~ m{^printf 'yes\\n' \| growfs /dev/(ada0p2|da1s1d) 2>&1$}) {
        die 'Unlocked growfs' unless $locked;
        push @writes, $cmd;
        $? = 256 if $fail eq 'write';
        $fragments = $1 eq 'ada0p2' ? 300 : 25 unless $fail;
        return '';
    }
    if ($cmd eq 'zpool online -e zroot /dev/ada0p3 2>&1' ||
        ($alias && $cmd eq "zpool online -e zroot $alias 2>&1")) {
        die 'Unlocked online' unless $locked;
        push @writes, $cmd;
        $? = 256 if $fail eq 'write';
        if (defined $leaf_extra) {
            $leaf_extra = '-';
        }
        elsif (!$fail) {
            $pool_size += $extra;
            $extra = '-';
        }
        return '';
    }
    return $tables if $cmd eq 'gpart show 2>/dev/null';
    return 'ada0 4096 4259840 1040' if $cmd eq 'diskinfo ada0 2>/dev/null';
    return 'da1 512 512000 1000' if $cmd eq 'diskinfo da1 2>/dev/null';
    return "  descr: Test disk\n" if $cmd =~ /^geom disk list /;
    if ($cmd =~ m{^fstyp -u /dev/(ada0p2|da1s1d) 2>&1$}) {
        if ($fs eq '') {
            $? = 256;
            return "fstyp: /dev/$1: filesystem not recognized\n";
        }
        $? = 256 if $fail eq 'fstyp';
        return "$fs\n";
    }
    if ($cmd =~ m{^gpart list (ada0|da1s1) 2>/dev/null$}) {
        my $parent = $1;
        my ($scheme, $name, $idx, $ss, $start, $blocks) = $parent eq 'ada0'
          ? ('GPT', 'ada0p2', 2, 4096, 140, 300) : ('BSD', 'da1s1d', 4, 512, 100, 200);
        ($name, $idx, $start, $blocks) = ('ada0p3', 3, 490, 450) if $type eq 'freebsd-zfs';
        $blocks = $actual if defined $actual;
        my $end = $start + $blocks - 1;
        my $bytes = $blocks * $ss;
        my $id = $scheme eq 'GPT' ? "   rawuuid: $uuid" : '';
        my $out = <<LIST;
Geom name: $parent
modified: $modified
state: OK
scheme: $scheme
Providers:
1. Name: $name
   Mediasize: $bytes (1M)
   Sectorsize: $ss
   Mode: $mode
$id
   type: $type
   index: $idx
   end: $end
   start: $start
2. Name: other
   Mode: r1w1e1
   index: 3
Consumers:
1. Name: $parent
   Mode: r1w1e1
LIST
        $out =~ s/start: \d+/start: 141/ if $changed eq 'start';
        $out =~ s/index: 2/index: 1/ if $changed eq 'index';
        $out =~ s/Mode: /attrib: bootme\n   Mode: / if $changed eq 'boot';
        $? = 256 if $fail eq 'list';
        return $out;
    }
    if ($cmd =~ /^gpart resize -i \d+ -s (\d+) /) {
        die 'Unlocked resize' unless $locked;
        push @writes, $cmd;
        $actual = $1 unless $fail;
        $? = 256 if $fail eq 'resize';
        return '';
    }
    die "Unexpected command: $cmd";
}

my $script = 'resize.cgi';
sub request {
    local %in = @_;
    local *STDOUT;
    my $output = '';
    open STDOUT, '>', \$output or die $!;
    %hidden = ();
    $locked = 0;
    do "$FindBin::Bin/../$script";
    return $@ || $output;
}

local $ENV{'REQUEST_METHOD'} = 'POST';
my ($gpt, $mbr) = list_disks_partitions();
my ($p, $z) = @{ $gpt->{'slices'} };
my $s = $mbr->{'slices'}[0];
my $d = $s->{'parts'}[0];
is_deeply([adjacent_space($gpt, $p)], [100, 50], 'only directly adjacent gaps');
is_deeply([adjacent_space($s, $d)], [100, 300], 'BSD gaps use slice coordinates');
like(adjacent_space_rows($gpt, $gpt, $p), qr/409600 bytes.*204800 bytes/s, '4K units');
ok(!growth_target($gpt, $z), 'exclude ZFS');
my $last_disk = {scheme=>'GPT',sectorsize=>512,free=>[[101077720,111077720]]};
my $last = {type=>'freebsd-zfs',number=>4,startblock=>111077720,blocks=>10000000};
is_deeply([adjacent_space($last_disk,$last)],[10000000,0],'da11p4 has 4.77 GiB before and none after');
ok(!growth_target($last_disk,$last,undef,{name=>'aztaa'}),'never grow an active pool into an earlier gap');
ok(!growth_target($last_disk,$last,undef,undef,{action=>'create',empty=>1,uuid=>'test'}),
    'a pool-free partition also keeps its starting block');
ok(!growth_target($mbr, $s), 'exclude MBR container');
ok(!growth_target({%$gpt, corrupt => 1}, $p), 'exclude corrupt table');
ok(!growth_target({%$gpt, free => [[40,140],[941,1000]]}, $p), 'no space after target');
ok(!growth_target($gpt, {%$p, active => 1}), 'exclude active partition');
ok(!growth_target($mbr, $s, {%$d, letter => 'c'}), 'exclude raw BSD provider');

my %g = (device => '/dev/ada0', slice => 2);
for my $pair (['linux-data','ext2fs'], ['ms-basic-data','ntfs'],
              ['ms-basic-data','msdosfs'], ['ms-basic-data','exfat']) {
    ($type, $fs) = @$pair;
    $tables =~ s/140 300 2 \S+/140 300 2 $type/;
    like(request(%g), qr/new_blocks 350/, "recognize $type with $fs");
    my $name = filesystem_name($fs);
    my $review = request(%hidden, new_blocks => 320);
    like($review, qr/grow_data_before \Q$name\E.*Formatting erases files/s, "$name preview explains consequences");
    like($review, qr/ack 1 grow_data_ack \Q$name\E 0 required.*confirm_device/s, "$name needs explicit confirmation");
    my %apply_data = (%hidden, confirm => 1);
    my $dev = '/dev/ada0p2';
    my $backups = 0;
    local *main::backup_partition_tables = sub { $backups++; return undef };
    for my $bad ({confirm_device=>$dev}, {ack=>1}, {ack=>1,confirm_device=>'/dev/ada0p3'}) {
        like(request(%apply_data,%$bad), qr/\Q$text{table_confirm_error}\E/, "$name rejects incomplete confirmation");
    }
    is($backups, 0, 'confirmation precedes table backup');
    is_deeply(\@writes, [], 'preview and rejected requests leave the partition alone');
    local *main::nice_size = sub {
        return $main::theme_forbid_nice_size ? "$_[0] bytes" : "<span data-filesize-bytes=\"$_[0]\">$_[0] bytes</span>";
    };
    my $result = request(%apply_data, ack=>1, confirm_device=>$dev);
    like($result, qr/Partition growth succeeded.*grow_data_after \Q$name\E 81920 bytes.*Formatting erases files/s,
        "$name result identifies added space and explains reformatting");
    is_deeply(\@writes, ['gpart resize -i 2 -s 320 ada0 2>&1'], "$name only changes the partition");
    $actual = undef;
    @writes = @logs = ();
    next unless $fs eq 'exfat';
    for my $after (undef, '', 'ntfs') {
        local *main::filesystem_signature = sub { defined($actual) ? $after : 'exfat' };
        my $unknown = request(%apply_data, ack=>1, confirm_device=>$dev);
        like($unknown, qr{grow_data_unknown exFAT /dev/ada0p2}, 'warn when exFAT cannot be confirmed after resize');
        unlike($unknown, qr/Partition growth succeeded|Formatting erases files/, 'no all-clear or reformat suggestion on failed probe');
        $actual = undef;
        @writes = @logs = ();
    }
}
($type, $fs) = ('freebsd-ufs', 'ufs');
$tables =~ s/140 300 2 \S+/140 300 2 $type [bootme]/;
like(request(%g), qr/must be idle/, 'exclude GPT boot flag');
$tables =~ s/ \[bootme\]//;
like(request(%g), qr/new_blocks 350/, 'default to end of first gap');
my %preview = %hidden;
like(request(%preview,new_blocks=>20,mode=>'add'),qr/New ending block = 459/,'increment');
like(request(%preview,new_blocks=>1,mode=>'max'),qr/New ending block = 489/,'use entire gap');
like(request(%preview,new_blocks=>'1.25',unit=>'MiB'),qr/New ending block = 459/,'fractional MiB');
is($preview{stage}, 'preview', 'initial form requires preview');
for my $invalid ('', 0, 299, 300, 351, 400, -1, '310M', '310.5', "310\n", '3e2') {
    my $expected = $invalid =~ /\n/ ? $text{disk_bad_input} : 'grow_range 301 350';
    like(request(%preview, new_blocks => $invalid), qr/\Q$expected\E/, "reject [$invalid]");
}
like(request(%preview, new_blocks => 320), qr/New ending block = 459.*grow_blocks 30 122880 bytes/s,
    'preview shows inclusive end and remaining gap');
my %apply = %hidden;
is($apply{stage}, 'apply', 'confirmation form');
like(request(%apply), qr/confirm the preview/, 'explicit confirmation required');
$apply{confirm} = 1;
like(request(%apply),qr/Check the acknowledgement/,'UFS resize requires acknowledgement and device');
@apply{qw(ack confirm_device)} = (1,'/dev/ada0p2');
{
    local $ENV{'REQUEST_METHOD'} = 'GET';
    like(request(%apply), qr/confirm the preview/, 'GET cannot write');
}
like(request(%apply, part => ''), qr/\Q$text{part_egone}\E/, 'no fallback on empty letter');
like(request(%apply, new_blocks => 321), qr/requested size changed/, 'edited size requires new preview');
like(request(%apply, new_blocks => 299), qr/grow_range/, 'cannot shrink on final POST');
my $original = $uuid;
$uuid = 'replacement';
like(request(%apply), qr/requested size changed/, 'reject replacement GPT partition');
$uuid = $original;
$tables =~ s/440 50/440 49/;
like(request(%apply), qr/requested size changed/, 'reject stale free space');
$tables =~ s/440 49/440 50/;
for my $field ('start', 'index', 'boot') {
    $changed = $field;
    like(request(%apply), qr/must be idle/, "reject mismatched $changed");
}
$changed = '';
$mode = 'r1w0e0';
like(request(%apply), qr/must be idle/, 'open GEOM provider');
$mode = 'r0w0e0';
$modified = 'true';
like(request(%apply), qr/must be idle/, 'uncommitted gpart edits');
$modified = 'false';
@mounted = (['/', '/dev/ada0p2', 'ufs'], ['/boot', '/dev/da1s1d', 'ufs']);
like(request(%apply), qr/must be idle/, 'mounted');
like(request(device => '/dev/da1', slice => 1, part => 'd'), qr/must be idle/, 'mounted BSD');
is(get_partition_role($p, {}, \@mounted), 'part_mounted /', 'directory precedes device');
ok(is_boot_partition($d, \@mounted), 'recognize mounted /boot');
@mounted = ();
@status = ('mounted', '/', 1);
like(request(%apply), qr/must be idle/, 'used according to fdisk');
@status = ();
$zfs{'/dev/ada0p2'} = 'pool';
like(request(%apply), qr/must be idle/, 'ZFS member');
%zfs = ();
$fs = 'ntfs';
like(request(%apply), qr/filesystem could not/, 'filesystem mismatch');
$fs = 'ufs';
$fail = 'fstyp';
like(request(%apply), qr/filesystem could not/, 'failed probe');
$fail = 'list';
like(request(%apply), qr/must be idle/, 'failed provider query');
is_deeply(\@writes, [], 'no write on preview or failed validation');
$fail = '';
{
    local *main::backup_partition_tables = sub { $mode='r1w1e1'; return undef };
    like(request(%apply),qr/requested size changed/,'device reopened during backup');
    $mode='r0w0e0';
    is_deeply(\@writes, [], 'no resize after device reopened');
}
$fail = 'resize';
like(request(%apply), qr/grow_failed/, 'empty output with non-zero exit is a failure');
is(scalar @logs, 0, 'failed command is not logged as completed');
$fail = 'verify';
like(request(%apply), qr/could not be verified/, 'verify the result after resizing');
$fail = '';
@writes = ();
like(request(%apply), qr/new partition boundary was verified.*expand.cgi/s, 'GPT growth offers separate UFS check');
is_deeply(\@writes, ['gpart resize -i 2 -s 320 ada0 2>&1'], 'one absolute GPT size in sectors');
is($logs[-1][3]{verified}, 1, 'verified growth logged');
$actual = undef;
like(request(device => '/dev/da1', slice => 1, part => 'd'), qr/new_blocks 500/, 'BSD maximum');
like(request(%hidden, new_blocks => 500), qr/New ending block = 599/, 'BSD preview');
like(request(%hidden, confirm => 1, ack=>1,confirm_device=>'/dev/da1s1d'), qr/new partition boundary was verified/, 'BSD growth to end');
is($writes[-1], 'gpart resize -i 4 -s 500 da1s1 2>&1', 'BSD d maps to index 4 in slice');
is(scalar @writes, 2, 'only confirmed requests resize');

$actual = undef;
$clean = 0;
my $unverified = request(%apply);
like($unverified,qr/size could not be verified/,'warn about unverified UFS after partition growth');
unlike($unverified,qr/expand\.cgi/,'do not offer expansion on unverified UFS');
$clean = 1;

$actual = undef;
@writes = ();
$fs = '';
like(request(%g),qr/new_blocks 350.*No filesystem was recognized/s,'grow before formatting a GPT UFS slice');
like(request(%hidden,mode=>'max'),qr/New ending block = 489.*No filesystem was recognized/s,'preview unformatted growth');
my %blank = (%hidden,confirm=>1,ack=>1);
like(request(%blank,ack=>0),qr/confirm the preview/,'unformatted UFS requires acknowledgement');
{
    local *main::backup_partition_tables = sub { $fs='zfs'; return undef };
    like(request(%blank),qr/requested size changed/,'new signature during backup cancels growth');
    is_deeply(\@writes,[],'no resize after signature change');
}
$fs = '';
my $grown = request(%blank);
like($grown,qr/new partition boundary was verified/,'grow only the GPT boundary');
like($grown,qr/Partition growth succeeded.*No formatting was performed.*Partition size increase = <strong>grow_blocks 50 204800 bytes/s,
    'verified growth gives the exact delta even without a filesystem');
unlike($grown,qr/Grow the partition before formatting|filesystem size is unchanged/i,'no pre-growth advice after success');
unlike($grown,qr/expand\.cgi/,'no growfs shortcut until formatted');
is_deeply(\@writes,['gpart resize -i 2 -s 350 ada0 2>&1'],'no implicit format');
$script = 'expand.cgi';
$actual = undef;
@writes = ();
like(request(%g),qr/No filesystem was recognized/,'direct UFS expansion blocked before formatting');
is($dry_runs,0,'no growfs probe on unrecognized data');
$fs = 'ufs';
$tables =~ s/^\s+440 50 - free - .*?$//m;
like(request(%g), qr/Potential additional capacity = expand_bytes 204800 bytes/s,
    'use UFS fragment size even with no gap after partition');
my %ufs = (%hidden, confirm => 1, ack=>1,confirm_device=>'/dev/ada0p2');
is($dry_runs, 1, 'dry run on preview');
like(request(%hidden), qr/confirm the preview/, 'explicit confirmation required for filesystem');
{
    local $ENV{'REQUEST_METHOD'} = 'GET';
    like(request(%ufs), qr/confirm the preview/, 'reject GET');
}
$fsid = 'abcdef01';
like(request(%ufs), qr/available capacity changed/, 'replaced UFS rejected');
$fsid = '1234abcd';
$fragments = 251;
like(request(%ufs), qr/available capacity changed/, 'changed filesystem size');
$fragments = 300;
like(request(%g), qr/No additional capacity/, 'already fully expanded');
ok(!exists $hidden{confirm} && !exists $hidden{stage}, 'no confirmation when full');
$fragments = 250;
$clean = 0;
like(request(%ufs), qr/clean UFS/, 'dirty UFS rejected');
$clean = 1;
$mode = 'r1w0e0';
like(request(%ufs), qr/device identity/, 'open UFS rejected');
$mode = 'r0w0e0';
@mounted = (['/', '/dev/ada0p2', 'ufs']);
like(request(%ufs), qr/device identity/, 'mounted UFS rejected');
@mounted = ();
$fail = 'dumpfs';
like(request(%ufs), qr/clean UFS/, 'failed superblock read');
$fail = 'dry';
like(request(%ufs), qr/expand_test active snapshot/, 'refuse failed dry run after preview');
$fail = 'mounted_during_test';
like(request(%ufs), qr/available capacity changed/, 'provider opened while growfs test ran');
$mode = 'r0w0e0';
is_deeply(\@writes, [], 'no writes for UFS checks and failed preconditions');
$fail = 'write';
like(request(%ufs), qr/expand_failed/, 'failed growfs');
$fail = 'verify';
like(request(%ufs), qr/could not be verified/, 'zero exit with unchanged size is not success');
$fail = '';
like(request(%ufs), qr/Verified new capacity = expand_bytes 1228800 bytes/, 'verify new UFS size');
is($writes[-1], "printf 'yes\\n' | growfs /dev/ada0p2 2>&1", 'preserve snapshot guard');
is($logs[-1][0], 'expand_ufs', 'UFS operation logged');
like(request(%ufs), qr/available capacity changed/, 'cannot replay confirmation');
$fragments = 20;
like(request(device => '/dev/da1', slice => 1, part => 'd'), qr/expand_question_ufs/, 'BSD preview');
like(request(%hidden, confirm => 1, ack=>1,confirm_device=>'/dev/da1s1d'), qr/capacity increase was verified/, 'BSD growfs verified');
is($writes[-1], "printf 'yes\\n' | growfs /dev/da1s1d 2>&1", 'BSD partition device');

@writes = ();
$type = 'freebsd-zfs';
$mode = 'r1w1e1';
my %zargs = (device => '/dev/ada0', slice => 3);
like(request(%zargs), qr/expand_question_zfs \/dev\/ada0p3 zroot/, 'single online provider');
my %approved = (confirm=>1,ack=>1,confirm_device=>'/dev/ada0p3');
my %online = (%hidden, %approved);
my $good = $pool_status;
for my $bad ('/dev/ada0p30','/dev/gpt/zfs0','mirror-0','/dev/ada0p4') {
    $pool_status = $good;
    $pool_status =~ s{/dev/ada0p3}{$bad};
    like(request(%online), qr/single direct device/, "reject $bad");
}
$pool_status = $good;
$pool_status =~ s{          /dev}{          mirror-0 ONLINE 0 0 0\n            /dev};
like(request(%online), qr/single direct device/, 'reject incomplete mirror');
$pool_status = $good;
$pool_status =~ s/state: ONLINE/state: DEGRADED/;
like(request(%online), qr/single direct device/, 'reject degraded pool');
$pool_status = $good;
$fail = 'readonly';
like(request(%online), qr/single direct device/, 'reject read-only pool');
$fail = '';
$pool_status = $good . $good;
like(request(%online), qr/single direct device/, 'refuse an ambiguous provider');
$pool_status = $good;
$pool_id = '12345678901234567891';
like(request(%online), qr/available capacity changed/, 'different pool GUID with same name');
$pool_id = '12345678901234567890';
$extra = '-';
like(request(%zargs), qr/No additional capacity/, 'free gap outside ZFS is not expandable space');
$extra = 524288;
is_deeply(\@writes, [], 'ZFS checks cannot modify the disk');
$fail = 'verify';
like(request(%online), qr/could not be verified/, 'check actual pool growth');
$fail = '';
like(request(%online), qr/Verified new capacity = expand_bytes 1572864 bytes/, 'ZFS verified');
is_deeply(\@writes, [('zpool online -e zroot /dev/ada0p3 2>&1') x 2], 'only online, never gpart');
is($logs[-1][0], 'expand_zfs', 'ZFS operation logged');
like(request(%online), qr/available capacity changed/, 'no second expansion');
$pool_size = 3000000;
$leaf_extra = 262144;
$pool_status =~ s{          /dev/ada0p3}{          mirror-0 ONLINE 0 0 0\n            /dev/ada1p3 ONLINE 0 0 0\n            /dev/ada0p3};
like(request(%zargs),qr/mirror-0.*262144 bytes/s,'mirror uses leaf size, even if pool exceeds device');
{
    local *main::backquote_command = sub { $pool_status };
    my (undef,$devices) = build_zfs_devices_cache();
    is($devices->{'/dev/ada1p3'}{vdev_count},2,'first mirror member displays final count');
    is($devices->{'/dev/ada0p3'}{vdev_count},2,'last mirror member displays same count');
    ok(!exists $devices->{NAME},'status header is not a pool device');
}
my %mirror = (%hidden,%approved);
$live_guid='112233445566778898';
like(request(%mirror),qr/available capacity changed/,'same path with new leaf GUID cancels expansion');
$live_guid='112233445566778899';
$pool_status =~ s/ada1p3/ada2p3/;
like(request(%mirror),qr/available capacity changed/,'topology change invalidates confirmation');
$pool_status =~ s/ada2p3/ada1p3/;
like(request(%mirror),qr/Pool size is unchanged/,'distinguish expanded member from pool growth');
$pool_status =~ s/mirror-0/raidz2-0/;
like(request(%zargs),qr/single direct device/,'invalid RAID-Z2 member count');
$pool_status =~ s{            /dev/ada1p3}{            /dev/ada2p3 ONLINE 0 0 0\n            /dev/ada1p3};
$leaf_extra = 131072;
like(request(%zargs),qr/raidz2-0.*131072 bytes/s,'RAID-Z2 selected leaf');
like(request(%hidden,%approved),qr/Pool size is unchanged/,'one RAID-Z member only');
$leaf_extra = undef;
{
    local *main::has_command = sub { $_[0] =~ /^(gpart|glabel|zpool)$/ };
    for my $path ('/dev/gpt/data',"/dev/gptid/$uuid") {
        $pool_size=1048576;
        $extra=262144;
        $alias=$path;
        $pool_status=$good;
        $pool_status =~ s{/dev/ada0p3}{$alias};
        like(request(%zargs),qr/\Q$alias\E/,'match GEOM alias');
        like(request(%hidden,%approved),qr/capacity increase was verified/,'verify alias expansion');
        is($writes[-1],"zpool online -e zroot $alias 2>&1",'use the verified ZFS path');
    }
}
done_testing();
