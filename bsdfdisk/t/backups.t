use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
BEGIN { $INC{'WebminCore.pm'}=1 }
sub init_config {}
sub foreign_require {}
sub has_command { $_[0] eq 'gpart' }
sub quote_path { $_[0] }
our $module_config_directory = tempdir(CLEANUP=>1);
our %text = (backup_error=>'cannot back up');
require "$FindBin::Bin/../bsdfdisk-lib.pl";
my $disk = { device=>'/dev/da1', scheme=>'MBR', blocks=>10000, free=>[[600,10000]],
             slices=>[{device=>'/dev/da1s1', number=>1, scheme=>'BSD'}] };
my (@calls,$fail);
sub backquote_command {
    my ($cmd)=@_;
    push @calls,$cmd;
    $?=0;
    return "MBR 4\n1 freebsd 1 599\n" if $cmd eq 'gpart backup da1 2>/dev/null';
    if ($cmd eq 'gpart backup da1s1 2>/dev/null') {
        $?=256 if $fail;
        return "BSD 8\n1 freebsd-ufs 0 599\n";
    }
    die "Unexpected write: $cmd";
}
is(backup_partition_tables($disk),undef,'save nested tables');
my @files = table_backup_names();
is(scalar @files,2,'one per provider');
for my $name (@files) {
    open my $fh,'<',table_backup_dir()."/$name" or die $!;
    is(scalar <$fh>, $name =~ /s1\./ ? "BSD 8\n" : "MBR 4\n",'native format');
    close $fh;
}
is(backup_partition_tables($disk),undef,'second save');
is(scalar(()=table_backup_names()),4,'no overwrite');
$fail=1;
is(create_slice($disk,{number=>2,startblock=>600,blocks=>400,type=>'freebsd'}),
    $text{backup_error},'failed inner backup stops outer change');
ok(!grep(/^gpart add/,@calls),'no write on failure');
is(scalar(()=table_backup_names()),4,'failed nested backup publishes no partial set');
my $old='20241011093000-537-1-da1.gpart';
open my $legacy,'>',table_backup_dir()."/$old" or die $!;
print {$legacy} "MBR 4\n";
close $legacy;
ok(grep($_ eq $old,table_backup_names()),'existing backups remain accessible');
{
    no warnings 'redefine';
    local *main::has_command = sub { $_[0] =~ /^(fdisk|disklabel)$/ };
    local *main::backquote_command = sub {
        my ($cmd) = @_;
        $? = 0;
        return "Part Start Size Type Flags\n 1: 1 599 0xa5 0x00\n"
            if $cmd eq 'fdisk -s /dev/da1 2>/dev/null';
        return "  a: 500 16 4.2BSD\n  c: 599 0 unused\n"
            if $cmd eq 'disklabel /dev/da1s1 2>&1';
        die "Unexpected legacy command: $cmd";
    };
    is(backup_partition_tables($disk),undef,'legacy nested tables use fdisk and disklabel');
    my @legacy = table_backup_names();
    ok(grep(m{/da1\.fdisk$}, @legacy), 'legacy MBR summary saved');
    ok(grep(m{/da1s1\.bsdlabel$}, @legacy), 'legacy nested BSD label saved');
    local *main::backquote_command = sub {
        $? = 0;
        return "Part Start Size Type Flags\n 1: 1 599 0xee 0x00\n";
    };
    is(backup_partition_tables($disk),$text{backup_error},'refuse a protective MBR as an fdisk backup');
}
{
    no warnings 'redefine';
    my $gpt={device=>'/dev/da11',scheme=>'GPT',blocks=>10000,sectorsize=>512,
        slices=>[{device=>'/dev/da11p2',number=>2,scheme=>'BSD'}]};
    local *main::backquote_command=sub {
        $?=0;
        return "GPT 128\n2 ms-basic-data 40 4000 da11p2\n" if $_[0] eq 'gpart backup da11 2>/dev/null';
        return "BSD 8\n1 freebsd-zfs 0 500\n2 freebsd-zfs 500 1000\n4 freebsd-ufs 1500 2000\n"
            if $_[0] eq 'gpart backup da11p2 2>/dev/null';
        die $_[0];
    };
    is(backup_partition_tables($gpt),undef,'save GPT with old MBR disklabel at same offset');
    my ($main)=grep { m{/da11\.gpart$} } table_backup_names();
    my ($inner)=grep { m{/da11p2\.gpart$} } table_backup_names();
    ok($main && $inner,'both native backups listed');
    my $plan=table_restore_plan($gpt,$main);
    is(scalar @{$plan->{tables}},2,'restore includes inner table');
    is($plan->{tables}[1]{name},'da11p2','restore correct parent');
    ok(!table_restore_plan({%$gpt,sectorsize=>4096},$main),'reject changed sector size');
    ok(!table_restore_plan({%$gpt,device=>'/dev/da12'},$main),'reject other disk');
    my $path=table_backup_dir()."/$inner";
    my $saved=table_backup_set($main)->{$inner};
    unlink $path or die $!;
    ok(!table_restore_plan($gpt,$main),'do not restore a new set missing a child');
    for my $data ("BSD 8\n",$saved) {
        open my $child,'>:raw',$path or die $!;
        print {$child} $data;
        close $child;
        is(!!table_restore_plan($gpt,$main),!!($data eq $saved),'restore only original contents');
    }
    ok(!table_backup_set('../da11.gpart'),'no unlisted backup path');
    ok(!parse_saved_table("GPT 128\n1 freebsd-ufs 32 200\n",512,512),'protect primary GPT');
    ok(!parse_saved_table("GPT 128\n1 freebsd-ufs 40 440\n",512,512),'protect backup GPT');
    for my $bad ("GPT 128\n2 fat32 40 100\n1 linux 90 100\n","BSD 8\n4 freebsd-ufs 40 999\n",
                 "GPT 128\n1 freebsd-ufs 40 1\n1 freebsd-ufs 60 2\n","MBR 4\n5 linux 1 1\n") {
        ok(!parse_saved_table($bad,512),'invalid layout refused');
    }
    local $text{backup_changed}='changed';
    is(delete_table_backup($inner,'stale'),'changed','stale deletion refused');
    is(delete_table_backup($inner,$plan->{digest}),undef,'delete reviewed set via inner file');
    ok(!table_backup_set($main) && !table_backup_set($inner),'both files removed');
    ok(table_backup_set($old),'other set retained');
    is(delete_table_backup($old,table_backup_digest(table_backup_set($old))),undef,'delete legacy flat file');
}
done_testing();
