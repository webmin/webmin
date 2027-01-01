use strict;
use warnings;
use Test::More;
use FindBin;
BEGIN { $INC{'WebminCore.pm'}=1 }
our (%in,%text,$module_config_directory);
$module_config_directory='/mock';
open my $fh,'<',"$FindBin::Bin/../lang/en" or die $!;
while (<$fh>) { $text{$1}=$2 if /^(\w+)=(.*)/ }
my (%hidden,@writes,@calls,$locked,$backups,$changed,$bad,$missing,$fs,$verified,$type);
my $dev='/dev/da11p15';
my $uuid='12345678-2222-3333-4444-123456789012';
my $mode='r0w0e0';
my $serial='Kingston-USB';
my $size=67108864;
sub init_config {}
sub get_module_acl { (partitions=>1) }
sub foreign_require {}
sub ReadParse {}
sub error_setup {}
sub error { die "$_[0]\n" }
sub text { my ($k,@args)=@_; my $s=$text{$k}; $s =~ s/\$(\d+)/$args[$1-1]/g; $s }
sub quote_path { $_[0] }
sub html_escape { my $s=shift; $s =~ s/</&lt;/g; $s }
sub urlize { $_[0] }
sub nice_size { "$_[0] bytes" }
sub has_command { $_[0] !~ m{^/} && $_[0] ne ($missing // '') }
sub fdisk::device_status { () }
sub ui_print_header {}
sub ui_print_unbuffered_header {}
sub ui_print_footer {}
sub ui_form_start { "<form action='$_[0]'>" }
sub ui_form_end { $_[0] ? "<button>$_[0][0][1]</button></form>" : '</form>' }
sub ui_hidden { $hidden{$_[0]}=$_[1]; '' }
sub ui_table_start { '' }
sub ui_table_row { "$_[0] $_[1]\n" }
sub ui_table_end { '' }
sub ui_checkbox { join ' ', @_ }
sub ui_textbox { $_[0] }
sub ui_select { join ',',map { $_->[0] } @{$_[2]} }
sub ui_alert_box { $_[0] }
my $log;
sub webmin_log { $log=$_[0] }
sub additional_log {}
sub lock_file { $locked=1 }
sub unlock_file { $locked=0 }
require "$FindBin::Bin/../bsdfdisk-lib.pl";
local $INC{'./bsdfdisk-lib.pl'}=1;
no warnings qw(once redefine);
my $part={device=>$dev,number=>15,startblock=>40,parts=>[]};
my $disk={device=>'/dev/da11',scheme=>'GPT',mounts=>[],sectorsize=>512,slices=>[$part]};
local *main::list_disks_partitions=sub {
    @$part{qw(size blocks type)}=($size,$size/512,$type);
    return ($disk);
};
local *main::backup_partition_tables=sub {
    die 'unlocked backup' unless $locked;
    $backups++;
    $changed->() if $changed;
    return $bad eq 'backup' ? 'backup failed' : undef;
};
sub backquote_command {
    my ($cmd)=@_;
    push @calls,$cmd;
    $?=0;
    return "Geom name: da11\nProviders:\n1. Name: da11\n   Mediasize: 512000000 (500M)\n   Sectorsize: 512\n   ident: $serial\n"
        if $cmd eq 'geom disk list da11 2>/dev/null';
    return '' if $cmd =~ /^(?:glabel status|zpool status)/;
    if ($cmd eq 'gpart list da11 2>/dev/null') {
        my $end=39+$size/512;
        my $name=disk_name($dev);
        return "Geom name: da11\nmodified: false\nstate: OK\nscheme: $disk->{scheme}\nProviders:\n1. Name: $name\n   Mediasize: $size\n   Sectorsize: 512\n   Mode: $mode\n   rawuuid: $uuid\n   label: DATA\n   type: $type\n   index: $part->{number}\n   start: 40\n   end: $end\n";
    }
    if ($cmd eq "fstyp -u $dev 2>&1") {
        return "$fs\n" if $fs;
        $?=256;
        return $bad eq 'fstyp' ? 'read error' : "$dev: filesystem not recognized\n";
    }
    if ($cmd eq "zdb -l $dev 2>/dev/null") {
        $?=$bad eq 'zdb' ? 256 : 512;
        return '';
    }
    if ($cmd =~ /^newfs_msdos -N /) {
        $?=256 if $bad eq 'fat';
        return 'warning: limiting file system size' if $bad eq 'limit';
        return '' if $bad eq 'empty';
        return 'FAT geometry';
    }
    die "Unexpected command: $cmd" unless $locked && $backups && $cmd =~ /^(?:mke2fs|newfs_msdos|mkexfatfs|mkfs\.exfat|mkntfs) /;
    push @writes,$cmd;
    $fs=$verified;
    $?=256 if $bad eq 'format';
    return '<tool>';
}
sub page {
    my ($method,%args)=@_;
    local $ENV{REQUEST_METHOD}=$method;
    local %in=(device=>'/dev/da11',slice=>15,%args);
    %hidden=@writes=@calls=();
    $locked=$backups=0;
    local *STDOUT;
    my $out='';
    open STDOUT,'>',\$out or die $!;
    do "$FindBin::Bin/../format.cgi";
    return $@ || $out;
}
$bad='';
for my $case (
    (map { ["EXT$_","mke2fs -t ext$_ -F",'ext2fs'] } (2,3,4)),
    (map { ["FAT$_","newfs_msdos -F $_",'msdosfs'] } (12,16,32)),
    ['exFAT','mkexfatfs','exfat'],['NTFS','mkntfs -Q','ntfs']
) {
    my ($fmt,$cmd,$expected)=@$case;
    $type=$fmt =~ /^EXT/ ? 'linux-data' : 'ms-basic-data';
    $verified=$expected;
    $fs='';
    my $review = page('POST',format=>$fmt);
    like($review,qr/format\.cgi.*bsd-job-wait" hidden.*Formatting \Q$dev\E as \Q$fmt\E.*role="timer".*<progress [^>]+>.*addEventListener\('submit'/s,"$fmt waits only on confirmation");
    unlike($review,qr/<progress [^>]*value=/,'no invented percentage');
    like($review,qr{\Q$cmd $dev\E.*first_format 1 .*new partition.*0 required.*Format as \Q$fmt\E}s,"$fmt review");
    unlike($review,qr/confirm_device/,'first format uses the checkbox');
    ok(!@writes && !$backups,'review is read only');
    my %apply=(%hidden,first_format=>1);
    page('POST',%apply,first_format=>0);
    ok(!@writes && !$backups,'explicit acknowledgement required');
    like(page('POST',%apply),qr/bsd-job-running.*display:none.*&lt;tool>.*filesystem family was verified/s,"$fmt stops waiting and reports verification");
    is_deeply(\@writes,["$cmd $dev </dev/null 2>&1"],'one command on exact target');
    ok(!$locked && $backups == 1,'backup and unlock');
}
$fs='ext2fs';
$type='linux-data';
like(page('POST',format=>'EXT4'),qr/confirm_device/,'reformat still needs the target path');
page('POST',%hidden,first_format=>1);
ok(!@writes && !$backups,'first format flag cannot overwrite a recognized filesystem');
$fs='';
$size=1048576;
page('POST',format=>'EXT2');
like(data_format_button($part,'',$disk),qr/EXT2.*EXT3, EXT4.*16 MiB/,'small partition choices');
like(page('POST',format=>'EXT4'),qr/16 MiB/,'size enforced on server');
$size=67108864;
$missing='mke2fs';
like(data_format_button($part,'',$disk),qr/disabled.*mke2fs/,'missing tool visible');
like(page('POST',format=>'EXT4'),qr/mke2fs/,'missing tool checked on server');
$missing='gpart';
like(page('POST',format=>'EXT4'),qr/\Q$text{data_invalid}\E/,'legacy backend excluded');
$missing='';
page('POST',format=>'EXT4');
my %apply=(%hidden,first_format=>1);
for my $case ([format=>'FAT32'],[format=>'EXT2'],[format=>'EXT4 -F'],[part=>'a'],
              [device=>'/dev/da0'],[slice=>3],[first_format=>0],[confirm_device=>'wrong'],[snapshot=>'wrong']) {
    page('POST',%apply,@$case);
    ok(!@writes && !$backups,"reject @$case");
}
page('GET',%apply);
ok(!@writes,'GET cannot format');
for my $case ([\$part->{used},'/mnt'],[\$part->{active},1],[\$mode,'r1w0e0'],[\$part->{scheme},'BSD'],
              [\$fs,'zfs'],[\$fs,'geli'],[\$bad,'zdb'],[\$bad,'fstyp'],[\$bad,'backup']) {
    my ($var,$new)=@$case;
    my $old=$$var;
    $$var=$new;
    page('POST',%apply);
    ok(!@writes,"block unsafe format: $new");
    $$var=$old;
}
$changed=sub { $uuid='00000000-1111-2222-3333-444444444444' };
like(page('POST',%apply),qr/\Q$text{write_changed}\E/,'device changed during backup');
ok(!@writes,'replaced device untouched');
$changed=undef;
$bad='fat';
$type='ms-basic-data';
like(page('POST',format=>'FAT32'),qr/\Q$text{data_geometry}\E/,'reject bad FAT layout before write');
for my $result ('limit','empty') {
    $bad=$result;
    like(page('POST',format=>'FAT12'),qr/\Q$text{data_geometry}\E/,"reject FAT dry run: $bad");
    ok(!@writes && !exists $hidden{snapshot},'no confirmation for doubtful geometry');
}
$bad='';
$missing='mkexfatfs';
like(page('POST',format=>'exFAT'),qr/mkfs\.exfat /,'alternate exFAT tool');
$verified='ufs';
like(page('POST',%hidden,first_format=>1),qr/\Q$text{data_unverified}\E/,'mismatch not success');
is($log,'format_unverified','log distinguishes an unverified result');
$bad='format';
page('POST',format=>'NTFS');
like(page('POST',%hidden,confirm_device=>$dev,ack=>1),qr/bsd-job-running.*display:none.*creation failed/s,'tool failure stops waiting');
is($log,'format_failed','failed command never logged as creation');
$bad=$missing='';
$disk->{scheme}='MBR';
$disk->{size}=512000000;
$dev=$part->{device}='/dev/da11s3';
$part->{number}=3;
for my $case ([fat32=>'FAT32'],[fat32lba=>'FAT32'],[fat16=>'FAT16'],
              (map { ['linux-data'=>"EXT$_"] } 2..4),[ntfs=>'NTFS'],[ntfs=>'exFAT']) {
    $type=$case->[0];
    my $variant=lc($case->[1]);
    $verified=$type eq 'linux-data' ? 'ext2fs' : $type eq 'ntfs' ? $variant : 'msdosfs';
    $fs='';
    my $review=page('POST',slice=>3,format=>$case->[1]);
    like($review,qr{da11s3.*first_format}s,"MBR $type review");
    unlike($review,qr/GPT partition label/,'omit GPT label');
    my %args=(%hidden,first_format=>1);
    page('POST',%args,confirm_device=>'/dev/da11p3');
    ok(!@writes,'GPT path cannot confirm MBR');
    like(page('POST',%args),qr/filesystem family was verified/,"MBR $case->[1] verified");
    like($writes[0],qr/^mke2fs -t $variant -F /,'requested EXT variant') if $type eq 'linux-data';
    like($writes[0] // '',qr{/dev/da11s3 },'MBR exact target');
}
$type='fat32';
like(page('POST',slice=>3,format=>'FAT32'),qr/Kingston-USB/,'review physical MBR drive');
$changed=sub { $serial='other' };
like(page('POST',%hidden,confirm_device=>$dev,ack=>1),qr/\Q$text{write_changed}\E/,'reject swapped MBR drive');
ok(!@writes,'no format after MBR drive change');
$changed=undef;
like(page('POST',slice=>3,format=>'FAT16'),qr/\Q$text{data_invalid}\E/,'reject incompatible MBR type');
is(ufs_target_error($disk,$part),$text{ufs_type_required},'block UFS on MBR FAT');
$part->{scheme}='BSD';
like(page('POST',slice=>3,format=>'FAT32'),qr/\Q$text{data_invalid}\E/,'nested table blocks format');
done_testing();
