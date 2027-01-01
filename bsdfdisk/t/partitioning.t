use strict;
use warnings;
use Test::More;
use FindBin;
use File::Temp qw(tempdir);

# No real disks, partitioning commands, or Webmin session.
BEGIN { $INC{'WebminCore.pm'} = 1 }
sub init_config {}
sub get_module_acl { (partitions=>1,datasets=>1,destroy_table=>1) }
sub foreign_require {}
sub quote_path { $_[0] }
sub text { join ' ', @_ }
our %text;
open my $lang, '<', "$FindBin::Bin/../lang/en" or die $!;
while (<$lang>) { $text{$1} = $2 if /^(\w+)=(.*)/ }
close $lang;
require "$FindBin::Bin/../bsdfdisk-lib.pl";
no warnings qw(once redefine);
local *main::backup_partition_tables = sub { undef };
local *main::_disk_devices = sub { qw(ada0 da1) };
local *main::get_all_mount_points_cached = sub { return ({}, []) };
my $gpart = 1;
sub has_command { $_[0] eq 'gpart' ? $gpart : $_[0] =~ /^(fdisk|bsdlabel)$/ }
my $tmp = tempdir(CLEANUP => 1);
sub tempname { "$tmp/partition.txt" }
my (@calls, $written, $fail);
my $summary = "/dev/da1: 100 cyl 2 hd 5 sec\nPart        Start        Size Type Flags\n 1: 1 600 0xa5 0x80\n";
my ($summary_error, $rounded, $trial_error);
my $tables = <<'TABLES';
=> 40 960 ada0 GPT (4M)
    40 100 1 efi (400K)
   140 300 - free - (1200K)
   440 500 3 freebsd-zfs (2000K)
   940 60 - free - (240K)

=> 1 999 da1 MBR (500K)
    1 600 1 freebsd [active] (300K)
  601 399 - free - (200K)

=> 0 600 da1s1 BSD (300K)
    0 100 - free - (50K)
  100 200 1 freebsd-ufs (100K)
  300 300 - free - (150K)
TABLES
my $label = <<'LABEL';
#        size   offset    fstype
  a:      200      100     4.2BSD
  c:      600        0     unused
  d:        0        0     unused
LABEL

sub backquote_command {
    my ($cmd) = @_;
    push @calls, $cmd;
    $? = 0;
    return $tables if $cmd eq 'gpart show 2>/dev/null';
    return "entries: 128\n" if $cmd eq 'gpart list ada0 2>/dev/null';
    return "ada0 4096 4259840 1040" if $cmd eq 'diskinfo ada0 2>/dev/null';
    return "da1 512 512000 1000" if $cmd eq 'diskinfo da1 2>/dev/null';
    return "  descr: Test disk\n" if $cmd =~ /^geom disk list /;
    if ($cmd =~ /^fdisk -s /) {
        $? = 256 if $summary_error;
        return $summary;
    }
    if ($cmd =~ /^bsdlabel \/dev\//) {
        if ($fail) {
            $? = 256;
            return 'bsdlabel: /dev/da1s1: Input/output error';
        }
        return $label;
    }
    if ($cmd =~ /^(?:bsdlabel -R|fdisk -f)/) {
        open my $fh, '<', tempname() or die $!;
        local $/;
        $written = <$fh>;
        close $fh;
        if ($cmd =~ /^fdisk -f .* -t /) {
            if ($trial_error) {
                $? = 256;
                return 'fdisk test failed';
            }
            my ($n,$type,$start,$size) = $written =~ /^p (\d+) (\d+) (\d+) (\d+)$/m;
            return "$n: <UNUSED>\n" unless $type;
            $start++ if $rounded;
            my $flag = $written =~ /^a $n$/m ? '80 (active)' : '0';
            return sprintf("%d: sysid %d (0x%02x),(type)\n    start %d, size %d (0 Meg), flag %s\n",
                           $n,$type,$type,$start,$size,$flag);
        }
        return '';
    }
    if ($cmd =~ /^gpart (add|create) /) {
        $? = 256 if $fail;
        return '';
    }
    die "Unexpected command: $cmd";
}

ok(is_using_gpart() && !check_fdisk(), 'prefer gpart when both tools exist');
{
    local *main::has_command = sub { 0 };
    ok(check_fdisk(), 'neither tool available');
}
{
    local *main::has_command = sub { $_[0] eq 'disklabel' };
    is(_disklabel_cmd(), 'disklabel', 'legacy disklabel alias');
}
my ($gpt, $mbr) = list_disks_partitions();
ok(!grep(/^fdisk /, @calls), 'modern inventory stays on gpart');
is(scalar(grep /^diskinfo /, @calls), 2, 'one geometry query per disk');
is(scalar(grep /^geom /, @calls), 2, 'one GEOM query per disk');
{
    local *main::_disk_devices = sub { 'da1' };
    my $command = \&backquote_command;
    local *main::backquote_command = sub {
        if ($_[0] =~ /^gpart show /) {
            $? = 256;
            return '';
        }
        return $command->(@_);
    };
    my ($unverified) = list_disks_partitions();
    ok(!$unverified->{scheme} && !$unverified->{no_table}, 'gpart failure does not imply a blank disk');
    ok(!grep(/^fdisk /, @calls), 'never switch to fdisk after a failed gpart probe');
}
is_deeply([map { $_->{'scheme'} } ($gpt,$mbr)], [qw(GPT MBR)], 'separate disks');
is($gpt->{'slices'}[0]{'size'}, 409600, '4K sector size');
my $slice = $mbr->{'slices'}[0];
is($slice->{'active'}, 1, 'read MBR active flag from gpart show');
is($slice->{'parts'}[0]{'device'}, '/dev/da1s1a', 'BSD provider');
is(scalar(grep /^gpart /, @calls), 1, 'one gpart query for disks and nested tables');
my $free = slice_free_ranges($gpt);
is_deeply([default_block_range($free)], [140,439], 'largest gap in the middle');
is_deeply([default_block_range($free,940,999)], [940,999], 'explicit last gap');
is_deeply([default_block_range($free,140,440)], [], 'stale selection rejected');
is_deeply([default_block_range([[0,1]])], [], 'skip unusable single block');
is_deeply([default_block_range(partition_free_ranges($slice))], [300,599], 'slice-relative gap');

@calls = ();
my $new = {number=>2, startblock=>140, blocks=>300, type=>'freebsd-ufs'};
for my $bad ({number=>0}, {number=>1}, {startblock=>139}, {blocks=>301},
             {startblock=>940, blocks=>61}, {type=>'invalid'}) {
    ok(create_slice($gpt, {%$new,%$bad}), 'invalid slice refused');
}
ok(create_slice({%$gpt,corrupt=>1}, {%$new}), 'refuse corrupt table');
is_deeply(\@calls, [], 'invalid requests never write');
$fail = 1;
ok(create_slice($gpt,{%$new}), 'empty error output is still a failure');
$fail = 0;
@calls = ();
is(create_slice($gpt,$new), undef, 'fill an exact gap');
is_deeply(\@calls, ['gpart add -i 2 -t freebsd-ufs -b 140 -s 300 -l ada0p2 ada0 2>&1'],
    'single operation selects the requested GPT index and label');
is($new->{'device'}, '/dev/ada0p2', 'correct provider');
is_deeply(slice_free_ranges($gpt), [], 'discard stale free ranges');

my $outer = {number=>4,startblock=>601,blocks=>399,type=>'freebsd'};
my %types = map { @$_ } list_partition_types('MBR');
like($types{ntfs},qr/NTFS.*exFAT/,'MBR type 7 identifies both filesystem options');
ok($types{'linux-data'} && !$types{linux},'offer the gpart Linux data alias');
for my $type (qw(linux-data ntfs)) {
    my $data = {%$outer,type=>$type};
    is(create_slice({%$mbr},$data),undef,"create MBR $type");
    is($calls[-1],"gpart add -i 4 -t $type -b 601 -s 399 da1 2>&1","correct MBR $type command");
    ok(!can_initialize_slice($mbr,$data),'no BSD label on a data slice');
}
is(create_slice($mbr,$outer), undef, 'MBR non-sequential index');
is($calls[-1], 'gpart add -i 4 -t freebsd -b 601 -s 399 da1 2>&1', 'no GPT label on MBR');
is($outer->{'device'}, '/dev/da1s4', 'correct MBR provider');
@calls = ();
my $part = {letter=>'b',startblock=>0,blocks=>100,type=>'freebsd-swap'};
for my $bad ({letter=>'c'}, {letter=>'a'}, {blocks=>101}, {startblock=>299},
             {startblock=>501}, {blocks=>0}, {type=>'invalid'}) {
    ok(create_partition($mbr,$slice,{%$part,%$bad}), 'invalid inner partition refused');
}
ok(create_partition($gpt,$slice,{%$part}), 'no BSD initialization on GPT');
ok(create_partition($mbr,{%$slice,type=>'ntfs'},{%$part}), 'no BSD initialization on NTFS');
is_deeply(\@calls, [], 'validation precedes label creation');
is(create_partition($mbr,$slice,$part), undef, 'adjacent partition at zero');
is_deeply(\@calls, ['gpart add -i 2 -t freebsd-swap -b 0 -s 100 da1s1 2>&1'],
    'zero offset is explicit and existing label is reused');
{
    local *fdisk::device_status = sub { () };
    local *main::checked_provider = sub { {mode=>'r0w0e0'} };
    ok(create_partition($mbr,{%$outer,used=>'/data'},{%$part}), 'busy slice cannot be initialized');
    is(create_partition($mbr,$outer,{%$part}), undef, 'initialize new FreeBSD slice');
}
is($calls[-2], 'gpart create -s BSD da1s4 2>&1', 'initialize only the selected slice');

$gpart = 0;
ok(!is_using_gpart() && !check_fdisk(), 'fdisk alone is supported');
local *main::_disk_devices = sub { 'da1' };
@calls = ();
my ($legacy) = list_disks_partitions();
my $s = $legacy->{'slices'}[0];
ok(!grep(/^gpart /, @calls), 'legacy inventory needs no gpart');
is($legacy->{scheme}, 'MBR', 'FreeBSD summary recognized');
is_deeply(slice_free_ranges($legacy), [[605,1000]], 'align the usable range for fdisk');
is_deeply([adjacent_space($legacy,$s)], [0,399], 'report the actual gap before alignment');
is(_fdisk_type_code('83'),131,'Webmin numeric tag is hexadecimal');
is(_fdisk_type_code('a5'),165,'FreeBSD tag');
is(_fdisk_type_code('165'),165,'unambiguous decimal compatibility');
is(_fdisk_summary("Part Start Size Type Flags\n 1: 5 995 0x07 0x00\n", {blocks=>1000})->[0]{type},
    '7','normalize padded tags for Webmin');
for my $bad ('junk',' 2: 601 399 0xee 0x00',' 2: 601 399 0x83 0x01',' 2: 600 400 0x83 0x00',
             ' 1: 601 399 0x83 0x00',' 2: 601 400 0x83 0x00') {
    ok(!_fdisk_summary("$summary$bad\n",{blocks=>1000}), "reject unsafe summary row $bad");
}
$summary_error = 1;
my ($unreadable) = list_disks_partitions();
ok(!$unreadable->{scheme} && !@{$unreadable->{slices}}, 'ignore output after fdisk read failure');
ok($unreadable->{corrupt}, 'failed fdisk read is distinct from an empty disk');
is_deeply(slice_free_ranges($unreadable), [], 'never offer space after a failed fdisk read');
$summary_error = 0;
is($s->{'blocks'},600,'fdisk summary reports length');
is_deeply([map { [@{$_}{qw(letter startblock blocks size)}] } @{$s->{'parts'}}],
          [['a',100,200,102400]], 'disklabel size and offset, skip raw and empty slots');
is_deeply(partition_free_ranges($s),[[16,100],[300,600]],'reserve bootstrap sectors');
my $bsd = {letter=>'b',startblock=>300,blocks=>300,type=>'swap'};
is(create_partition($legacy,$s,$bsd),undef,'legacy partition up to final block');
like($written,qr/^  b: 300 300 swap$/m,'restore file contains the new row');
like($written,qr/^  c: +600 +0 +unused$/m,'raw entry unchanged');
$label .= "  d: 10 305 swap\n";
ok(create_partition($legacy,$s,$bsd),'recheck overlap on fresh disklabel');
@calls = ();
$fail = 1;
like(create_partition($legacy,$s,$bsd),qr/Input\/output error/,'surface label read failure');
is_deeply(\@calls,['bsdlabel /dev/da1s1 2>&1'],'no reinitialization after an I/O failure');
my ($failed_label) = list_disks_partitions();
ok(!new_partition_defaults($failed_label,$failed_label->{slices}[0]),
    'no free space advertised on an unreadable BSD label');
$fail = 0;
is(_fdisk_apply_config('/dev/da1',"p 2 165 601 399\n"),undef,'fdisk writer');
is($written,"p 2 165 601 399\n",'fdisk receives complete config');
@calls = ();
$rounded = 1;
is(_fdisk_apply_config('/dev/da1',"p 2 165 601 399\n"),$text{fdisk_egeometry},
    'reject silent rounding');
$rounded = 0;
$trial_error = 1;
is(_fdisk_apply_config('/dev/da1',"p 2 165 605 395\n"),'fdisk test failed','surface dry run errors');
$trial_error = 0;
ok(!grep(!/ -t /, @calls),'no write after either failed trial');

# Exercise the CGI paths with the same simulated disk inventory.
our %in;
our $module_config_directory = '/mock';
local $ENV{'REQUEST_METHOD'} = 'POST';
sub lock_file { 1 }
sub unlock_file {}
my @logged;
sub ReadParse {}
sub error_setup {}
sub error { die "$_[0]\n" }
sub webmin_log { push @logged, $_[2] }
sub html_escape { $_[0] // '' }
sub urlize { $_[0] }
sub ui_table_row { $_[1] // '' }
sub ui_textbox { "$_[0]=$_[1]\n" }
sub ui_hidden { "$_[0]=$_[1]\n" }
sub run_cgi {
    my ($file, %fields) = @_;
    local %in = %fields;
    local $INC{'./bsdfdisk-lib.pl'} = 1;
    local *STDOUT;
    my $output = '';
    open STDOUT, '>', \$output or die $!;
    @calls = @logged = ();
    do "$FindBin::Bin/../$file.cgi";
    return $@ || $output;
}
{
    no strict 'refs';
    for my $fn (qw(ui_print_header ui_print_footer ui_hr ui_subheading
        ui_table_start ui_table_end ui_form_start ui_form_end ui_columns_start
        ui_columns_end ui_columns_row ui_select ui_yesno_radio safe_nice_size
        fdisk::device_status fdisk::device_status_link get_partition_role)) {
        *{$fn} = sub { '' };
    }
}
{
    local $fdisk::has_parted = 1;
    local *fdisk::list_tags = sub { $fdisk::has_parted ? ('ext2') : qw(0 7 82 83 a5 ee) };
    local *fdisk::tag_name = sub { $_[0] };
    is_deeply([fdisk_slice_tags()], [qw(7 82 83 a5)], 'filter empty and protective MBR entries');
    is($fdisk::has_parted, 1, 'leave Webmin fdisk configuration intact');
    like(run_cgi('slice_form',device=>'/dev/da1'),qr/start=605\nend=999/,
         'legacy form offers track and cylinder boundaries');
    my %req = (device=>'/dev/da1',scheme=>'MBR',number=>2,start=>605,end=>999,type=>'83');
    like(run_cgi('create_slice', %req),qr/nslice_done/,'create legacy slice');
    like($written,qr/^p 2 131 605 395$/m,'send decimal code and correct length');
    is(scalar(grep /^fdisk -f /,@calls),2,'test then apply');
    ok(!grep(/^gpart /,@calls),'no gpart call during legacy creation');
    for my $bad (qw(0 ee ext2)) {
        like(run_cgi('create_slice',%req,type=>$bad),qr/nslice_failed/,'invalid legacy type');
        ok(!grep(/^fdisk -f /,@calls),'invalid type never reaches fdisk');
    }
    my $old = {number=>2,device=>'/dev/da1s2',type=>'83',startblock=>605,blocks=>395};
    is(modify_slice($legacy,$old,{%$old,type=>'82'}),undef,'modify legacy slice');
    like($written, qr/^p 2 130 605 395$/m,'type change retains both boundaries');
    is(modify_slice($legacy,$old,{%$old,active=>1}),undef,'mark legacy slice active');
    like($written,qr/^a 2$/m,'fdisk active flag instruction');
    ok(delete_slice($legacy,$s),'active slice protected from deletion');
    is(delete_slice($legacy,$old),undef,'delete idle legacy slice');
    like($written,qr/^p 2 0 0 0$/m,'explicit delete clears only the selected entry');
    my $a = $s->{parts}[0];
    is(save_partition($legacy,$s,{%$a,type=>'swap'},$a), undef, 'modify nested BSD partition');
    like($written,qr/^  a: 200 100 swap$/m,'BSD type changed at original offset');
    is(delete_partition($legacy,$s,$a), undef, 'delete nested BSD partition');
    like($written,qr/^  a: 0 0 unused$/m, 'clear the selected letter');
    like($written,qr/^  c: +600 +0 +unused$/m,'preserve raw entry on delete');
    ok(!grep(/^gpart /,@calls),'no gpart call during legacy modification or deletion');
}
$gpart = 1;
local *main::_disk_devices = sub { qw(ada0 da1) };
local *main::get_all_zfs_info = sub { {} };
my %request = (device=>'/dev/ada0',scheme=>'GPT',number=>2,start=>140,
               end=>439,type=>'freebsd-ufs',makepart=>1);
my $form = run_cgi('slice_form',device=>'/dev/ada0');
like($form,qr/scheme=GPT/,'form remembers table scheme');
like($form,qr/start=256\nend=439/,'form aligns default to 1 MiB on 4K disk');
is(aligned_start(40,4000,512,0),2048,'512 byte sectors');
is(aligned_start(0,3000,512,63),1985,'align to physical disk inside MBR slice');
is(aligned_start(10,20,512,0),10,'keep small gap');
is(size_in_blocks('0,5','GiB',4096),131072,'Hungarian decimal comma');
is(size_in_blocks('1','TiB',512),2147483648,'TiB conversion');
is(size_in_blocks('0.001','MiB',512),3,'round up to a sector');
ok(!size_in_blocks('-1','MiB',512),'no negative lengths');
is(creation_end({start=>140,unit=>'max'},4096,[[140,440]]),439,'maximum within gap');
is(creation_end({start=>140,unit=>'MiB',length=>1},4096,[[140,440]]),395,'explicit length');
like(run_cgi('slice_form',device=>'/dev/ada0',start=>940,end=>999),
     qr/start=940\nend=999/,'clicked range wins');
like(run_cgi('part_form',device=>'/dev/da1',slice=>1),qr/start=300\nend=599/,
     'BSD form stays inside the slice');
like(run_cgi('create_slice',%request,scheme=>'MBR'),qr/Cannot verify/,
     'reject changed scheme');
ok(!grep(/^gpart (add|modify|create)/,@calls),'no write on stale form');
like(run_cgi('create_slice',%request,number=>1),qr/nslice_eclash/,
     'reject reused index');
is_deeply(\@logged,[],'no success log for a clash');
like(run_cgi('create_slice',%request),qr/nslice_done/,'successful CGI creation');
is_deeply(\@logged,['/dev/ada0p2'],'log the selected GPT provider');
is_deeply([grep /^gpart (?:add|modify|create)/,@calls],
    ['gpart add -i 2 -t freebsd-ufs -b 140 -s 300 -l ada0p2 ada0 2>&1'],
    'no duplicate labels or BSD initialization on GPT');
my %inner = (device=>'/dev/da1',slice=>1,letter=>'b',start=>300,end=>599,
             type=>'freebsd-ufs');
like(run_cgi('create_part',%inner,end=>600),qr/npart_emax/,'end outside slice');
ok(!grep(/^gpart (add|modify|create)/,@calls),'out-of-bounds request never writes');
like(run_cgi('create_part',%inner),qr/npart_done/,'inner partition created');
is_deeply(\@logged,['/dev/da1s1b'],'log the BSD provider');
$tables = '';
{
    my $obj = { device=>'/dev/da1s1', type=>'freebsd', number=>1, parts=>[],
                startblock=>1, blocks=>600, active=>0 };
    local *main::checked_provider = sub { return {mode=>'r0w0e0'} };
    my @actions;
    local *main::backquote_command = sub { push @actions, $_[0]; $? = 256; return '' };
    ok(delete_slice($mbr, {%$obj, used=>'/data'}), 'mounted slice protected');
    ok(delete_slice($mbr, {%$obj, active=>1}), 'active slice protected');
    ok(delete_slice($mbr, {%$obj, parts=>[{used=>'swap'}]}), 'busy child protects container');
    ok(delete_slice($mbr,$obj,'stale'), 'stale confirmation refused');
    is(scalar @actions,0,'no write for protected devices');
    is(delete_slice($mbr,$obj),$text{'write_failed'},'silent failure reported');
    is(modify_slice($mbr,$obj,{%$obj,active=>1}),$text{'write_failed'},'report flag failure');
    is($actions[-1], 'gpart set -a active -i 1 da1 2>&1','only flag changed');
    local $ENV{'REQUEST_METHOD'} = 'GET';
    eval { begin_disk_write() };
    like($@,qr/submit/i,'GET refused');
}
like(run_cgi('create_slice',%request,scheme=>undef),qr/Cannot verify/,
     'a missing table cannot be initialized by a stale submission');
ok(!grep(/^gpart (add|modify|create)/,@calls),'no write after table disappeared');
{
    my %counts;
    local *main::has_command = sub { $_[0] ne 'glabel' };
    local *main::backquote_command = sub {
        $counts{$_[0]}++;
        $? = 0;
        return "=> 40 400 ada0 GPT (2M)\n    40 400 1 data set (2M)\n" if $_[0] =~ /show -l/;
        return "ufs\n" if $_[0] =~ /^fstyp/;
        return '';
    };
    {
        local $main::bsdfdisk_reads = {};
        for (1..3) {
            detect_filesystem_type('/dev/ada0p1');
            build_zfs_devices_cache();
            my $ds = get_disk_structure('ada0');
            is($ds->{entries}[0]{label},'data set','label with spaces retained');
        }
        is_deeply([sort values %counts],[1,1,1,1],'four distinct probes each run once');
    }
    detect_filesystem_type('/dev/ada0p1');
    is($counts{'fstyp -u /dev/ada0p1 2>&1'},2,'fresh read outside display request');
}
done_testing();
