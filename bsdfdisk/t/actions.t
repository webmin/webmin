use strict;
use warnings;
use Test::More;
use FindBin;

# Exercise the CGI controls and the label POST without Webmin or real disks.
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
sub has_command { $_[0] =~ /^(gpart|glabel|zpool|zfs|fstyp)$/ }
sub html_escape { $_[0] }
sub urlize { $_[0] }
sub nice_size { "$_[0] bytes" }
sub text {
    my ($key, @args) = @_;
    my $value = $text{$key} // $key;
    $value =~ s/\$(\d+)/$args[$1-1]/g;
    return $value;
}
sub fdisk::device_status { () }
sub fdisk::device_status_link { '' }
sub ui_table_row { "$_[0] = $_[1]\n" }
sub ui_columns_row { join(' ', @{$_[0]}) . "\n" }
sub ui_links_row { join(' ', @{$_[0]}) . "\n" }
sub ui_form_start { "<form action='$_[0]'>" }
sub ui_textbox { "$_[0]=[$_[1]]".($_[5] // '') }
sub ui_checkbox { join ' ', @_ }
my (%hidden, @calls, @logs, @writes, $locked, $backups);
sub ui_hidden { $hidden{$_[0]} = $_[1]; return '' }
sub lock_file { $locked = 1 }
sub unlock_file { $locked = 0 }
sub webmin_log { push @logs, [@_] }
sub additional_log {}
sub ui_print_unbuffered_header {}
sub redirect { print "redirect $_[0]\n" }
require "$FindBin::Bin/../bsdfdisk-lib.pl";
local $INC{'./bsdfdisk-lib.pl'} = 1;
no warnings qw(once redefine);
my $real_buttons = \&show_filesystem_buttons;
{
    no strict 'refs';
    for my $fn (qw(ui_print_header ui_print_footer ui_hr ui_table_hr
        ui_table_start ui_table_end ui_form_end ui_columns_start
        ui_columns_end ui_select ui_yesno_radio ui_alert_box ui_buttons_start
        ui_buttons_end ui_progress show_filesystem_buttons get_partition_role)) {
        *{$fn} = sub { '' };
    }
}
local *main::_disk_devices = sub { 'da3' };
local *main::get_all_mount_points_cached = sub { ({},[]) };
local *main::backup_partition_tables = sub { $backups++; return undef };
my $tables = <<'TABLES';
=> 40 50782535600 da3 GPT (24T)
   40 1024 1 freebsd-boot (512K)
   1064 50782534576 2 freebsd-zfs (24T)
TABLES
my ($label,$uuid,$mode,$extra,$limit,$fail) =
    ('ES5','abcdef01-1234-5678-9876-123456789012','r0w0e0','-',128,'');
my $geom_label;
my $signature = 'ufs';
sub backquote_command {
    my ($cmd) = @_;
    push @calls, $cmd;
    $? = 0;
    if ($cmd =~ m{^fstyp -u (/dev/da3[sp]2) 2>&1$}) {
        return "$signature\n" if length $signature;
        $? = 256;
        return "fstyp: $1: filesystem not recognized\n";
    }
    return 'da3 512 ' . (50782535680 * 512) . ' 50782535680' if $cmd =~ /^diskinfo /;
    return "Geom name: da3\n  descr: Test disk\n  Mode: $mode\n" if $cmd =~ /^geom disk list /;
    return $tables if $cmd eq 'gpart show 2>/dev/null';
    if ($cmd eq 'gpart show -l da3 2>&1') {
        my $labels = $tables;
        $labels =~ s/freebsd-boot/ES5BOOT/;
        $labels =~ s/freebsd-zfs/$label/;
        return $labels;
    }
    if ($cmd eq 'gpart list da3 2>/dev/null') {
        my $bytes = 50782534576 * 512;
        my $out = <<LIST;
Geom name: da3
modified: false
state: OK
entries: $limit
scheme: GPT
Providers:
1. Name: da3p2
   Mediasize: $bytes (24T)
   Sectorsize: 512
   Mode: $mode
   rawuuid: $uuid
   label: $label
   type: freebsd-zfs
   index: 2
   end: 50782535639
   start: 1064
2. Name: da3p1
   label: ES5BOOT
   index: 1
   type: freebsd-boot
Consumers:
1. Name: da3
LIST
        $out =~ s/^   label: .*\n//m if $fail eq 'missing';
        return $out;
    }
    return '' if $cmd eq 'zpool get bootfs 2>/dev/null';
    return "storage\tfilesystem\nstorage/1\tfilesystem\n"
        if $cmd eq 'zfs list -H -r -t filesystem,volume -o name,type storage 2>/dev/null';
    return "gptid/$uuid N/A da3p2\n" if $cmd =~ /^glabel status/;
    if ($cmd eq 'glabel dump /dev/da3s2 2>/dev/null') {
        return '' unless defined $geom_label;
        return "Metadata on /dev/da3s2:\n    Magic string: GEOM::LABEL\n"
             . "Metadata version: 2\n           Label: $geom_label\n";
    }
    if ($cmd =~ m{^glabel label (\w+) /dev/da3s2 2>&1$}) {
        die 'unlocked write' unless $locked;
        push @writes, $cmd;
        $geom_label = $1;
        return '';
    }
    if ($cmd eq 'newfs -L Archive /dev/da3s2 2>&1') {
        push @writes, $cmd;
        return '';
    }
    if ($cmd =~ /^zpool status /) {
        return '' if $mode eq 'r0w0e0';
        return <<'STATUS';
  pool: storage
 state: ONLINE
config:
        NAME           STATE     READ WRITE CKSUM
        storage        ONLINE       0     0     0
          /dev/da3p2   ONLINE       0     0     0
errors: No known data errors
STATUS
    }
    return "storage\t1001\tONLINE\toff\t25000000000000\t$extra\t-\n"
      if $cmd =~ /^zpool list -Hp -o name,guid,health,readonly,size,expandsize,checkpoint storage /;
    if ($cmd =~ /^gpart modify -i 2 -l (\w+) da3 2>&1$/) {
        die 'unlocked write' unless $locked;
        push @writes, $cmd;
        $label = $1 unless $fail;
        $? = 256 if $fail eq 'command';
        return '';
    }
    die "Unexpected command: $cmd";
}

sub page {
    my ($file, %fields) = @_;
    local %in = (device=>'/dev/da3',slice=>2,%fields);
    local $ENV{'REQUEST_METHOD'} = $file =~ /^(save_slice_label|newfs)$/ || $fields{repair} ? 'POST' : 'GET';
    @calls = @logs = @writes = ();
    %hidden = ();
    $locked = $backups = 0;
    local *STDOUT;
    my $output = '';
    open STDOUT, '>', \$output or die $!;
    do "$FindBin::Bin/../$file.cgi";
    return $@ || $output;
}

{
    local *main::has_command = sub { $_[0] eq 'fdisk' };
    local *fdisk::tag_name = sub { $_[0] eq '7' ? 'NTFS' : die 'wrong tag' };
    my $command = \&backquote_command;
    local *main::backquote_command = sub {
        if ($_[0] =~ /^fdisk -s /) {
            $? = 0;
            return "Part Start Size Type Flags\n 2: 63 500 0x07 0x00\n";
        }
        return $command->(@_);
    };
    my $legacy = page('edit_disk',debug=>1);
    like($legacy,qr{FreeBSD fdisk output.*fdisk -s /dev/da3.*NTFS}s,'legacy debug and type description');
    unlike($legacy,qr/Advanced disk operations|gpart show/,'no gpart-only controls on legacy MBR');
    ok(!grep(/^gpart /,@calls),'legacy disk page makes no gpart calls');
}
my @bad_labels = ("k\x{f6}ztes", "\xc3\xa9s", "New\nlabel", "End\n", "a\x1bb", "a\0b",
                  '  name', 'name ', 'two words', 'a/b', 'a\\b', 'a.b', 'a$b', 'a;b', '%20', 'a"b');
for my $rule (['GPT',36], ['MBR',15], ['UFS',31]) {
    my ($kind,$limit) = @$rule;
    ok(!label_input_error($kind, 'Disk_0-9'),"$kind accepts simple ASCII labels");
    ok(!label_input_error($kind, '0'),"$kind accepts zero");
    ok(!label_input_error($kind, 'A' x $limit),"$kind accepts maximum length");
    ok(label_input_error($kind, 'A' x ($limit + 1)),"$kind rejects overlong labels");
    ok(!grep(!label_input_error($kind, $_), @bad_labels),"$kind rejects accents, whitespace and escapes");
}
ok(label_input_error('MBR','-name'),'GEOM does not accept a leading hyphen');
my $html = page('edit_disk');
like($html,qr/Advanced disk operations.*Destroy Partition Table/s,'idle disk offers table removal under advanced operations');
like($html,qr/ES5BOOT.*ES5/s,'both existing GPT partitions visible');
like($html,qr/bsd-track.*?UFS \(GPT: ZFS\).*?bsd-legend.*?UFS \(GPT: ZFS\).*?<\/section>.*?UFS \(GPT: ZFS\)/s,
    'map, legend and table distinguish UFS from GPT type');
is(scalar(grep /^fstyp /,@calls),1,'one probe for the data partition');
like($html,qr/bsd-scale.*bsd-hint.*<div class="bsd-track"/s,'hint beside button before map');
unlike($html,qr/slice_form\.cgi/,'no creation link for the reserved GPT edges');
unlike($html,qr/#ufs-management/,'a mismatched GPT entry has no UFS shortcut');
{
    $signature = 'exfat';
    my $disk_view = page('edit_disk');
    like($disk_view,qr{FreeBSD ZFS / exFAT signature.*GPT reserves this partition for ZFS.*exFAT signature}s,
        'disk map and table separate GPT purpose and previous filesystem evidence');
    $signature = 'ufs';
}
{
    my $full = $tables;
    $tables =~ s/freebsd-zfs/freebsd-ufs/;
    unlike(page('edit_disk'),qr/#ufs-management|>Manage</,'no UFS management shortcut on the disk page');
    $tables = $full;
}
{
    my $full = $tables;
    $tables = '';
    my $empty = page('edit_disk');
    like($empty,qr/Create GPT Partition Table.*Create MBR Partition Table/s,'blank disk offers table initialization');
    unlike($empty,qr/Destroy Partition Table/,'nothing to remove on a blank disk');
    $tables = $full;
    $tables =~ s/1064 50782534576/1064 1 - free - (512B)\n   1065 50782534575/;
    unlike(page('edit_disk'),qr/slice_form\.cgi/,'one block is too small even for the gap link');
    $tables =~ s/1064 1 - free - \(512B\)\n   1065 50782534575/1064 2 - free - (1K)\n   1066 50782534574/;
    $html = page('edit_disk');
    is(scalar(() = $html =~ /Create a new slice/g),1,'one button for a usable gap');
    is(scalar(() = $html =~ /start=1064&amp;end=1065/g),3,'map, legend and table agree');
    my @layout = $html =~ /flex-grow:\d+;background:(#[0-9a-f]{6})/g;
    my @extent = $html =~ /--bsd-extent-color:(#[0-9a-f]{6})/g;
    is_deeply(\@extent,['#247c8b','#258251','#b74240'],'other, free and detected UFS on a ZFS-type partition');
    is_deeply(\@extent,[@layout[1..3]],'row colors match corresponding regions between reserved edges');
    is(scalar(grep /^gpart list /,@calls),1,'one table detail query per page');
    $limit = 2;
    $html = page('edit_disk');
    like($html,qr/Free space/,'show unused blocks when GPT indices are exhausted');
    unlike($html,qr/slice_form\.cgi/,'no creation links on a full GPT table');
    $limit = 128;
    $tables = $full;
}
$html = page('edit_slice');
like($html,qr/GPT partition label = <tt>ES5/,'selected GPT label');
like($html,qr/Detected filesystem = UFS \(GPT: ZFS\).*differs/s,'mismatch visible on the slice');
like(page('newfs',free_def=>1,label_def=>1),qr/UFS formatting is disabled/,'never silently format a ZFS partition as UFS');
is_deeply(\@writes,[],'wrong target never executes newfs');
$signature = 'zfs';
is(ufs_target_error({scheme=>'GPT'},{device=>'/dev/da3p2',type=>'freebsd-ufs'}),
    $text{'ufs_zfs_member'},'protect a ZFS signature even on a UFS partition');
$signature = 'ufs';
like($html,qr/change_slice_label\.cgi/,'label action available on verified idle slice');
unlike($html,qr/bsd-label-warning|Override Warning/,'no warning for editable label');
unlike($html,qr/part_form\.cgi|expand\.cgi/,'no BSD creation or expansion for unused GPT ZFS');
ok(!grep(/^zpool status -P/, @calls),'skip expansion probes on idle providers');
$mode = 'r1w1e1';
my $busy_disk = page('edit_disk');
like($busy_disk,qr/<summary style="background:#ffe0e0!important.*Advanced disk operations/s,'red advanced heading');
like($busy_disk,qr{disabled>Destroy Partition Table</button>.*da3p2.*Active ZFS pool storage}s,'disabled action names the busy provider and pool');
ok(!$hidden{operation},'no removal form on busy disk');
$html = page('edit_slice');
like($html,qr{Filesystems</th><td>1</td>.*Volumes \(zvols\)</th><td>0</td>}s,
    'Edit Slice shows one child filesystem and no volumes');
unlike($html,qr/expand\.cgi/,'no expansion when the pool has no spare capacity');
like($html,qr/role="status".*Current size of ZFS pool storage is 25000000000000 bytes.*No additional capacity/,
    'Edit Slice shows the checked pool capacity even without alerts or expansion button');
like($html,qr/id="bsd-label-action" hidden><form action='change_slice_label\.cgi'/,'hide label action on an active ZFS member');
like($html,qr/ES5<\/tt>.*?bsd-label-warning.*?active ZFS pool storage\..*old label/s,
    'explain the pool-specific risk at the label');
like($html,qr/Override Warning.*id="bsd-label-action" hidden.*btn-danger.*Change Label/s,
    'override reveals only a hidden red label action');
unlike($html,qr/delete_slice\.cgi|resize\.cgi/,'override never enables other operations');
like($html,qr{disabled>Delete Slice</button>.*active ZFS pool storage},'explain active membership beside disabled deletion');
like($html,qr/disabled>Resize ZFS Partition<\/button>.*There is no free space immediately after/,
    'explain missing growth space without submitting any form');
{
    # The final ZFS partition has a gap on its left, but no usable tail.
    my $old = $tables;
    $tables =~ s/40 1024 1 freebsd-boot \(512K\)/40 512 1 freebsd-boot (256K)\n  552 512 - free - (256K)/;
    my $last = page('edit_slice');
    like($last,qr{disabled>Resize ZFS Partition</button>.*\Q$text{pool_resize_before}\E}s,
        'explain why the gap before the live ZFS partition cannot be used');
    unlike($last,qr{action='resize\.cgi'},'no growth action when free space is only before the partition');
    $tables = $old;
}
unlike(page('edit_slice',slice=>1),qr/change_slice_label\.cgi/,'boot label protected');
like(page('edit_slice',slice=>1),qr/not recommended for boot slices/,'explain boot protection');
like(page('edit_slice',slice=>1),qr{Delete Boot Partition</button>},'boot review available beside a busy sibling');
is($hidden{operation},'delete_boot','boot review uses dedicated operation');
like($html,qr/ZFS datasets/,'keep dataset management on an active ZFS member');
like($html,qr/bsd-action.*?flex-wrap:wrap;gap:\.45em 1em.*?ZFS datasets.*?overflow-wrap:anywhere/s,
    'description wraps beside the action with a uniform gap');
{
    # Exercise the actual Edit Slice button as well as the resize handler.
    my $old = $tables;
    $tables =~ s/50782534576 2 freebsd-zfs \(24T\)/50782532528 2 freebsd-zfs (24T)\n   50782533592 2048 - free - (1M)/;
    local *main::has_command = sub { $_[0] =~ /^(gpart|glabel|zpool|fstyp|zdb)$/ };
    my $original = \&main::backquote_command;
    my $efi = 'ada0p1';
    my $tail = '';
    local *main::backquote_command = sub {
        my ($cmd) = @_;
        $? = 0;
        return "storage\n" if $cmd eq 'zpool get -H -o value bootfs storage 2>/dev/null';
        return "zroot/ROOT/default / zfs rw 0 0\n/dev/$efi /boot/efi msdosfs rw 2 2\n"
            if $cmd eq 'mount -p 2>/dev/null';
        if ($cmd eq 'zdb -l /dev/da3p2 2>/dev/null') {
            $? = 256 if $tail;
            return "LABEL 0\n name: 'storage'\n pool_guid: 1001\n guid: 2020\n$tail";
        }
        my $reply = $original->($cmd);
        if ($cmd eq 'gpart list da3 2>/dev/null') {
            my $bytes = 50782532528 * 512;
            $reply =~ s/Mediasize: \d+/Mediasize: $bytes/;
            $reply =~ s/end: 50782535639/end: 50782533591/;
        }
        return $reply;
    };
    like(page('edit_slice'),qr/resize\.cgi.*?type="submit">Resize ZFS Partition/s,'active button with external bootfs and separate EFI disk');
    {
        my $prior_mode = $mode;
        my $prior_signature = $signature;
        ($mode,$signature) = ('r0w0e0','');
        my $original = \&main::backquote_command;
        local *main::backquote_command = sub {
            if ($_[0] eq 'zdb -l /dev/da3p2 2>/dev/null') { $?=512; return '' }
            return $original->(@_);
        };
        my $new = page('edit_slice');
        like($new,qr/resize\.cgi.*before creating a pool.*pool\.cgi.*Create ZFS Pool/s,
            'idle new GPT ZFS entry can grow before pool creation');
        $signature = 'ufs';
        unlike(page('edit_slice'),qr/resize\.cgi|action='pool\.cgi'/,'old UFS signature excludes the new partition actions');
        $signature = 'exfat';
        local *main::read_exfat_boot_regions = sub { "\0" x (24*512) };
        my $reuse = page('edit_slice');
        like($reuse,qr/exFAT signature.*boot regions could not be verified.*Create ZFS Pool.*overwrites exFAT/s,
            'distinguish the old signature from the intended pool and warn before creation');
        unlike($reuse,qr/Do not reformat to correct/,'omit contradictory generic hint');
        is(scalar(grep { /^fstyp -u \/dev\/da3p2 / } @calls),1,'one filesystem probe per display');
        unlike($reuse,qr/Create UFS Filesystem|before creating a pool/,'no UFS or empty-slice action');
        {
            local *main::exfat_layout_state = sub { 'fits' };
            like(page('edit_slice'),qr/To keep exFAT.*Microsoft Basic Data.*Create ZFS Pool/s,'offer both choices when the volume fits');
            local *main::exfat_layout_state = sub { 'oversize' };
            my $short=page('edit_slice');
            like($short,qr/Do not mount it/,'warn on truncated volume');
            unlike($short,qr/To keep exFAT/,'a type change cannot repair a truncated volume');
        }
        {
            local *main::read_exfat_boot_regions = sub { undef };
            like(page('edit_slice'),qr/Pool creation is blocked.*disabled[^>]*>Create ZFS Pool/s,'failed read blocks replacement');
        }
        ($mode,$signature) = ($prior_mode,$prior_signature);
    }
    like(page('edit_slice'),qr/export_pool\.cgi.*?type="submit">Export ZFS Pool/s,'offer export for verified external pool');
    $tail = " labels = 0 1\nfailed to unpack label 2\nfailed to unpack label 3\n";
    my $partial = page('edit_slice');
    like($partial,qr/\Q$text{pool_export_partial}\E.*export_pool\.cgi.*?>Export ZFS Pool/s,
        'warn about unreadable end labels beside export');
    unlike($partial,qr/delete_slice\.cgi|resize\.cgi/,'partial labels do not enable deletion or growth');
    $efi = 'da3p1';
    unlike(page('edit_slice'),qr/export_pool\.cgi/,'no export for the running EFI disk');
    like(page('edit_slice'),qr{disabled>Resize ZFS Partition</button>.*EFI partition /dev/da3p1},
        'same-disk EFI blocks resize with specific reason');
    $tables = $old;
}
$extra = 1048576;
$html = page('edit_slice');
like($html,qr/expand\.cgi.*?>Check ZFS expansion/s,'internal ZFS capacity despite zero outer gap');
like($html,qr{ZFS reports 1048576 bytes of expandable space on /dev/da3p2},
    'pending pool expansion is visible after returning to Edit Slice');
is(scalar(grep /^gpart list /,@calls),1,'reuse provider details in display request');
{
    my $form = page('change_slice_label',override=>1);
    like($form,qr/backups\.cgi.*?>Back up now.*Type \/dev\/da3p2/s,'offer backup before confirmation');
    my %args = (%hidden,label=>'ES6');
    like(page('save_slice_label',%args),qr/full device path/,'require explicit confirmation');
    $args{confirm_device} = '/dev/da3p2';
    like(page('save_slice_label',%args,override_state=>'stale'),qr/partition changed/,'check pool and usage');
    like(page('save_slice_label',%args,identity=>'stale'),qr/partition changed/,'check partition identity');
    {
        local *main::backup_partition_tables = sub { $mode = 'r0w0e0'; return undef };
        like(page('save_slice_label',%args),qr/partition changed/,'usage changed during backup');
        is_deeply(\@writes,[],'no stale override after pool state change');
        $mode = 'r1w1e1';
    }
    {
        local *main::backup_partition_tables = sub { 'Backup failed' };
        like(page('save_slice_label',%args),qr/Backup failed/,'backup failure stops override');
        is_deeply(\@writes,[],'no write after backup failure');
    }
    like(page('save_slice_label',%args),qr/redirect edit_slice/,'explicit override on a busy GPT member');
    is($backups,1,'automatic table backup even when overriding');
    is_deeply(\@writes,['gpart modify -i 2 -l ES6 da3 2>&1'],'no force or pool operation');
    is($logs[0][3]{override},1,'record the override');
    $label = 'ES5';
}
$mode = 'r0w0e0';
{
    my $part = {letter=>'a',type=>'freebsd-ufs',device=>'/dev/da3s2a',startblock=>0,blocks=>100};
    my $slice = {number=>2,device=>'/dev/da3s2',type=>'freebsd',scheme=>'BSD',
        startblock=>1,blocks=>100,parts=>[$part],free=>[]};
    my $disk = {device=>'/dev/da3',scheme=>'MBR',slices=>[$slice],sectorsize=>512,
                free=>[[101,200]],mounts=>[]};
    local *main::list_disks_partitions = sub { $disk };
    $html = page('edit_slice');
    like($html,qr/edit_part\.cgi/,'full BSD table still lists its children');
    like($html,qr/contains a partition table/,'explain container protection');
    unlike($html,qr/part_form\.cgi/,'space outside the slice cannot create a child');
    $part->{'blocks'} = 80;
    $slice->{'free'} = [[80,100]];
    my $child_page=page('edit_slice');
    is(scalar(()=$child_page=~/part_form\.cgi/g),1,'one add button for available space inside BSD slice');
    like($child_page,qr/Remove inner BSD table/,'offer separate disklabel removal');
    like(mbr_slot_notice($disk),qr/1 of 4/,'show MBR limit');
    like(mbr_slot_notice({scheme=>'MBR',slices=>[1..4]}),qr/All four/,'full MBR notice');
    unlike(page('edit_slice'),qr/change_slice_label\.cgi/,'no GEOM label on BSD container');
    $slice->{'parts'} = [map { {letter=>$_} } qw(a b d e f g h)];
    ok(!new_partition_defaults($disk,$slice),'no available BSD letter, c is reserved');
    $slice->{'parts'} = [];
    delete $slice->{'scheme'};
    local *main::checked_provider = sub { {mode=>'r0w0e0'} };
    unlike(page('edit_slice'),qr/change_slice_label\.cgi/,'no last-sector write offered on unlabelled MBR');
    like(page('change_slice_label'),qr/persistent GEOM/,'direct access checks GEOM metadata');
    like(page('save_slice_label',label=>'Data'),qr/persistent GEOM/,'no generic label created by POST');
    is_deeply(\@writes,[],'no GEOM command that changes the disk');
    $geom_label = 'Data';
    like(page('change_slice_label'),qr/label=\[Data\]pattern="[^"]+" .*1 to 15 characters/,'GEOM label input has browser validation');
    my %geom = (%hidden,confirm_device=>'/dev/da3s2');
    like(page('save_slice_label',%geom,label=>'Data\1'),qr/1 to 15 characters/,'invalid GEOM label blocked on POST');
    is_deeply([@writes,$backups],[0],'invalid GEOM label never reaches glabel');
    like(page('save_slice_label',%geom,label=>'Archive',override=>1,confirm_device=>'/dev/da3s2'),
         qr/full device path/,'never apply override to a GEOM label');
    is_deeply(\@writes,[],'no override write to MBR');
    like(page('save_slice_label',%geom,label=>'Archive'),qr/redirect edit_slice/,'verified GEOM rename');
    is_deeply(\@writes,['glabel label Archive /dev/da3s2 2>&1'],'exact GEOM provider, no unrelated alias removed');
    $geom_label = undef;
    like(page('newfs',identity=>partition_identity($slice),confirm_device=>'/dev/da3s2',free_def=>1,label=>'Archive'),
        qr/\Q$text{newfs_done}\E/,'UFS label during filesystem creation');
    is_deeply(\@writes,['newfs -L Archive /dev/da3s2 2>&1'],'no glabel metadata over a fresh UFS filesystem');
    $signature = '';
    like(page('newfs',identity=>partition_identity($slice),confirm_device=>'/dev/da3s2',free_def=>1,label=>'Archive'),
        qr/could not be verified/,'successful newfs alone does not verify UFS');
    is($logs[0][3]{verified},0,'unverified result recorded');
    $signature = 'ufs';
    $disk->{'slices'} = [map { {number=>$_} } 1..4];
    ok(!new_slice_defaults($disk)->{'number'},'no available MBR slot');
}

{
    my $slice = {number=>2,device=>'/dev/da3p2',type=>'freebsd-ufs',parts=>[],
                 startblock=>1064,blocks=>50782534576,write_uuid=>$uuid};
    my $disk = {device=>'/dev/da3',scheme=>'GPT',slices=>[$slice],sectorsize=>512,mounts=>[]};
    local *main::list_disks_partitions = sub { $disk };
    local *main::checked_provider = sub { {mode=>'r0w0e0',rawuuid=>$uuid,label=>'ES5'} };
    my $command = \&backquote_command;
    local *main::backquote_command = sub {
        return $command->(@_) unless $_[0] eq 'newfs -L Archive /dev/da3p2 2>&1';
        push @writes,$_[0];
        $? = 0;
        return '';
    };
    my %args = (identity=>partition_identity($slice),free_def=>1,label=>'Archive',confirm_device=>'/dev/da3p2');
    for my $bad (@bad_labels, '', 'A' x 32) {
        my $expected = $bad =~ /[\x00-\x1f]/ ? $text{disk_bad_input} : $text{newfs_elabel};
        like(page('newfs',%args,label=>$bad),qr/\Q$expected\E/,'reject invalid UFS label before formatting');
        ok(!@writes && !grep(/^newfs /,@calls),'no format command on invalid input');
    }
    like(page('newfs',%args),qr/UFS filesystem created and verified/,'verified GPT UFS result');
    is_deeply(\@writes,['newfs -L Archive /dev/da3p2 2>&1'],'UFS label leaves GPT label alone');
    $signature = 'zfs';
    like(page('newfs',%args),qr/ZFS signature/,'stale form cannot overwrite ZFS');
    is_deeply(\@writes,[],'no format on signature mismatch');
    $signature = 'ufs';
}
$html = page('change_slice_label');
like($html,qr/New label = label=\[ES5\]/,'prefill the GPT label even if provider order differs');
like($html,qr/pattern="[^"]+" .*1 to 36 characters.* required/s,'GPT label has browser validation');
my %form = %hidden;
like(page('save_slice_label',%form,label=>'ES6'),qr/full device path/,'idle GPT changes also need confirmation');
is_deeply([@writes,@logs,$backups],[0],'missing confirmation causes no changes');
$form{confirm_device}='/dev/da3p2';
like(page('save_slice_label',%form,label=>'ES5'),qr/redirect edit_slice/,'unchanged form returns to slice');
is_deeply([@writes,@logs,$backups],[0],'unchanged label skips backup, write and log');
$mode = 'r1w1e1';
like(page('save_slice_label',%form,label=>'ES6'),qr/in use/,'busy provider refused');
$mode = 'r0w0e0';
$label = 'Changed';
like(page('save_slice_label',%form,label=>'ES6'),qr/partition changed/,'stale original label refused');
$label = 'ES5';
my $original_uuid = $uuid;
$uuid = 'abcdef02-1234-5678-9876-123456789012';
like(page('save_slice_label',%form,label=>'ES6'),qr/partition changed/,'replaced partition refused');
$uuid = $original_uuid;
like(page('save_slice_label',label=>'da3p2'),qr/partition changed/,'old open form cannot overwrite label');
$fail = 'missing';
like(page('save_slice_label',%form,label=>'ES6'),qr/could not be read/,'unknown label refused');
is_deeply(\@writes,[],'no write after failed probe');
$fail = '';
for my $bad (@bad_labels, 'A' x 37) {
    my $expected = $bad =~ /[\x00-\x1f]/ ? $text{disk_bad_input} : $text{slice_label_invalid};
    like(page('save_slice_label',%form,label=>$bad),qr/\Q$expected\E/,'reject invalid GPT label without trimming');
    is_deeply([@writes,@logs,$backups],[0],'invalid GPT label causes no changes');
}
is($backups,0,'no backup for invalid input');
{
    local *main::backup_partition_tables = sub { $label = 'Changed'; return undef };
    like(page('save_slice_label',%form,label=>'ES6'),qr/partition changed/,'label changed during backup');
    is_deeply(\@writes,[],'never clobber a concurrent label change');
    $label = 'ES5';
}
$fail = 'command';
is(page('save_slice_label',%form,label=>'ES6'),"$text{write_failed}\n",'report command failure');
$fail = 'verify';
like(page('save_slice_label',%form,label=>'ES6'),qr/could not be verified/,'success requires readback');
is_deeply(\@logs,[],'no success log for unverified write');
$fail = '';
like(page('save_slice_label',%form,label=>'ES6'),qr/redirect edit_slice/,'verified GPT update');
is_deeply(\@writes,['gpart modify -i 2 -l ES6 da3 2>&1'],'only the selected GPT entry changes');
is($backups,1,'one backup before change');
is_deeply($logs[0],['label','slice','/dev/da3p2',{label=>'ES6'}],'log the same device');
for my $value ('0', 'Data disk') {
    $label = $value;
    like(page('change_slice_label'),qr/New label = label=\[\Q$value\E\]/,"prefill label $value");
}
for my $empty ('(null)', '') {
    $label = $empty;
    $html = page('change_slice_label');
    like($html,qr/Current label = -\nNew label = label=\[da3p2\]/,
        'suggest the short device name only in the editable field');
    is($hidden{'original_label'}, '', 'keep the true empty label for the POST check');
    is_deeply(\@writes, [], 'opening the form never saves the suggestion');
}
my %empty_form = (%hidden,confirm_device=>'/dev/da3p2');
like(page('save_slice_label',%empty_form,label=>''),qr/redirect edit_slice/,'allow clearing the suggestion');
is_deeply([@writes,@logs,$backups],[0],'cleared suggestion leaves partition unlabelled');
like(page('save_slice_label',%empty_form,label=>'da3p2'),qr/redirect edit_slice/,'accept the suggested name');
is_deeply(\@writes,['gpart modify -i 2 -l da3p2 da3 2>&1'],'save the suggestion as a GPT label');
$label = '(null)';
page('change_slice_label');
like(page('save_slice_label',%hidden,label=>'ES5',confirm_device=>'/dev/da3p2'),qr/redirect edit_slice/,'set a previously empty GPT label');
is($label,'ES5','no GPT ID or provider name substituted');
{
    my $dev = '/dev/da11p1';
    my $slice = {number=>1,device=>$dev,type=>'freebsd-ufs',parts=>[],
                 startblock=>40,blocks=>2097152};
    my $disk = {device=>'/dev/da11',scheme=>'GPT',slices=>[$slice],sectorsize=>512,
                free=>[[2097192,121077720]],mounts=>[]};
    my %args = (device=>'/dev/da11',slice=>1);
    my $gpt_label = 'da11p1';
    my $fs = '';
    my $frags = 131072;
    local *main::list_disks_partitions = sub { $disk };
    local *main::checked_provider = sub { {mode=>'r0w0e0',rawuuid=>$uuid,label=>$gpt_label} };
    local *main::get_disk_structure = sub { {scheme=>'GPT',partitions=>{1=>{label=>$gpt_label}}} };
    local *main::preferred_device_path = sub { $_[0] };
    local *main::show_filesystem_buttons = $real_buttons;
    local *main::ui_form_end = sub { $_[0] && @{$_[0]} ? qq{<button type="submit">$_[0][0][1]</button>} : '' };
    local *main::ui_opt_textbox = sub { $_[0].($_[8] // '') };
    local *main::has_command = sub { $_[0] =~ m{^(gpart|dumpfs|growfs|fstyp|/sbin/fsck_ufs)$} };
    local *main::build_zfs_devices_cache = sub { ({},{}) };
    local *main::backquote_command = sub {
        my ($cmd)=@_;
        push @calls,$cmd;
        $?=0;
        if ($cmd eq "fstyp -u $dev 2>&1") {
            return "$fs\n" if $fs;
            $?=256;
            return defined($fs) ? "fstyp: $dev: filesystem not recognized\n" : "I/O error\n";
        }
        if ($cmd eq "newfs $dev 2>&1") {
            die 'unlocked format' unless $locked;
            push @writes,$cmd;
            $fs='ufs';
            return 'created';
        }
        if ($cmd eq "dumpfs -s $dev 2>/dev/null") {
            return '' unless $frags;
            return "magic 19540119 (UFS2)\nsuperblock location 65536 id [ 12345678 abcdef01 ]\n".
                "ncg 2 size $frags blocks 10\nfsize 4096 shift 12\ncgrotor 0 fmod 0 ronly 0 clean 1\n".
                "flags soft-updates+journal\nvolname\tDATA\tswuid\t0\tprovidersize\t0\n";
        }
        if ($cmd eq "/sbin/fsck_ufs -n $dev 2>&1") { $?=8<<8; return 'needs repair' }
        if ($cmd eq "/sbin/fsck_ufs -y $dev 2>&1" && $locked) { push @writes,$cmd; return 'fixed' }
        die "unexpected $cmd";
    };
    my $before = page('edit_slice',%args);
    like($before,qr/resize\.cgi.*newfs_form\.cgi.*No filesystem was recognized/s,'new GPT slice offers growth and formatting');
    unlike($before,qr/ufs-management|expand\.cgi|fsck\.cgi|edit_mount\.cgi/,'no actions that assume a filesystem');
    like($before,qr/delete_slice\.cgi.*?<button [^>]*style="background:#ffe0e0!important/s,'delete button is red on initial load');
    is(scalar(grep /^fstyp /,@calls),1,'cache explicit unrecognized result for this view');
    like(page('fsck',%args),qr/no supported filesystem/i,'direct fsck requires a recognized filesystem');
    ok(!grep(/^fsck /,@calls),'no fsck on partition type alone');
    for $gpt_label ('da11p1','ELSO') {
        my $form = page('newfs_form',%args);
        like($form,qr/newfs\.cgi.*bsd-job-wait" hidden.*Formatting \Q$dev\E as UFS.*<progress /s,'UFS wait indicator belongs to the confirmed action');
        like($form,qr/UFS filesystem label = labelpattern="[^"]+" .*1 to 31 characters.*first_format 1 .*new partition.*0 required.*background:#ffe0e0!important.*Create UFS Filesystem/s,
            "format form for GPT label $gpt_label");
        unlike($form,qr/confirm_device/,'first format does not require typing the path');
    }
    my %format=(%hidden,free_def=>1,label_def=>1,trim=>0);
    like(page('newfs',%format),qr/Check the box/,'format needs explicit confirmation');
    $fs=undef;
    like(page('newfs',%format,first_format=>1),qr/check the device with fstyp/i,'probe errors never authorize formatting');
    $fs='ufs';
    like(page('newfs',%format,first_format=>1),qr/full device path/,'new signature invalidates first format');
    is_deeply(\@writes,[],'no overwrite of an existing UFS');
    $fs='';
    like(page('newfs',%format,first_format=>1),
        qr/UFS filesystem created and verified.*edit_slice.cgi\?device=\/dev\/da11&amp;slice=1#ufs-management'>Manage UFS Filesystem/s,
        'verified format links to management on the same slice');
    is_deeply(\@writes,["newfs $dev 2>&1"],'format exact device independent of label');
    my $managed = page('edit_slice',%args);
    like($managed,qr/GPT partition label = <tt>da11p1.*id="ufs-management".*Manage UFS Filesystem.*UFS2.*UFS filesystem label = DATA.*12345678abcdef01/s,
        'UFS label and ID are distinct from GPT metadata');
    like($managed,qr/Filesystem size = 536870912 bytes.*inside the partition = 536870912 bytes/s,
        'display the size and unused capacity inside the partition');
    like($managed,qr/expand\.cgi.*fsck\.cgi.*edit_mount\.cgi.*<\/section>.*Reformat UFS Filesystem/s,
        'management separates checking and mounting from reformatting');
    is(scalar(grep /^fstyp /,@calls),1,'one filesystem probe per view');
    is_deeply(\@writes,[],'management does not modify the device');
    like(page('newfs_form',%args),qr/confirm_device.*Reformat UFS Filesystem/s,'existing UFS format requires explicit confirmation');
    $frags = 262144;
    $managed = page('edit_slice',%args);
    like($managed,qr/UFS already fills.*fsck\.cgi.*edit_mount\.cgi/s,'full-size UFS remains manageable');
    unlike($managed,qr/expand\.cgi/,'no unnecessary growth on full-size UFS');
    for my $count (0,262145) {
        $frags = $count;
        my $suspect = page('edit_slice',%args);
        like($suspect,qr/UFS signature \(unverified\).*size could not be verified.*fsck\.cgi.*Reformat UFS/s,
            'unreadable or oversized UFS metadata retains checking and reviewed reformat');
        unlike($suspect,qr/expand\.cgi|edit_mount\.cgi/,'unverified signature cannot offer expansion or mount');
        is(scalar(grep /^dumpfs /,@calls),1,'one superblock check per view');
        like(page('newfs_form',%args),qr/confirm_device/,'residual UFS still needs path confirmation');
    }
    $slice->{used} = 1;
    $managed = page('edit_slice',%args);
    like($managed,qr/Management actions are unavailable/,'explain read-only state');
    unlike($managed,qr/fsck\.cgi|expand\.cgi|newfs_form\.cgi|edit_mount\.cgi/,'in-use UFS stays protected');
    $slice->{used} = 0;
    like(page('fsck',%args),qr/needs repair.*confirm_device/s,'read-only check offers separate repair');
    my %repair=%hidden;
    like(page('fsck',%repair),qr/full device path/,'repair requires confirmation');
    like(page('fsck',%repair,confirm_device=>$dev),qr/fixed/,'confirmed repair');
    is_deeply(\@writes,["/sbin/fsck_ufs -y $dev 2>&1"],'only repair uses -y');
}
{
    my $dev='/dev/da11s1';
    my $slice={device=>$dev,number=>1,type=>'linux-data',parts=>[],startblock=>63,blocks=>121077697};
    my $disk={device=>'/dev/da11',scheme=>'MBR',slices=>[$slice],sectorsize=>512,mounts=>[]};
    my %args=(device=>$disk->{device},slice=>1);
    my $tool='/usr/local/sbin/e2fsck';
    my ($type,$code,$output)=('ext2fs',0,'checked');
    local *main::list_disks_partitions=sub { $disk };
    local *main::checked_provider=sub { {mode=>'r0w0e0'} };
    local *main::has_command=sub { $_[0] eq $tool || $_[0] =~ /^(gpart|fstyp)$/ };
    local *main::backquote_command=sub {
        my ($cmd)=@_;
        $?=0;
        return "$type\n" if $cmd eq "fstyp -u $dev 2>&1";
        push @calls,$cmd;
        die "unexpected command $cmd" unless $tool && $cmd eq "$tool -f ".($locked ? '-y' : '-n')." $dev 2>&1";
        $?=$code << 8;
        return $output;
    };
    for my $signature (qw(ext2fs ext2 ext3 ext4)) {
        $type=$signature;
        like(page('fsck',%args),qr/bsd-job-running.*Checking the filesystem.*display:none.*check complete/s,"check $type");
        is_deeply(\@calls,["$tool -f -n $dev 2>&1"],'force read-only EXT check on exact MBR provider');
    }
    $type='ext2fs';
    $tool='';
    like(page('fsck',%args),qr/e2fsck.*e2fsprogs-core/,'explain missing ports checker');
    is_deeply(\@calls,[],'never call fsck -t ext2fs');
    $tool='e2fsck';
    for my $failure (8,12,16,32,126,127,128) {
        $code=$failure;
        my $html=page('fsck',%args);
        like($html,qr/could not complete/,"checker failure $code");
        unlike($html,qr/confirm_device/,'no repair offered on checker failure');
    }
    $code=4;
    $output='execve: No such file or directory';
    unlike(page('fsck',%args),qr/confirm_device/,'exec failure never offers repair');
    $output='uncorrected errors';
    like(page('fsck',%args),qr/uncorrected errors.*confirm_device.*Repairing the filesystem/s,'EXT errors offer separate repair');
    my %repair=(%hidden,confirm_device=>$dev);
    $code=1;
    like(page('fsck',%repair),qr/modified and fixed/,'e2fsck corrected errors');
    is_deeply(\@calls,["$tool -f -y $dev 2>&1"],'confirmed EXT repair');
    $code=2;
    like(page('fsck',%repair),qr/reboot may be required/,'e2fsck reboot status');
    $slice->{used}=1;
    page('fsck',%repair);
    is_deeply(\@calls,[],'busy device never repaired');
}
{
    no warnings qw(redefine once);
    local *main::ui_alert_box = sub { "<div class='alert-$_[1]'>$_[0]</div>" };
    local *main::html_escape = sub {
        my $str = shift;
        $str =~ s/&/&amp;/g;
        $str =~ s/</&lt;/g;
        return $str;
    };
    is(disk_result(1,'A & B'),"<div class='alert-success'>A &amp; B</div>",'success text escaped once');
    eval { disk_error('A < B') };
    like($@,qr/alert-danger'>A &lt; B</,'fatal message escaped in a danger alert');
    like(page('smart',device=>'/dev/not-a-drive'),qr/alert-danger/,'reject invalid SMART target');
    like(page('save_slice_label',label=>"A\0B"), qr/alert-danger/,'reject repeated fields');
    is_deeply([@calls,@writes],[],'invalid scalar rejected before disk commands');
}
done_testing();
