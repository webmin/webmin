use strict;
use warnings;
use Test::More;
use FindBin;
BEGIN { $INC{'WebminCore.pm'}=1 }
our (%in,%text,$module_config_directory);
$module_config_directory='/mock';
open my $fh,'<',"$FindBin::Bin/../lang/en" or die $!;
while (<$fh>) { $text{$1}=$2 if /^(\w+)=(.*)/ }
close $fh;
my (%hidden,@writes,$locked,$backups);
sub init_config {}
sub get_module_acl { (partitions=>1,datasets=>1,destroy_table=>1) }
sub foreign_require {}
sub ReadParse {}
sub error_setup {}
sub error { die "$_[0]\n" }
sub text { my ($k,@args)=@_; my $s=$text{$k}; $s =~ s/\$(\d+)/$args[$1-1]/g; $s }
sub quote_path { $_[0] }
sub html_escape { $_[0] }
sub urlize { $_[0] }
sub nice_size { "$_[0] bytes" }
sub has_command { $_[0] =~ /^(gpart|glabel|fstyp|zpool|efibootmgr)$/ }
sub fdisk::device_status { () }
sub ui_print_header {}
sub ui_print_footer {}
sub ui_form_start { $_[0] }
sub ui_form_end { '' }
sub ui_hidden { $hidden{$_[0]}=$_[1]; '' }
sub ui_table_start { '' }
sub ui_table_row { "$_[0] $_[1]\n" }
sub ui_table_end { '' }
sub ui_checkbox { $_[2] }
sub ui_textbox { $_[0] }
sub ui_buttons_start { '' }
sub ui_buttons_end { '' }
sub ui_buttons_row { "$_[0] $_[1]" }
sub webmin_log {}
sub lock_file { $locked=1 }
sub unlock_file { $locked=0 }
require "$FindBin::Bin/../bsdfdisk-lib.pl";
local $INC{'./bsdfdisk-lib.pl'}=1;
no warnings qw(once redefine);
local *main::_disk_devices=sub { 'da11' };
local *main::get_all_mount_points_cached=sub { ({},[]) };
my $original='5c2b1610-0a99-11f1-98d7-a0b3cce009f5';
my ($serial,$mode,$child,$uuid)=('Kingston-USB','r0w0e0','r0w0e0',$original);
my $firmware="BootCurrent: 0001\n+Boot0001* FreeBSD HD(1,GPT,12345678-2222-3333-4444-123456789012,0x28,0x82000)/File(boot)\n";
my $type='freebsd-boot';
my ($sibling,$flag)=('','');
my ($scheme,$boot)=('GPT',1);
my ($mount,$swap,$zfs,$failure,$signature,$skip,$bad_probe)=('','','','','',0,'');
my $after_backup;
local *main::backup_partition_tables=sub {
    die 'unlocked backup' unless $locked;
    $backups++;
    $after_backup->() if $after_backup;
    return $failure || undef;
};
sub backquote_command {
    my ($cmd)=@_;
    $?=0;
    if ($bad_probe && index($cmd,$bad_probe)==0) { $?=256; return '' }
    return 'da11 512 61991813120 121077760' if $cmd =~ /^diskinfo /;
    return "Geom name: da11\nProviders:\n1. Name: da11\n   Mediasize: 61991813120 (58G)\n   Sectorsize: 512\n   Mode: $mode\n   ident: $serial\n   descr: Kingston DataTraveler\n"
        if $cmd eq 'geom disk list da11 2>/dev/null';
    if ($cmd eq 'gpart show 2>/dev/null') {
        return '' unless $scheme;
        return "=> 40 121077680 da11 $scheme (58G)\n".($boot
            ? "   40 2008 3 $type $flag (1004K)\n" : "   40 2008 - free - (1004K)\n").
            ($sibling ? "   2048 121075672 1 freebsd-zfs (58G)\n" : "   2048 121075672 - free - (58G)\n");
    }
    if ($cmd eq 'gpart list da11 2>/dev/null') {
        my $parts=$boot ? "Providers:\n1. Name: da11p3\n   Mode: $child\n   rawuuid: $uuid\n   type: $type\n   index: 3\n   start: 40\n   end: 2047\n" : '';
        $parts.="2. Name: da11p1\n   Mode: r1w1e1\n   rawuuid: 11111111-2222-3333-4444-123456789012\n   type: freebsd-zfs\n   index: 1\n   start: 2048\n   end: 121077719\n" if $sibling;
        return "Geom name: da11\nmodified: false\nstate: OK\nscheme: $scheme\n".$parts."Consumers:\n1. Name: da11\n";
    }
    return "zroot/ROOT/default / zfs rw 0 0\n$mount" if $cmd eq 'mount -p 2>/dev/null';
    return "Device 1K-blocks Used Avail Capacity\n$swap" if $cmd eq 'swapinfo -k 2>/dev/null';
    return "gpt/USB N/A da11p3\ngpt/efiboot0 N/A ada0p1\n" if $cmd eq 'glabel status -s 2>/dev/null';
    return $firmware if $cmd eq 'efibootmgr -v 2>/dev/null';
    if ($locked && $cmd eq 'gpart delete -i 3 da11 2>&1') {
        push @writes,$cmd;
        $boot=0 unless $skip;
        return '';
    }
    return "pool: zroot\n /dev/ada0p3 ONLINE 0 0 0\n$zfs" if $cmd eq 'zpool status -P 2>/dev/null';
    if ($cmd eq 'fstyp -u /dev/da11 2>&1') {
        return "$signature\n" if $signature;
        $?=256;
        return "fstyp: /dev/da11: filesystem not recognized\n";
    }
    die "Unexpected command $cmd" unless $locked &&
        $cmd =~ /^gpart (destroy(?: -F)?|create -s (GPT|MBR)) da11 2>&1$/;
    push @writes,$cmd;
    unless ($skip) { $scheme=$2 // ''; $boot=0 }
    return '';
}
sub page {
    my ($method,%args)=@_;
    local $ENV{REQUEST_METHOD}=$method;
    local %in=(device=>'/dev/da11',operation=>'destroy',%args);
    %hidden=();
    $locked=0;
    local *STDOUT;
    my $out='';
    open STDOUT,'>',\$out or die $!;
    do "$FindBin::Bin/../disk_table.cgi";
    return $@ || $out;
}
{
    no warnings 'redefine';
    local *main::get_module_acl=sub { (partitions=>1,datasets=>1,destroy_table=>0) };
    like(page('GET'),qr/\Q$text{disk_denied}\E/,'table destruction requires its own permission');
    like(page('POST',stage=>'apply'),qr/\Q$text{disk_denied}\E/,'direct submit cannot bypass ACL');
}
my $review=page('GET');
like($review,qr{Kingston-USB.*da11p3 freebsd-boot.*gpart destroy -F da11.*DESTROY /dev/da11}s,
    'review shows media, boot partition, command and typed phrase');
my %apply=(%hidden,confirm_device=>'DESTROY /dev/da11',ack=>1);
my $usb_boot="BootCurrent: 0001\n+Boot0001* FreeBSD HD(3,GPT,$uuid,0,1)\n";
my $normal_boot=$firmware;
$firmware=$usb_boot;
like(page('POST',%apply),qr/\Q$text{boot_current}\E/,'unmounted firmware boot disk protected from destroy');
$firmware='';
like(page('GET'),qr/\Q$text{boot_firmware}\E/,'missing firmware entry blocks boot disk review');
$firmware=$normal_boot;
like(page('GET',%apply),qr/\Q$text{table_request}\E/,'GET never destroys');
like(page('POST',%apply,device=>'/dev/da11p3'),qr/\Q$text{table_request}\E/,'whole device required');
like(page('POST',%apply,ack=>0),qr/\Q$text{table_confirm_error}\E/,'acknowledgement required');
like(page('POST',%apply,confirm_device=>'/dev/da11'),qr/\Q$text{table_confirm_error}\E/,'bare path insufficient');
like(page('POST',%apply,operation=>'GPT'),qr/\Q$text{table_confirm_error}\E/,'cannot change action');
for my $case ( [\$mode,'r1w1e1'], [\$child,'r1w0e0'],
    [\$mount,"/dev/gpt/USB /boot/efi msdosfs rw 2 2\n"],
    [\$swap,"/dev/da11p3 1000 0 1000 0%\n"], [\$zfs,"   /dev/da11 ONLINE 0 0 0\n"]) {
    my $old=${$case->[0]};
    ${$case->[0]}=$case->[1];
    like(page('POST',%apply),qr/\Q$text{table_busy}\E/,'busy disk or alias blocks reset');
    ${$case->[0]}=$old;
}
$bad_probe='mount -p';
like(page('POST',%apply),qr/mount -p/,'failed inventory blocks reset');
$bad_probe='';
$uuid='12345678-2222-3333-4444-123456789011';
like(page('POST',%apply),qr/\Q$text{table_changed}\E/,'partition identity changed');
$uuid=$original;
$failure='backup failed';
like(page('POST',%apply),qr/backup failed/,'mandatory backup');
$failure='';
$after_backup=sub { $serial='different' };
like(page('POST',%apply),qr/\Q$text{table_changed}\E/,'USB replacement during backup');
$serial='Kingston-USB';
$after_backup=undef;
is_deeply(\@writes,[],'no writes after failed checks');
$skip=1;
like(page('POST',%apply),qr/\Q$text{table_verify}\E/,'successful exit alone is insufficient');
$skip=0;
like(page('POST',%apply),qr/partition table on .* was removed/,'verify removal');
is($writes[-1],'gpart destroy -F da11 2>&1','only the selected table is removed');
ok(!$locked && $backups,'write unlocked after backup and verification');
like(page('POST',%apply),qr/\Q$text{table_changed}\E/,'no repeated destroy');
$signature='ufs';
like(page('GET',operation=>'GPT'),qr/\Q$text{table_signature}\E/,'protect whole-disk filesystem');
$signature='';
for my $type (qw(GPT MBR)) {
    like(page('GET',operation=>$type),qr/gpart create -s $type da11/,'review creation');
    my %init=(%hidden,confirm_device=>'/dev/da11',ack=>1);
    like(page('POST',%init),qr/empty partition table .* verified/,'verify new empty table');
    is($writes[-1],"gpart create -s $type da11 2>&1",'selected scheme');
    like(page('POST',%init),qr/\Q$text{table_changed}\E/,'never create over an existing table');
    like(page('GET'),qr/gpart destroy da11/,'empty table requires no force flag');
    like(page('POST',%hidden,confirm_device=>'DESTROY /dev/da11',ack=>1),qr/was removed/,'remove empty table');
}
# A live pool on a sibling blocks whole-disk destruction, not removal
# of a separate, verified idle test partition.
$scheme='GPT';
$boot=$sibling=1;
$mode='r1w1e2';
$mount="/dev/gpt/efiboot0 /boot/efi msdosfs rw 2 2\n";
my $other_pool="pool: hopp\n /dev/da11p1 ONLINE 0 0 0\n";
$zfs=$other_pool;
my %one=(operation=>'delete_boot',slice=>3);
my $count=@writes;
like(page('GET'),qr/\Q$text{table_busy}\E/,'busy parent still blocks whole disk');
for my $candidate (qw(efi bios-boot freebsd-boot apple-boot)) {
    $type=$candidate;
    like(page('GET',%one),qr{da11p3 $type.*gpart delete -i 3 da11.*DELETE /dev/da11p3}s,"review $type only");
}
$type='bios-boot';
page('GET',%one);
my %delete=(%hidden,confirm_device=>'DELETE /dev/da11p3',ack=>1);
is($delete{slice},3,'bind index');
like(page('GET',%delete),qr/\Q$text{table_request}\E/,'GET never deletes');
like(page('POST',%delete,slice=>1),qr/\Q$text{table_confirm_error}\E/,'phrase binds partition');
like(page('POST',%delete,ack=>0),qr/\Q$text{table_confirm_error}\E/,'explicit acknowledgement');
like(page('POST',%delete,operation=>'destroy'),qr/\Q$text{table_request}\E/,'cannot switch to disk destruction');
like(page('POST',%delete,snapshot=>'stale'),qr/\Q$text{table_changed}\E/,'stale review');
{
    local *main::get_module_acl=sub { (partitions=>1,destroy_table=>0) };
    like(page('POST',%delete),qr/\Q$text{disk_denied}\E/,'boot deletion requires destructive permission');
}
for my $case (
    [\$type,'freebsd-ufs','write_boot'], [\$flag,'[bootme]','write_boot'],
    [\$child,'r1w0e0','table_busy'], [\$swap,"/dev/da11p3 1024 0 1024 0%\n",'table_busy'],
    [\$zfs,"pool: data\n /dev/gpt/USB ONLINE 0 0 0\n",'table_busy'],
    [\$mount,"/dev/gpt/USB /boot/efi msdosfs rw 2 2\n",'table_busy'],
    [\$mount,"/dev/da11p1 /boot ufs rw 0 0\n",'boot_unknown'],
    [\$mount,"/dev/gpt/unknown /boot/efi msdosfs rw 2 2\n",'boot_unknown'],
    [\$zfs," /dev/da11p1 ONLINE 0 0 0\n",'boot_unknown'],
    [\$firmware,"BootCurrent: 0001\n",'boot_firmware'],
    [\$firmware,"BootCurrent: 0001\n+Boot0001* FreeBSD HD(3,GPT,$uuid,0,1)\n",'boot_current'],
    [\$firmware,"BootCurrent: 0001\n+Boot0001* FreeBSD HD(1,GPT,11111111-2222-3333-4444-123456789012,0,1)\n",'boot_current']
) {
    my ($var,$new,$reason)=@$case;
    my $old=$$var;
    $$var=$new;
    like(page('POST',%delete),qr/\Q$text{$reason}\E/,"blocked $reason for $new");
    $$var=$old;
}
$failure='backup failed';
like(page('POST',%delete),qr/backup failed/,'boot backup mandatory');
$failure='';
$after_backup=sub { $child='r1w1e1' };
like(page('POST',%delete),qr/\Q$text{table_busy}\E/,'recheck after backup');
$child='r0w0e0';
$after_backup=sub { $firmware=$usb_boot };
like(page('POST',%delete),qr/\Q$text{boot_current}\E/,'firmware rechecked after backup');
$firmware=$normal_boot;
$after_backup=undef;
is(scalar @writes,$count,'all rejected boot operations made no change');
$skip=1;
like(page('POST',%delete),qr/\Q$text{table_verify}\E/,'no success without observed free space');
$skip=0;
like(page('POST',%delete),qr{Removed /dev/da11p3 and verified},'only idle boot entry deleted');
is($writes[-1],'gpart delete -i 3 da11 2>&1','never destroys the table');
ok(!$locked && $scheme eq 'GPT' && $sibling,'sibling and table intact');
like(page('POST',%delete),qr/\Q$text{write_boot}\E/,'no repeated deletion');
{
    require File::Temp;
    local $module_config_directory=File::Temp::tempdir(CLEANUP=>1);
    my $dir=table_backup_dir();
    my $stamp='20261223141123-1234-1';
    mkdir $dir or die $!;
    mkdir "$dir/$stamp" or die $!;
    my $file="$stamp/da11.gpart";
    my $data="GPT 128\n2 ms-basic-data 40 4000 da11p2\n";
    open my $save,'>:raw',"$dir/$file" or die $!;
    print {$save} $data;
    close $save;
    $scheme=$sibling='';
    $mount=$swap=$zfs=$signature=$bad_probe='';
    $mode='r0w0e0';
    $boot=0;
    my $cmd=\&backquote_command;
    local *main::backquote_command=sub {
        if ($_[0] eq 'gpart backup da11 2>/dev/null') { $?=0; return $data }
        return $cmd->(@_);
    };
    my @restores;
    local *main::execute_command=sub {
        die 'unlocked restore' unless $locked;
        my ($command,$input)=@_;
        push @restores,[$command,$$input];
        $scheme='GPT';
        return 0;
    };
    my $review=page('POST',operation=>'restore',file=>$file);
    like($review,qr/RESTORE \/dev\/da11/,'explicit restore phrase');
    like($review,qr/2 ms-basic-data 40 4000 da11p2/,'review source table');
    my %restore=(%hidden,confirm_device=>'RESTORE /dev/da11',ack=>1);
    like(page('GET',%restore),qr/\Q$text{table_request}\E/,'GET never restores');
    like(page('POST',%restore,file=>'../da11.gpart'),qr/\Q$text{restore_invalid}\E/,'reject forged source');
    like(page('POST',%restore,ack=>0),qr/\Q$text{table_confirm_error}\E/,'mandatory confirmation');
    $serial='different';
    like(page('POST',%restore),qr/\Q$text{table_changed}\E/,'detect device replacement');
    $serial='Kingston-USB';
    $mode='r1w1e1';
    like(page('POST',%restore),qr/\Q$text{table_busy}\E/,'block busy drive');
    $mode='r0w0e0';
    is(scalar @restores,0,'no write for rejected restores');
    like(page('POST',%restore),qr/restored and verified/,'restore to blank disk');
    is_deeply($restores[0],['gpart restore -l da11',$data],'validated table passed on stdin');
    like(page('POST',operation=>'restore',file=>$file),qr/gpart restore -F -l da11/,'review replacing existing table');
    %restore=(%hidden,confirm_device=>'RESTORE /dev/da11',ack=>1);
    $failure='backup failed';
    like(page('POST',%restore),qr/backup failed/,'cannot overwrite without backup');
    $failure='';
    $data=~s/4000/4001/;
    like(page('POST',%restore),qr/\Q$text{restore_stop}\E/,'verify restored rows even with successful exit');
}
done_testing();
