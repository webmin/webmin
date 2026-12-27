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
sub has_command { $_[0] =~ /^(gpart|zdb|fstyp|zpool|glabel)$/ }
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
sub ui_select { '' }
my (%hidden, @writes, @logs, @status, $locked);
sub ui_hidden { $hidden{$_[0]} = $_[1]; return '' }
sub ui_confirmation_form {
    ui_hidden(@$_) foreach @{ $_[2] };
    return $_[1].($_[4] // '').qq{<input type="submit" name="confirm" value="$_[3][0][1]">};
}
sub fdisk::device_status { @status }
sub webmin_log { push @logs, [@_] }
sub lock_file { $locked = 1 }
sub unlock_file { $locked = 0 }

require "$FindBin::Bin/../bsdfdisk-lib.pl";
local $INC{'./bsdfdisk-lib.pl'} = 1;
no warnings qw(once redefine);
sub ui_checkbox { $_[2] }
my ($active,$blank,$failure,$name,$uuid,$id,$size,$extra) =
    (0,0,undef,'USBpoolom','test-uuid','4072851357024513515',31000000000,'-');
my $dev='/dev/da11p1';
my $slice={device=>$dev,number=>1,type=>'freebsd-zfs',startblock=>2048,blocks=>61075672,parts=>[]};
my $disk={device=>'/dev/da11',scheme=>'GPT',sectorsize=>512,mounts=>[],slices=>[$slice],free=>[[61077720,121077720]]};
local *main::list_disks_partitions = sub { $disk };
local *main::checked_provider = sub { +{label=>'da8p1_elso',mode=>$active?'r1w1e1':'r0w0e0',rawuuid=>$uuid} };
local *main::get_all_zfs_info = sub { +{} };
local *main::backup_partition_tables = sub { $failure };
my $root='zroot/ROOT/default';
my $boot_mounts='';
my $efi_disk='ada0';
my $asize=31265914880;
my $live_guid='17621888921729210186';
my $live_path=$dev;
my $autoexpand = 'off';
sub backquote_command {
    my ($c)=@_;
    $?=0;
    return '' if $c eq 'zpool get bootfs 2>/dev/null' || $c eq 'zpool status 2>/dev/null';
    return "$name\n" if $c eq "zpool get -H -o value bootfs $name 2>/dev/null";
    return "$autoexpand\n" if $c eq "zpool get -H -o value autoexpand $name 2>/dev/null";
    return "$root / zfs rw 0 0\n$boot_mounts" if $c eq 'mount -p 2>/dev/null';
    return "gpt/efiboot0 N/A $efi_disk"."p1\n" if $c eq 'glabel status -s 2>/dev/null';
    if ($c eq "zdb -l $dev 2>/dev/null") {
        if ($blank) { $?=512; return '' }
        return "LABEL 0\n    name: '$name'\n    pool_guid: $id\n    hostname: 'ZFSguru'\n    guid: 17621888921729210186\n    vdev_children: 3\n    vdev_tree:\n      path: '/dev/da8p1'\n      asize: $asize\n";
    }
    if ($c eq "fstyp -u $dev 2>&1") {
        if ($blank) { $?=256; return "fstyp: $dev: filesystem not recognized\n" }
        return "zfs\n";
    }
    return "   pool: USBpoolom\n     id: 4072851357024513515\n  state: ONLINE\n status: The pool was last accessed by another system.\n config:\n    USBpoolom ONLINE\n      gpt/da8p1_elso ONLINE\n" if $c eq "zpool import -d $dev 2>&1";
    return "zroot\n" if $c eq 'zpool list -H -o name 2>/dev/null';
    if ($c =~ /^zpool status -(g|P) \Q$name\E /) {
        my $leaf = $1 eq 'g' ? $live_guid : $live_path;
        return "  pool: $name\n state: ONLINE\nconfig:\n\n NAME STATE READ WRITE CKSUM\n $name ONLINE 0 0 0\n   $leaf ONLINE 0 0 0\n\nerrors: No known data errors\n";
    }
    return "$name\t$id\tONLINE\n" if $c eq "zpool list -Hp -o name,guid,health $name 2>/dev/null";
    return "  pool: $name\n state: ONLINE\nconfig:\n\n        NAME STATE READ WRITE CKSUM\n        $name ONLINE 0 0 0\n          $dev ONLINE 0 0 0\n\nerrors: No known data errors\n" if $c eq 'zpool status -P 2>/dev/null' && $active;
    return "$name   $id  ONLINE  off  $size  $extra  -\n" if $c eq "zpool list -Hp -o name,guid,health,readonly,size,expandsize,checkpoint $name 2>/dev/null";
    return 'dry run' if $c eq "zpool create -n -m none -o ashift=12 TestUSB $dev 2>&1";
    if ($c eq "zpool import -N -f -d $dev 4072851357024513515 2>&1") { $active=1 }
    elsif ($c eq "zpool create -m none -o ashift=12 TestUSB $dev 2>&1") { $active=1; $blank=0; $name='TestUSB' }
    elsif ($c eq 'gpart resize -i 1 -s 121075672 da11 2>&1') {
        $extra=30720000000; $slice->{blocks}=121075672; $disk->{free}=[];
    }
    elsif ($c eq "zpool online -e USBpoolom $dev 2>&1") { $size+=$extra; $extra='-' }
    else { die "Unexpected command: $c" }
    push @writes,$c;
    return '';
}
local $ENV{REQUEST_METHOD}='POST';
sub request {
    my $file=shift;
    local %in=(device=>'/dev/da11',slice=>1,@_);
    local *STDOUT;
    my $out='';
    open STDOUT,'>',\$out or die $!;
    %hidden=();
    do "$FindBin::Bin/../$file.cgi";
    return $@ || $out;
}
like(request('pool',operation=>'create'),qr/\Q$text{pool_changed}\E/,'protect existing pool');
{
    local $ENV{REQUEST_METHOD}='GET';
    like(request('pool',operation=>'import',xnavigation=>1),qr/USBpoolom.*ZFSguru/s,'Webmin navigation opens import form');
    is(scalar @writes,0,'opening form is read-only');
}
like(request('pool',%hidden),qr/zpool import -N -f -d \Q$dev\E 4072851357024513515/,'preview limited import');
my %apply=(%hidden,confirm_device=>$dev,confirm=>1,exclusive=>1);
{
    local $ENV{REQUEST_METHOD}='GET';
    like(request('pool',%apply),qr/\Q$text{pool_request}\E/,'GET cannot import even with confirmation');
    like(request('pool',%apply,stage=>'preview'),qr/\Q$text{pool_request}\E/,'pool preview requires POST');
}
like(request('pool',%apply,exclusive=>0),qr/\Q$text{pool_confirm_error}\E/,'require exclusive access');
like(request('pool',%apply,confirm_device=>'da8p1'),qr/\Q$text{pool_confirm_error}\E/,'require current path');
$uuid='different';
like(request('pool',%apply),qr/\Q$text{pool_changed}\E/,'changed GPT identity');
$uuid='test-uuid';
$id++;
like(request('pool',%apply),qr/\Q$text{pool_changed}\E/,'wrong pool GUID');
$id--;
$failure='backup failed';
like(request('pool',%apply),qr/backup failed/,'backup failure');
$failure=undef;
is(scalar @writes,0,'no writes on refusal');
like(request('pool',%apply),qr/\Q$text{pool_imported}\E/,'verify import');
{
    local $ENV{REQUEST_METHOD}='GET';
    $root='USBpoolom/ROOT/default';
    like(request('resize'),qr{pool_boot USBpoolom/ROOT/default /},'running root stays protected');
    $root='zroot/ROOT/default';
    like(request('resize'),qr/pool_boot_warn USBpoolom zroot/,'separate ZFS root with no EFI mount');
    $boot_mounts="USBpoolom/boot /boot zfs rw 0 0\n";
    like(request('resize'),qr{pool_boot USBpoolom/boot /boot},'protect boot dataset on target');
    $boot_mounts="/dev/da11p3 /boot/efi msdosfs rw 2 2\n";
    like(request('resize'),qr{pool_efi_same /dev/da11p3 da11},'protect EFI on target disk');
    $boot_mounts="/dev/gpt/missing /boot/efi msdosfs rw 2 2\n";
    like(request('resize'),qr{pool_efi_unknown /dev/gpt/missing},'unknown GPT alias blocks growth');
    $boot_mounts="/dev/ada0p1 /boot/efi msdosfs rw 2 2\n";
    like(request('resize'),qr/pool_boot_warn USBpoolom zroot/,'EFI on separate physical disk');
    $boot_mounts="/dev/gpt/efiboot0\t/boot/efi\tmsdosfs\trw\t2 2\n";
    $efi_disk='da11';
    like(request('resize'),qr{pool_efi_same /dev/gpt/efiboot0 da11},'resolve alias before disk comparison');
    $efi_disk='ada0';
    like(request('resize',xnavigation=>1),qr/pool_boot_warn USBpoolom zroot/,'external bootfs warning and growth form');
}
like(request('resize',%hidden,mode=>'max'),qr/ZFS autoexpand = off.*121075672.*pool_manual_ack USBpoolom/s,'maximum size and separate expansion advice');
my %grow=(%hidden,confirm=>1,ack=>1,confirm_device=>$dev);
$autoexpand='on';
like(request('resize',%grow),qr/\Q$text{grow_changed}\E/,'changed autoexpand setting needs a fresh review');
like(request('resize'),qr/ZFS autoexpand = on/,'show automatic pool expansion');
$autoexpand='';
like(request('resize'),qr/ZFS autoexpand = Unknown/,'do not infer the autoexpand setting');
$autoexpand='off';
like(request('resize',%grow,ack=>0),qr/\Q$text{table_confirm_error}\E/,'live resize needs acknowledgement');
like(request('resize',%grow,confirm_device=>'/dev/da11'),qr/\Q$text{table_confirm_error}\E/,'live resize needs exact path');
$efi_disk='ada1';
like(request('resize',%grow),qr/\Q$text{grow_changed}\E/,'EFI alias changed after preview');
is(scalar @writes,1,'no partition writes after changed mapping');
$efi_disk='ada0';
{
    # Repeat the same simulated resize with different ZFS responses.
    my $original = \&main::backquote_command;
    for my $mode (qw(auto unchanged missing replaced)) {
        local $disk->{free} = [[61077720,121077720]];
        local $slice->{blocks} = 61075672;
        local *main::backquote_command = sub {
            my ($cmd) = @_;
            if ($cmd =~ /^zpool list -Hp -o name,guid,health,readonly/ && $slice->{blocks} == 121075672) {
                $? = 0;
                return '' if $mode eq 'missing';
                my $guid = $mode eq 'replaced' ? '42' : $id;
                my $bytes = $mode eq 'unchanged' ? $size : $size + 30720000000;
                return "$name\t$guid\tONLINE\toff\t$bytes\t-\t-\n";
            }
            return $original->($cmd);
        };
        my $page = request('resize',%grow);
        like($page,qr/Partition growth verified/,"GPT result remains visible for $mode");
        if ($mode eq 'auto') {
            like($page,qr/pool_capacity_now USBpoolom 61720000000 bytes.*pool_capacity_grew 31000000000 bytes 30720000000 bytes/,
                'verified automatic growth shows current, old and added bytes');
            unlike($page,qr/expand\.cgi/,'no further expansion action after verified automatic growth');
        }
        else {
            my $message = $mode eq 'unchanged' ? $text{pool_capacity_unchanged} : $text{pool_capacity_unknown};
            like($page,qr/\Q$message\E/,"explain $mode reading");
            unlike($page,qr/pool_capacity_grew/,'no false claim of pool growth');
        }
        like(pop(@writes),qr/^gpart resize /,'capacity feedback never expands a pool');
        $extra = '-';
    }
}
my $grown = request('resize',%grow);
like($grown,qr/121075672|121077719|grow_done/,'partition grown');
like($grown,qr/pool_capacity_pending 30720000000 bytes.*expand\.cgi/s,'pending expansion appears on resize result');
{
    local $ENV{REQUEST_METHOD}='GET';
    like(request('expand',xnavigation=>1),qr/USBpoolom/,'GET opens separate expansion check');
}
my %expand=(%hidden,confirm=>1,ack=>1,confirm_device=>$dev);
like(request('expand',%expand,confirm_device=>''),qr/\Q$text{table_confirm_error}\E/,'pool expansion requires independent confirmation');
is(scalar @writes,2,'no pool write until verified confirmation');
my $expanded = request('expand',%expand);
like($expanded,qr/Verified new capacity/,'pool grown');
like($expanded,qr/pool_capacity_grew 31000000000 bytes 30720000000 bytes/,'verified pool growth reports the difference');
{
    local *main::ui_alert_box = sub { '' };
    like(request('expand'),qr/role="status".*pool_capacity_now USBpoolom 61720000000 bytes.*No additional capacity/,
        'read-only recheck result is visible without theme alerts');
}
is(scalar @writes,3,'import, resize and expand only');
{
    # Real-world case: gpart has grown but OpenZFS still reports no EXPANDSZ.
    $size=31138512896;
    $extra='-';
    my $preview=request('expand');
    like($preview,qr{EXPANDSZ.*zpool online -e USBpoolom /dev/da11p1}s,'offer separate, verified expansion attempt');
    my %retry=(%hidden,confirm=>1,ack=>1,confirm_device=>$dev);
    $asize=61981000000;
    unlike(request('expand'),qr/online -e/,'ignore metadata overhead alone');
    like(request('expand',%retry),qr/\Q$text{expand_changed}\E/,'reject stale label size');
    $asize=31265914880;
    $root='USBpoolom/ROOT/default';
    unlike(request('expand'),qr/online -e/,'no fallback on running root');
    $root='zroot/ROOT/default';
    is(scalar @writes,3,'no writes during checks');
    my $before=\&main::backquote_command;
    my $advances=0;
    local *main::backquote_command=sub {
        return $before->(@_) unless $_[0] eq "zpool online -e USBpoolom $dev 2>&1";
        $?=0;
        $size=61720000000 if $advances;
        return '';
    };
    like(request('expand',%retry),qr/\Q$text{expand_retry_failed}\E/,'no false success on unchanged pool');
    $advances=1;
    like(request('expand',%retry),qr/Verified new capacity.*61720000000/s,'verify increased pool size after retry');
}
{
    # The partition is full and is the only member of an imported USB pool.
    local $slice->{desc} = $dev;
    my $before=\&main::backquote_command;
    my ($busy,$still_active,$bootless,$group)=(0,0,0,0);
    my $labels;
    my $label_status=256;
    my @ops;
    local *main::get_all_zfs_info=sub { $active ? +{$dev=>$name} : +{} };
    local *main::backquote_command=sub {
        my $cmd=shift;
        $?=0;
        if (defined $labels && $cmd eq "zdb -l $dev 2>/dev/null") {
            $?=$label_status;
            return $labels;
        }
        return "-\n" if $bootless && $cmd =~ /^zpool get -H -o value bootfs /;
        return "zroot\t777\n".($still_active ? "$name\t$id\n" : '')
            if $cmd eq 'zpool list -Hp -o name,guid 2>/dev/null';
        if ($cmd eq "zpool export USBpoolom 2>&1") {
            die 'unlocked export' unless $locked;
            push @ops,$cmd;
            if ($busy) { $?=256; return 'pool is busy' }
            $active=0 unless $still_active;
            return '';
        }
        if ($cmd eq 'gpart delete -i 1 da11 2>&1') {
            die 'unsafe delete' unless $locked && !$active;
            push @ops,$cmd;
            return '';
        }
        return "  pool: $name\n state: ONLINE\nconfig:\n NAME STATE READ WRITE CKSUM\n $name ONLINE 0 0 0\n mirror-0 ONLINE 0 0 0\n $dev ONLINE 0 0 0\n /dev/da12p1 ONLINE 0 0 0\nerrors: No known data errors\n"
            if $group && $cmd eq 'zpool status -P 2>/dev/null';
        return "$dev\t-\tONLINE\n" if $group && $cmd =~ /^zpool list -HpvP /;
        return $before->($cmd);
    };
    like(request('delete_slice'),qr/\Q$text{write_busy}\E/,'cannot delete an active pool member');
    {
        local $ENV{REQUEST_METHOD}='GET';
        like(request('export_pool',xnavigation=>1),qr{zpool export USBpoolom.*confirm_device}s,'review export on full partition');
    }
    my %export=(%hidden,confirm_device=>$dev,confirm=>1);
    {
        local $ENV{REQUEST_METHOD}='GET';
        like(request('export_pool',%export),qr/\Q$text{pool_request}\E/,'GET cannot export');
    }
    like(request('export_pool',%export,confirm_device=>'da11p1'),qr/\Q$text{pool_confirm_error}\E/,'require exact device');
    like(request('export_pool',%export,confirm=>0),qr/\Q$text{pool_confirm_error}\E/,'require acknowledgement');
    $uuid='replacement';
    like(request('export_pool',%export),qr/\Q$text{pool_changed}\E/,'reject replacement partition');
    $uuid='test-uuid';
    $group=1;
    like(request('export_pool'),qr/\Q$text{pool_export_blocked}\E/,'no export for a mirror member');
    $group=0;
    $bootless=1;
    $root='USBpoolom/ROOT/default';
    like(request('export_pool'),qr/pool_boot USBpoolom/,'protect running root even without bootfs');
    $root='zroot/ROOT/default';
    my $efi_mount=$boot_mounts;
    $boot_mounts.="USBpoolom/var /var zfs rw 0 0\n";
    like(request('export_pool'),qr{pool_boot USBpoolom/var /var},'protect system mounts');
    $boot_mounts=$efi_mount;
    $bootless=0;
    $failure='backup failed';
    like(request('export_pool',%export),qr/backup failed/,'require successful backup');
    $failure=undef;
    {
        local *main::backup_partition_tables=sub { $uuid='changed'; return undef };
        like(request('export_pool',%export),qr/\Q$text{pool_changed}\E/,'check identity again after backup');
        $uuid='test-uuid';
    }
    $live_guid='17621888921729210187';
    like(request('export_pool',%export),qr/\Q$text{pool_changed}\E/,'live GUID must match zdb exactly');
    $live_guid='17621888921729210186';
    $live_path='/dev/da12p1';
    like(request('export_pool',%export),qr/\Q$text{pool_changed}\E/,'named topology checked again after GUID');
    $live_path=$dev;
    is_deeply(\@ops,[],'no commands issued on refusal');
    $busy=1;
    like(request('export_pool',%export),qr/pool is busy/,'show non-forced export failure');
    $busy=0;
    $still_active=1;
    like(request('export_pool',%export),qr/\Q$text{pool_export_verify}\E/,'verify release before reporting success');
    $still_active=0;
    like(request('export_pool',%export),qr{pool_export_done USBpoolom /dev/da11p1},'verify successful export');
    is_deeply(\@ops,[('zpool export USBpoolom 2>&1') x 3],'export never forces, destroys or deletes');
    # Reproduce the resized USB stick. The first pair shares one config.
    $active=1;
    my $sample=<<'ZDB';
------------------------------------
LABEL 0
------------------------------------
   version: 5000
   name: 'USBpoolom'
   state: 0
   pool_guid: 4072851357024513515
   hostname: 'GuruHome'
   top_guid: 17621888921729210186
   guid: 17621888921729210186
   vdev_tree:
       type: 'disk'
       guid: 17621888921729210186
       path: '/dev/da11p1'
       asize: 31265914880
   labels = 0 1
failed to unpack label 2
failed to unpack label 3
ZDB
    $labels=$sample;
    ok(!zfs_disk_label($dev),'partial labels cannot authorize normal pool operations');
    like(request('export_pool',%export),qr/\Q$text{pool_changed}\E/,'require new review after label loss');
    like(request('export_pool'),qr/\Q$text{pool_export_partial}\E.*zpool export USBpoolom/s,'review partial-label export');
    my %partial_form=(%hidden,confirm_device=>$dev,confirm=>1);
    for my $bad (['4072851357024513515','4072851357024513516'],
                 ['USBpoolom','AnotherPool'], ['labels = 0 1','labels = 0'],
                 ['failed to unpack label 3','failed to read label 3'],
                 ['labels = 0 1',"labels = 0 1\nLABEL 1\n pool_guid: 42"]) {
        $labels=$sample;
        $labels =~ s/\Q$bad->[0]\E/$bad->[1]/;
        like(request('export_pool',%partial_form),qr/\Q$text{pool_label_check}\E/,"reject $bad->[1]");
    }
    $labels=$sample;
    $label_status=512;
    like(request('export_pool',%partial_form),qr/\Q$text{pool_label_check}\E/,'reject unexpected zdb status');
    $label_status=256;
    is(scalar @ops,3,'no writes on partial-label mismatch');
    like(request('export_pool',%partial_form),qr{pool_export_partial_done USBpoolom /dev/da11p1},
        'matching label pair allows verified export without promising reimport');
    is(pop(@ops),'zpool export USBpoolom 2>&1','only a non-forced export');
    my $delete_page = request('delete_slice');
    like($delete_page,qr/\Q$text{pool_delete_warn}\E.*confirm_device/s,'separate typed confirmation after export');
    like($delete_page,qr/<input style="background:#ffe0e0!important[^>]+Delete Now/,'final deletion button has a red background');
    my %delete_form=(%hidden,confirm_device=>$dev);
    for my $bad ('','/dev/da11','/dev/da11p3') {
        like(request('delete_slice',%delete_form,confirm=>1,confirm_device=>$bad),
            qr/\Q$text{delete_path_error}\E/,'reject missing or incorrect slice path');
    }
    {
        local *main::backup_partition_tables=sub { $active=1; return undef };
        like(request('delete_slice',%delete_form,confirm=>1),qr/\Q$text{write_busy}\E/,'re-import during backup blocks deletion');
        $active=0;
    }
    is(scalar @ops,3,'preview never deletes');
    like(request('delete_slice',%delete_form,confirm=>1),qr/\Q$text{dslice_done}\E/,'delete only after independent confirmation');
    is($ops[3],'gpart delete -i 1 da11 2>&1','delete selected partition only');
}
$active=0; $blank=1;
sub boot_region {
    my ($ss) = @_;
    my $b = "\0" x (11*$ss);
    substr($b,3,8)='EXFAT   ';
    substr($b,72,8)=pack('Q<',8192);
    substr($b,108,1)=chr($ss == 512 ? 9 : 12);
    substr($b,510,2)="\x55\xaa";
    return $b . (pack('V',$ss == 512 ? 2149116756 : 2149165908) x ($ss/4));
}
for my $ss (512,4096) {
    my $b = boot_region($ss);
    my $copy=$b;
    substr($copy,106,2)="\1\2";
    substr($copy,112,1)=chr(10);
    is(exfat_layout_state($b.$copy,$ss,8192),'fits',"valid checksums and variable fields, $ss");
    is(exfat_layout_state($b.$copy,$ss,8191),'oversize',"volume exceeds partition, $ss");
    substr($copy,-1,1)="\0";
    is(exfat_layout_state($b.$copy,$ss,8192),'unknown',"invalid backup checksum, $ss");
    is(exfat_layout_state($b,$ss,8192),'unknown',"short read, $ss");
}
{
    my $real=\&backquote_command;
    my $exfat=1;
    my $boot=boot_region(512) x 2;
    local *main::read_exfat_boot_regions=sub { $boot };
    local *main::backquote_command=sub {
        if ($blank && $exfat && $_[0] eq "fstyp -u $dev 2>&1") { $?=0; return "exfat\n" }
        return $real->(@_);
    };
    ok(!zfs_pool_candidate($disk,$slice,1),'never grow exFAT as blank ZFS');
    like(request('pool',operation=>'create'),qr/\Q$text{pool_changed}\E/,'reject plain create');
    {
        local $ENV{REQUEST_METHOD}='GET';
        like(request('pool',operation=>'replace_exfat'),qr/Both exFAT boot checksums match.*pool_replace_warn/s,'warn before replacement');
    }
    like(request('pool',%hidden,poolname=>'TestUSB'),qr/dry run.*pool_replace_ack.*confirm_device/s,'review and type path');
    my %form=(%hidden,confirm=>1);
    my $count=@writes;
    like(request('pool',%form),qr/\Q$text{pool_confirm_error}\E/,'no overwrite without path');
    $form{confirm_device}=$dev;
    {
        local *main::read_exfat_boot_regions=sub { undef };
        like(request('pool',%form),qr/\Q$text{pool_changed}\E/,'reject unreadable boot sectors');
    }
    {
        my $changed=$boot;
        substr($changed,112,1)=chr(20);
        local *main::read_exfat_boot_regions=sub { $changed };
        like(request('pool',%form),qr/\Q$text{pool_changed}\E/,'same signature and GPT UUID but changed data');
    }
    {
        local *main::backup_partition_tables=sub { $exfat=0; return undef };
        like(request('pool',%form),qr/\Q$text{pool_changed}\E/,'reject changed filesystem after backup');
    }
    is(scalar @writes,$count,'no early write');
    $exfat=1;
    {
        my $before=$boot;
        local *main::backup_partition_tables=sub { substr($boot,112,1)=chr(21); return undef };
        like(request('pool',%form),qr/\Q$text{pool_changed}\E/,'check boot regions again after backup');
        is(scalar @writes,$count,'never write when the boot regions changed');
        $boot=$before;
    }
    like(request('pool',%form),qr/\Q$text{pool_created}\E/,'verified replacement');
    is(pop(@writes),"zpool create -m none -o ashift=12 TestUSB $dev 2>&1",'no forced creation or wipe');
    ($active,$blank,$name)=(0,1,'USBpoolom');
}
{
    local $disk->{free} = [[61077720,121077720]];
    local $slice->{blocks} = 61075672;
    like(request('resize'),qr/\Q$text{pool_grow_empty}\E/,'resize before pool creation');
    my $preview = request('resize',%hidden,mode=>'max');
    like($preview,qr/grow_empty_ack \Q$dev\E/,'confirm the target size on a new partition');
    unlike($preview,qr/confirm_device|UFS/,'no typed path or UFS advice for a new ZFS partition');
    my %new = (%hidden,confirm=>1,ack=>1);
    like(request('resize',%new,ack=>0),qr/\Q$text{grow_request}\E/,'require explicit approval even without pool');
    {
        local *main::backup_partition_tables = sub { $blank=0; return undef };
        like(request('resize',%new),qr/\Q$text{grow_changed}\E/,'pool label appearing during backup blocks growth');
        $blank=1;
    }
    is(scalar @writes,3,'no writes on stale preview or missing acknowledgement');
    like(request('resize',%new),qr/\Q$text{pool_grow_done}\E/,'grow the idle ZFS partition');
    is(pop(@writes),'gpart resize -i 1 -s 121075672 da11 2>&1','only the GPT boundary was changed');
}
{
    local $ENV{REQUEST_METHOD}='GET';
    like(request('pool',operation=>'create',xnavigation=>1),qr/poolname/,'GET opens new pool form');
}
my $new_pool = request('pool',%hidden,poolname=>'TestUSB');
like($new_pool,qr/dry run.*pool_create_ack \Q$dev\E/s,'preview new pool and acknowledge target');
unlike($new_pool,qr/confirm_device|Existing data may be lost/,'no typed path on a verified create candidate');
my %create = %hidden;
like(request('pool',%create),qr/\Q$text{format_first_error}\E/,'no implicit create');
like(request('pool',%create,confirm=>1),qr/\Q$text{pool_created}\E/,'verify creation');
is(scalar @writes,4,'one additional create');
{
    local *main::get_zfs_device_info=sub { +{pool=>'USBpoolom'} };
    local *main::ui_select=sub { join ' ',$_[0],$_[1],map { $_->[0] } @{$_[2]} };
    local *main::ui_form_end=sub { $_[0] ? $_[0][0][1] : '' };
    my $target='USBpoolom/33';
    my $mounted='yes';
    my $mount="/$target";
    my $child='';
    my $source='local';
    my $parent_value='gzip';
    my $volume=0;
    my $volsize=1048576;
    my @changes;
    local *main::backquote_command=sub {
        my $c=shift;
        $?=0;
        return "USBpoolom\t123\tONLINE\toff\tUSBpoolom\n" if $c =~ /^zpool list /;
        return "zroot/ROOT/default / zfs rw 0 0\n$target $mount zfs rw 0 0\n" if $c eq 'mount -p 2>/dev/null';
        return "$target\t345\tvolume\t-\tlz4\t$volsize\t4096\n" if $volume && $c =~ /^zfs list -Hp /;
        return "$target\t345\tfilesystem\t$mounted\tlz4\t-\t-\n" if $c =~ /^zfs list -Hp /;
        return "$target\t".($volume?'volume':'filesystem')."$child\n" if $c =~ /^zfs list -Hr /;
        return "lz4\t$source\n" if $c =~ /^zfs get -H -o value,source /;
        return "$parent_value\n" if $c =~ /^zfs get -H -o value compression /;
        return "would destroy $target\n" if $c =~ /^zfs destroy -nv /;
        die $c unless $c =~ /^zfs (rename|destroy|set|inherit) /;
        push @changes,$c;
        return '';
    };
    like(request('dataset',dataset=>'zroot/uj'),qr/\Q$text{ds_invalid}\E/,'reject other pool');
    like(request('dataset',dataset=>'USBpoolom'),qr/\Q$text{ds_invalid}\E/,'protect pool root');
    my $manage=request('dataset',dataset=>$target);
    like($manage,qr{Name = USBpoolom/33\nCompression = lz4\nMounted = Yes\nMount point = /USBpoolom/33},'filesystem properties have separate rows');
    unlike($manage,qr/Grow volume|Volume size|Preview changes/,'only filesystem actions');
    like($manage,qr/ds_compression lz4 lz4 zstd gzip on off/,'compression menu selects current value');
    like($manage,qr/ds_rename 33/,'pre-fill last component of numeric dataset');
    my %initial=%hidden;
    {
        local *main::get_module_acl=sub { (partitions=>1,datasets=>0) };
        my $readonly=request('dataset',dataset=>$target);
        like($readonly,qr/Compression source = Local/,'dataset details available to viewers');
        unlike($readonly,qr/ds-act-/,'no action buttons for viewers');
        like(request('dataset',%initial,ds_op=>'destroy'),qr/\Q$text{disk_denied}\E/,'reject forged preview');
    }
    like($manage,qr/Compression source = Local/,'local origin displayed');
    $child="\n$target/saved\tfilesystem\n$target\@today\tsnapshot\n$target#keep\tbookmark";
    my $deps=request('dataset',dataset=>$target);
    like($deps,qr{dataset\.cgi.*33/saved.*Snapshot.*\@today.*Bookmark.*#keep}s,'list and link dependencies');
    unlike($deps,qr/ds-act-(destroy|rename)/,'path actions hidden');
    $child='';
    $source='inherited from USBpoolom';
    unlike(request('dataset',dataset=>$target),qr/ds-act-inherit/,'already inherited');
    like(request('dataset',%hidden,ds_op=>'compression',ds_compression=>'lz4'),qr/zfs set compression=lz4/,'can pin inherited value');
    $source='local';
    like(request('dataset',%hidden,confirm=>$target),qr/\Q$text{ds_invalid}\E/,'origin change invalidates confirmation');
    like(request('dataset',%initial,ds_op=>'inherit'),qr/after inheritance = gzip/,'preview inherited value');
    $parent_value='lz4';
    like(request('dataset',%hidden,confirm=>$target),qr/\Q$text{ds_invalid}\E/,'parent change invalidates confirmation');
    {
        local *main::nice_size=sub { $_[0] == 157286400 ? '150 MiB' : '4 KiB' };
        $volume=1;
        $volsize=157286400;
        my $page=request('dataset',dataset=>$target);
        like($page,qr/Volume size = 150 MiB\nBlock size = 4 KiB/,'volume sizes use readable units');
        unlike($page,qr/Mounted|mounted=|Preview changes/,'omit inapplicable mount status and generic buttons');
        for my $op (qw(rename compression volsize destroy)) {
            my $label=$text{"ds_$op"};
            like($page,qr{<button [^>]*>\Q$label\E</button>},"named $op button");
        }
        is($hidden{stage},'preview','action buttons still require confirmation');
        $volume=0;
        $volsize=1048576;
    }
    like(request('dataset',%initial,ds_op=>'compression',ds_compression=>'invalid'),qr/\Q$text{ds_invalid}\E/,'reject unexpected compression');
    like(request('dataset',%initial,ds_op=>'compression',ds_compression=>'lz4'),qr/\Q$text{ds_same}\E/,'explain unchanged compression');
    for my $case (['rename','888',"zfs rename $target USBpoolom/888"],
                  ['compression','off',"zfs set compression=off $target"],
                  ['inherit','',"zfs inherit compression $target"],
                  ['destroy','',"zfs destroy $target"],
                  ['volsize',2,"zfs set volsize=2097152 $target"]) {
        my ($action,$value,$cmd)=@$case;
        $volume=$action eq 'volsize';
        request('dataset',dataset=>$target);
        my %form=(%hidden,ds_op=>$action,"ds_$action"=>$value);
        if ($action eq 'destroy') {
            $mount='/boot';
            like(request('dataset',%form),qr/\Q$text{ds_busy}\E/,'protect system mount');
            $mount="/$target";
            $child="\n$target/saved\tfilesystem";
            like(request('dataset',%form),qr/\Q$text{ds_children}\E/,'protect descendants');
            $child='';
        }
        like(request('dataset',%form),qr/\Q$cmd\E/,"preview $action");
        my %confirm=%hidden;
        like(request('dataset',%confirm,confirm=>'uj'),qr/\Q$text{ds_invalid}\E/,'require full name');
        if ($action eq 'rename' || $action eq 'destroy') {
            like(request('dataset',%confirm,confirm=>$target),qr/\Q$text{ds_mount_confirm}\E/,'require unmount consent');
            $confirm{allow_unmount}=1;
            $mount='/mnt/changed';
            like(request('dataset',%confirm,confirm=>$target),qr/\Q$text{ds_invalid}\E/,'changed mount point cancels confirmation');
            $mount="/$target";
        }
        like(request('dataset',%confirm,confirm=>$target),qr/\Q$text{ds_done}\E/,"apply $action");
        is(shift @changes,"$cmd 2>&1",'exact non-recursive operation');
        is(scalar @changes,0,'only one write');
    }
}
{
    local *main::has_command=sub { 1 };
    local *main::get_zfs_device_info=sub { +{pool=>'USBpoolom'} };
    local *main::additional_log=sub {};
    local *main::redirect=sub { print "redirect $_[0]" };
    local *main::ui_print_footer=sub { print "footer $_[0]" };
    local $slice->{parts}=[{letter=>'a',device=>$dev.'a'}];
    my ($fail, $props);
    my @commands;
    local *main::backquote_command=sub {
        my $cmd=shift;
        die 'unlocked creation' unless $locked;
        push @commands, $cmd;
        $?=0;
        return "USBpoolom\t123\tONLINE\toff\n" if $cmd =~ /^zpool list /;
        return $props if defined $props && $cmd =~ /^zfs get -H -o property,value acltype,canmount,mounted,mountpoint /;
        die $cmd unless $cmd =~ /^(zfs create |zfs get )/;
        $?=$fail && index($cmd,$fail)==0 ? 256 : 0;
        return $? ? 'test error' : '';
    };
    for my $mode (qw(zfs zvol)) {
        my %args=($mode=>'sample',size=>'150M',parent=>'USBpoolom',pool_guid=>'123');
        like(request($mode.'_create',%args,pool_guid=>'124'),qr/\Q$text{pool_changed}\E/,'reject replacement pool');
        like(request($mode.'_create',%args,parent=>'old'),qr/\Q$text{pool_changed}\E/,'reject changed name');
        {
            local $ENV{REQUEST_METHOD}='GET';
            like(request($mode.'_create',%args),qr/\Q$text{write_post}\E/,'reject GET');
        }
        my $base='newfs_form.cgi?device=/dev/da11&slice=1';
        $fail='';
        is(request($mode.'_create',%args),"redirect $base&mode=$mode","return to $mode tab without prior output");
        is(request($mode.'_create',%args,part=>'a'),"redirect $base&part=a&mode=$mode","preserve nested partition on $mode tab");
        $fail='zfs create';
        my $page=request($mode.'_create',%args);
        like($page,qr/test error.*footer \Q$base\E&mode=$mode/s,"show $mode failure and return link");
        unlike($page,qr/redirect/,"no redirect on $mode failure");
    }
    $fail='zfs get ';
    my %base=(parent=>'USBpoolom',pool_guid=>'123');
    @commands=();
    for my $bad ('relative','/','/mnt/../path','/mnt//bad') {
        like(request('zfs_create',%base,zfs=>'ok',mountpoint=>$bad),qr/\Q$text{newfs_zfs_badmount}\E/,"reject mount path $bad");
    }
    like(request('zfs_create',%base,zfs=>'..'),qr/\Q$text{newfs_zfs_badname}\E/,'reject invalid dataset leaf');
    like(request('zvol_create',%base,zvol=>'ok',size=>'0'),qr/\Q$text{newfs_zvol_badsize}\E/,'reject empty volume');
    like(request('zvol_create',%base,zvol=>'ok',size=>'1G',sparse=>2),qr/\Q$text{disk_bad_input}\E/,'reject invalid sparse flag');
    like(request('zvol_create',%base,zvol=>'ok',size=>'1G',sparse=>1,refreservation=>'2G'),qr/\Q$text{newfs_zvol_badrefres}\E/,'reject excess reservation');
    ok(!grep(/^zfs create /,@commands),'invalid inputs never execute zfs create');
    is(''.zvol_bytes('1.5G'),'1610612736','compare fractional sizes in bytes');
    my %acl=(zfs=>'sample',add_inherit=>1,parent=>'USBpoolom',pool_guid=>'123');
    like(request('zfs_create',%acl),qr/\Q$text{newfs_zfs_acl_failed}\E/,'distinguish ACL failure after creation');
    $fail='';
    for my $case (['none','on','nfsv4'], ['legacy','on','nfsv4'],
            ['/mnt/data','off','nfsv4'], ['/mnt/data','noauto','nfsv4'],
            ['/mnt/data','on','posix']) {
        my ($mp, $auto, $type) = @$case;
        $props="acltype\t$type\ncanmount\t$auto\nmounted\tno\nmountpoint\t$mp\n";
        @commands=();
        my $page=request('zfs_create',%acl);
        like($page,qr/newfs_zfs_acl_skipped USBpoolom\/sample.*footer/s,"explain skipped flags for @$case");
        unlike($page,qr/\Q$text{newfs_zfs_acl_failed}\E/,'intentional skip is not a failure');
        is_deeply([map { /^(\S+ \S+)/ } @commands], ['zpool list','zfs create','zfs get'],
            'no implicit mount, ACL write or second create');
    }
    @commands=();
    like(request('zfs_create',%acl,add_inherit=>0),qr/^redirect /,'normal unmounted creation returns to list');
    is(scalar @commands,2,'no ACL probe when flags unchecked');
    $props="acltype\tnfsv4\ncanmount\ton\nmounted\tno\nmountpoint\t/mnt/data\n";
    like(request('zfs_create',%acl),qr/\Q$text{acl_mount}\E/,'report unexpected failure to mount');
    $props="acltype\tnfsv4\nmountpoint\tnone\n";
    like(request('zfs_create',%acl),qr/\Q$text{acl_probe}\E/,'incomplete properties are not a valid skip');
    $props="acltype\tnfsv4\ncanmount\ton\nmounted\tyes\nmountpoint\t/mnt/data\n";
    local *main::has_command=sub { $_[0] eq 'zfs' };
    like(request('zfs_create',%acl),qr/\Q$text{ds_acl_missing}\E/,'missing tools cannot silently skip ACL');
}
{
    # Render the create tab for a pool created with zpool create -m none.
    my ($mp, $type, $checked, $disabled, $hint) = ('none','nfsv4');
    local *main::get_zfs_device_info=sub { +{pool=>'aztaa'} };
    local *main::backquote_command=sub {
        $?=0;
        return "aztaa\t636K\t4G\t96K\t$mp\t$type\n" if $_[0] =~ /^zfs list -H -o name,used,avail,refer,mountpoint,acltype aztaa /;
        return '' if $_[0] =~ /^zfs list -H -r /;
        return "aztaa\t123\tONLINE\toff\n" if $_[0] =~ /^zpool list /;
        die $_[0];
    };
    local *main::ui_columns_start = local *main::ui_columns_row = local *main::ui_columns_end = sub { '' };
    local *main::ui_tabs_start = local *main::ui_tabs_start_tab = local *main::ui_tabs_end_tab = local *main::ui_tabs_end = sub { '' };
    local *main::ui_textbox = local *main::ui_filebox = local *main::ui_yesno_radio = sub { '' };
    local *main::ui_checkbox=sub { ($checked,$disabled)=@_[3,5]; return '' };
    local *main::ui_table_row=sub { $hint=$_[1] if $_[0] eq $text{newfs_zfs_mountpoint}; return '' };
    local *main::ui_print_footer=sub { die "rendered\n" }; # stop before CGI exit
    for my $case (['none','nfsv4','on','nfsv4',0], ['legacy','nfsv4','on','nfsv4',0],
        ['/aztaa','nfsv4','on','nfsv4',1], ['/aztaa','nfsv4','off','nfsv4',0],
        ['/aztaa','nfsv4','noauto','nfsv4',0], ['/aztaa','nfsv4','on','posixacl',0],
        ['/aztaa','posix','on','default',0], ['/aztaa','nfsv4','on','default',1]) {
        ($mp,$type,my $auto,my $acl,my $enabled)=@$case;
        is(request('newfs_form',canmount=>$auto,acltype=>$acl),"rendered\n","create form for @$case");
        is($checked ? 1 : 0,$enabled,'only check flags when applicable');
        is($disabled ? 0 : 1,$enabled,'disable unavailable flags');
        like($hint,qr/newfs_zfs_mount_inactive $mp/,'explain inheritance') if $mp !~ m{^/};
    }
}
{
    local *main::has_command=sub {1};
    my $acl=" owner\@:rwx:-------:allow\n group\@:r-x:-------:allow\n everyone\@:r-x:-------:allow\n";
    my $mounted='yes';
    my @writes;
    local *main::backquote_command=sub {
        $?=0;
        return "acltype\tnfsv4\ncanmount\ton\nmounted\t$mounted\nmountpoint\t/hopp/one\n" if $_[0] =~ /^zfs get /;
        return "hopp/one  /hopp/one\n" if $_[0] =~ /^zfs mount /;
        return $acl if $_[0] =~ /^getfacl /;
        push @writes,$_[0];
        return '';
    };
    is(apply_acl_inheritance('hopp/one'),undef,'set base NFSv4 flags');
    like($writes[0],qr{^setfacl -m owner\@:rwx:fd:allow,group\@:r-x:fd:allow,everyone\@:r-x:fd:allow /hopp/one},'preserve existing permissions');
    $acl=~s/allow/deny/;
    is(apply_acl_inheritance('hopp/one'),$text{acl_complex},'do not convert deny to allow');
    $mounted='no';
    is(apply_acl_inheritance('hopp/one'),$text{acl_mount},'report unmounted dataset');
    is(scalar @writes,1,'no writes on ambiguous ACL or missing mount');
}
done_testing();
