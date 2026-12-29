use strict;
use warnings;
use Test::More;
use FindBin;
use File::Temp qw(tempdir);
BEGIN { $INC{'WebminCore.pm'}=1 }
our (%in,%text,$module_config_directory);
$module_config_directory=tempdir(CLEANUP=>1);
open my $lang,'<',"$FindBin::Bin/../lang/en" or die $!;
while (<$lang>) { $text{$1}=$2 if /^(\w+)=(.*)/ }
my (%hidden,@writes,$locked,$scheme,$device,$outer,$inner,$busy,$fail);
sub init_config {}
sub foreign_require {}
sub get_module_acl { (partitions=>1,destroy_table=>1) }
sub ReadParse {}
sub error_setup {}
sub error { die "$_[0]\n" }
sub text { my ($k,@args)=@_; my $s=$text{$k}; $s =~ s/\$(\d+)/$args[$1-1]/g; $s }
sub quote_path { $_[0] }
sub html_escape { $_[0] }
sub urlize { $_[0] }
sub nice_size { "$_[0] bytes" }
sub has_command { $_[0] eq 'gpart' }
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
sub webmin_log {}
sub lock_file { $locked=1 }
sub unlock_file { $locked=0 }
require "$FindBin::Bin/../bsdfdisk-lib.pl";
local $INC{'./bsdfdisk-lib.pl'}=1;
no warnings qw(once redefine);
local *main::_disk_devices=sub { 'da11' };
local *main::get_all_mount_points_cached=sub { ({},[]) };
my @rows=([1,'a',0,500,'freebsd-zfs'],[2,'b',500,250,'freebsd-zfs'],[4,'d',750,250,'freebsd-ufs']);
sub reset_disk {
    $scheme=shift;
    $device=$scheme eq 'MBR' ? 'da11s2' : 'da11p2';
    @writes=();
    $inner=$outer=1;
    $busy=$fail=0;
}
sub backquote_command {
    my ($cmd)=@_;
    $?=0;
    my $type=$scheme eq 'MBR' ? 'freebsd' : 'ms-basic-data';
    return 'da11 512 5120000 10000' if $cmd =~ /^diskinfo /;
    return "Geom name: da11\nProviders:\n1. Name: da11\n   Mediasize: 5120000 (5M)\n   Sectorsize: 512\n   Mode: r0w0e0\n   ident: Kingston-USB\n   descr: Kingston\n"
        if $cmd eq 'geom disk list da11 2>/dev/null';
    if ($cmd eq 'gpart show 2>/dev/null') {
        return '' unless $outer;
        my $map="=> 63 9800 da11 $scheme (5M)\n  2048 1000 2 $type (500K)\n";
        $map.="=> 0 1000 $device BSD (500K)\n".join('',map {"  $_->[2] $_->[3] $_->[0] $_->[4] (1K)\n"} @rows) if $inner;
        return $map;
    }
    if ($cmd =~ /^gpart list (\w+) /) {
        my $parent=$1;
        my $top=$parent eq 'da11';
        my $info="Geom name: $parent\nmodified: false\nstate: OK\nscheme: ".($top?$scheme:'BSD')."\nProviders:\n";
        for my $p ($top ? ([2,substr($device,4),2048,1000,$type]) : @rows) {
            my ($i,$suffix,$start,$length,$kind)=@$p;
            my $mode=$busy && $suffix eq 'd' ? 'r1w1e1' : 'r0w0e0';
            $info.="$i. Name: $parent$suffix\n   Mode: $mode\n   type: $kind\n   index: $i\n   start: $start\n   end: ".
                ($start+$length-1)."\n   Mediasize: ".($length*512)."\n   Sectorsize: 512\n   rawuuid: sample\n";
        }
        return $info."Consumers:\n1. Name: $parent\n";
    }
    return "root / ufs rw 0 0\n" if $cmd =~ /^mount -p/;
    return "Device 1K-blocks Used Avail Capacity\n" if $cmd =~ /^swapinfo/;
    return '' if $cmd =~ /^glabel status/;
    if ($cmd =~ /^fstyp -u \/dev\/da11 /) {
        $?=256;
        return "fstyp: /dev/da11: filesystem not recognized\n";
    }
    return "$scheme 4\n2 $type 2048 1000\n" if $cmd =~ /^gpart backup da11 /;
    if ($cmd =~ /^gpart backup \Q$device\E /) {
        $?=256 if $fail;
        return "BSD 8\n".join('',map {"$_->[0] $_->[4] $_->[2] $_->[3]\n"} @rows);
    }
    die $cmd unless $locked;
    push @writes,$cmd;
    if ($cmd eq "gpart destroy -F $device 2>&1") { $inner=0 }
    elsif ($cmd eq 'gpart destroy -F da11 2>&1' || $cmd eq 'gpart delete -i 2 da11 2>&1') {
        die 'outer first' if $inner;
        $outer=0;
    }
    else { die $cmd }
    return '';
}
sub page {
    local $ENV{REQUEST_METHOD}='POST';
    local %in=(device=>'/dev/da11',operation=>'destroy',@_);
    %hidden=();
    $locked=0;
    local *STDOUT;
    my $out='';
    open STDOUT,'>',\$out or die $!;
    do "$FindBin::Bin/../disk_table.cgi";
    return $@ || $out;
}
for my $kind (qw(MBR GPT)) {
    reset_disk($kind);
    like(page(),qr/gpart destroy -F \Q$device\E\ngpart destroy -F da11/,"$kind review inner first");
    my %apply=(%hidden,ack=>1,confirm_device=>'DESTROY /dev/da11');
    $busy=1;
    like(page(%apply),qr/\Q$text{table_busy}\E/,'busy subpartition blocks destroy');
    $busy=0;
    $fail=1;
    like(page(%apply),qr/\Q$text{backup_error}\E/,'backup error blocks destroy');
    is(scalar @writes,0,'no early write');
    $fail=0;
    like(page(%apply),qr/was removed/,"$kind removal verified");
    is_deeply(\@writes,["gpart destroy -F $device 2>&1",'gpart destroy -F da11 2>&1'],'inner first');
    my ($file)=grep { m{/\Q$device\E\.gpart$} } table_backup_names();
    $file =~ s{/\w+\.gpart$}{/da11.gpart};
    for my $tasted (0,1) {
        $outer=$inner=0;
        my @restores;
        local *main::execute_command=sub {
            my ($cmd,$stdin)=@_;
            die 'unlocked restore' unless $locked;
            push @restores,$cmd;
            if ($outer) {
                die 'replace existing child' if $inner;
                like($$stdin,qr/^BSD 8\n1 freebsd-zfs/,'child backup on stdin');
                $inner=1;
            } else {
                like($$stdin,qr/^\Q$kind\E 4\n2 /,'main backup on stdin');
                $outer=1;
                $inner=$tasted;
            }
            return 0;
        };
        like(page(operation=>'restore',file=>$file),qr/gpart restore \Q$device\E/,'preview nested restore');
        like(page(%hidden,ack=>1,confirm_device=>'RESTORE /dev/da11'),qr/restored and verified/,"$kind restore with child");
        is_deeply(\@restores,[$kind eq 'GPT' ? 'gpart restore -l da11' : 'gpart restore da11',
            $tasted ? () : "gpart restore $device"],'never overwrite an auto-detected child');
    }
    for my $only (1,0) {
        reset_disk($kind);
        $locked=1;
        my ($disk)=list_disks_partitions();
        my $slice=$disk->{slices}[0];
        is(partition_write_error($disk,$slice),undef,'verified all idle');
        {
            local $rows[2][4]='freebsd-swap';
            is(clear_bsd_table($disk,$slice),$text{table_changed},'same count but different inner type');
            is(scalar @writes,0,'no write after change');
        }
        is(delete_slice($disk,$slice,partition_identity($slice),$only),undef,'nested slice operation');
        ok(!$inner && $outer==$only,'keep outer only when requested');
    }
}
{
    reset_disk('GPT');
    my $real=\&backquote_command;
    my $fs='exfat';
    my $declared='ms-basic-data';
    my $free="  63 937 - free - (468K)\n";
    my $child=$free;
    local *main::backquote_command=sub {
        $?=0;
        return "=> 40 9920 da11 GPT (5M)\n  2048 1000 2 $declared (500K)\n\n".
               "=> 63 937 da11p2 MBR (500K)\n$child" if $_[0] eq 'gpart show 2>/dev/null';
        return "$fs\n" if $_[0] eq 'fstyp -u /dev/da11p2 2>&1';
        my $out=$real->(@_);
        $out =~ s/ms-basic-data/$declared/g;
        return $out;
    };
    local *main::has_command=sub { $_[0] eq 'fstyp' || $_[0] eq 'gpart' };
    my ($disk)=list_disks_partitions();
    my $slice=$disk->{slices}[0];
    ok(!$slice->{scheme},'empty MBR signature on GPT exFAT is not a container');
    ok(grep($_->{name} eq 'exFAT',slice_formats($disk,$slice)),'format choices available again');
    for my $type (qw(freebsd-zfs freebsd-ufs linux-data)) {
        like(modify_slice($disk,$slice,{%$slice,type=>$type}),qr/Microsoft Basic Data/,"block exFAT relabel as $type");
    }
    $fs='ufs';
    ok(_gpart_tables()->{da11p2},'require exFAT evidence');
    $fs='exfat';
    for my $row ("  63 937 1 fat32 (468K)\n","$free  63 937 1 fat32 (468K)\n",
                "  63 936 - free - (468K)\n","$free [CORRUPT]\n",'') {
        $child=$row;
        ok(_gpart_tables()->{da11p2},'keep populated or uncertain MBR');
    }
    is(scalar @writes,0,'detection never writes the boot sector');
    $child=$free;
    for my $type (qw(freebsd-zfs freebsd-ufs)) {
        reset_disk('GPT');
        $inner=0;
        $declared=$type;
        my ($d)=list_disks_partitions();
        my $s=$d->{slices}[0];
        ok(!$s->{scheme},"ignore empty exFAT MBR even on $type");
        is(partition_write_error($d,$s),undef,'verify identity before confirmation');
        $locked=1;
        is(delete_slice($d,$s,partition_identity($s)),undef,"delete mismatched $type");
        is_deeply(\@writes,['gpart delete -i 2 da11 2>&1'],'only delete the outer entry');
    }
}
{
    my ($type,$fs,$row) = ('ntfs','exfat',"  63 937 - free - (468K)\n");
    local *main::has_command=sub { $_[0] eq 'fstyp' || $_[0] eq 'gpart' };
    local *main::backquote_command=sub {
        $?=0;
        return "=> 63 1000 da11 MBR (500K)\n  63 1000 1 $type (500K)\n\n".
               "=> 63 937 da11s1 MBR (468K)\n$row" if $_[0] eq 'gpart show 2>/dev/null';
        return "$fs\n" if $_[0] eq 'fstyp -u /dev/da11s1 2>&1';
        die $_[0];
    };
    ok(!_gpart_tables()->{da11s1},'exFAT boot signature on MBR type 7 is not a nested table');
    $type='freebsd';
    ok(_gpart_tables()->{da11s1},'preserve a nested table on other MBR types');
    $type='ntfs';
    $fs='ntfs';
    ok(_gpart_tables()->{da11s1},'require exFAT evidence on MBR type 7');
    $fs='exfat';
    $row="  63 937 1 fat32 (468K)\n";
    ok(_gpart_tables()->{da11s1},'protect a populated MBR inside type 7');
}
done_testing();
