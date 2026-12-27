use strict;
use warnings;
use Test::More;
use FindBin;
BEGIN { $INC{'WebminCore.pm'}=1 }
our (%text,%in);
open my $lang,'<',"$FindBin::Bin/../lang/en" or die $!;
while (<$lang>) { $text{$1}=$2 if /^(\w+)=(.*)/ }
close $lang;
sub init_config {}
sub foreign_require { die 'unexpected module' unless $_[0] =~ /^(fdisk|mount)$/ }
sub has_command { $_[0] =~ /^(zpool|glabel|zfs)$/ }
sub quote_path { $_[0] }
sub html_escape { my $s=shift; $s =~ s/</&lt;/g; $s }
sub quote_escape { $_[0] }
sub urlize { my $s=shift; $s =~ s{/}{%2F}g; $s }
sub text { my $s=$text{$_[0]}; $s =~ s/\$1/$_[1]/; $s }
sub ui_alert_box { $_[0] }
sub error { die "$_[0]\n" }
my $path='label/ES5';
my $extra='';
my $datasets="ESTANK\tfilesystem\nESTANK/a\tfilesystem\nESTANK/a/b\tfilesystem\nESTANK/a/disk\tvolume\n";
my $queries=0;
sub backquote_command {
    my ($cmd)=@_;
    $?=0;
    if ($cmd eq 'zfs list -H -r -t filesystem,volume -o name,type ESTANK 2>/dev/null') {
        $queries++;
        return $datasets;
    }
    return "gpt/ES5BOOT N/A da3p1\n label/ES5boot N/A da3p1\n  label/ES5 N/A da3p2\ngpt/ES1 N/A da0p2\n$extra"
        if $cmd eq 'glabel status -s 2>/dev/null';
    die $cmd unless $cmd eq 'zpool status 2>/dev/null';
    return <<STATUS;
  pool: ESTANK
 state: ONLINE
  scan: scrub paused since Fri <test>
        3.50% done, no estimated completion time
config:

        NAME STATE READ WRITE CKSUM
        ESTANK ONLINE 0 0 0
          raidz2-0 ONLINE 0 0 0
            $path ONLINE 0 0 2
            gpt/ES1 ONLINE 0 0 0
            gpt/ES2 ONLINE 0 0 0

errors: No known data errors
STATUS
}
require "$FindBin::Bin/../bsdfdisk-lib.pl";
no warnings qw(once redefine);
my $ui="$FindBin::Bin/../ui-lib.pl";
if (-f $ui) { require $ui }
else {
    *main::ui_card=sub { join '',map { $_ // '' } @{$_[0]}{qw(title_html body footer)} };
    *main::ui_stats=sub {
        join '',map { '<span class="ui_fg_'.($_->{state}//'').'">'.html_escape($_->{value}).'</span>'.$_->{label} } @{$_[0]}
    };
}
local *main::ui_page_assets=sub { '' };
my $device='/dev/da3p2';
for my $alias ('label/ES5','/dev/label/ES5','da3p2','/dev/da3p2') {
    $path=$alias;
    my (undef,$devices)=build_zfs_devices_cache();
    my $member=$devices->{$device};
    is($member->{pool},'ESTANK',"identify $alias");
    is($member->{vdev_count},3,'full group');
    is($devices->{'/dev/da0p2'}{pool},'ESTANK','GPT still works');
    ok(!$devices->{'/dev/da3p1'},'no match for ES5BOOT');
    is(get_all_zfs_info($devices)->{$device},'ESTANK (data)','protect partition');
    is(get_zfs_device_info({device=>$device})->{pool},'ESTANK','dataset list uses exact resolved device');
    my $html=zfs_member_summary('/dev/da3',$device,$member);
    is(scalar(()=$html=~m{<th scope="row">}g),8,'eight distinct label and value rows');
    like($html,qr{Filesystems</th><td>2</td>.*Volumes \(zvols\)</th><td>1</td>}s,
        'count nested filesystems and volumes separately, excluding the pool root');
    is(scalar(()=$html=~m{<table>}g),2,'status and error counts grouped separately');
    like($html,qr{raidz2-0.*Checksum errors.*ui_fg_danger[^>]*>2.*Paused.*&lt;test>.*value="3.50"}s,'state, counters, paused scan and escaped text');
    unlike($html,qr/zfsmanager/,'standalone Webmin');
    like($html,qr{label/ES5 .*da3p2 .*da3<},'provider chain') if $alias =~ /label/;
}
{
    local $main::bsdfdisk_reads={};
    my $before=$queries;
    $datasets="ESTANK\tfilesystem\n";
    is_deeply([zfs_dataset_counts('ESTANK')],[0,0],'empty pool has no child datasets');
    is_deeply([zfs_dataset_counts('ESTANK')],[0,0],'same pool on another device');
    is($queries,$before+1,'one read per pool per page');
}
for my $invalid ('', "ESTANK/a\tfilesystem\n", "ESTANK\tfilesystem\nother/a\tvolume\n",
                 "ESTANK\tfilesystem\nESTANK/a\tunexpected\n") {
    $datasets=$invalid;
    is_deeply([zfs_dataset_counts('ESTANK')],[],'incomplete or inconsistent list gives unknown counts');
}
{
    local *main::backquote_command=sub { $?=256; return "ESTANK\tfilesystem\n" };
    my $html=zfs_member_summary('/dev/da3',$device,{pool=>'ESTANK',health=>'ONLINE'});
    like($html,qr{ONLINE.*Filesystems</th><td>Unknown.*Volumes \(zvols\)</th><td>Unknown}s,
        'failed listing preserves pool status without misleading zero counts');
}
$path='label/ES5';
$extra="label/ES5 N/A da9p2\n";
my (undef,$devices)=build_zfs_devices_cache();
for my $dev ($device,'/dev/da9p2') {
    is(get_all_zfs_info($devices)->{$dev},$text{zfs_ambiguous},'both candidates protected');
    ok(!get_zfs_device_info({device=>$dev}),'ambiguous device cannot authorize dataset management');
    ok(!label_override_state({}, {device=>$dev},{mode=>'r1w1e1'},$devices),'cannot override ambiguity');
}
my $plan={};
ok(!zfs_growth_info($device,123,'uuid',$plan),'no growth on ambiguous label');
is($plan->{resize_error},$text{zfs_ambiguous},'specific diagnostic');
{
    local *main::foreign_available=sub { 0 };
    is(zfs_detail_name('ESTANK'),'ESTANK','no access means plain text');
    local *main::foreign_available=sub { $_[0] eq 'zfsmanager' };
    require File::Temp;
    my $dir=File::Temp->newdir();
    local *main::module_root_directory=sub { "$dir" };
    is(zfs_detail_name('ESTANK'),'ESTANK','no target page means no link');
    open my $page,'>',"$dir/status.cgi" or die $!;
    close $page;
    like(zfs_detail_name('ESTANK'),qr{status\.cgi\?pool=ESTANK},'optional pool link');
    like(zfs_detail_name('ESTANK/one',1),qr{status\.cgi\?zfs=ESTANK%2Fone},'optional dataset link');
}
like(smart_summary("SMART Health Status: OK\nCurrent Drive Temperature: 33 C"),qr{ui_fg_success[^>]*>OK.*33 }s,'SCSI');
like(smart_summary("SMART overall-health self-assessment test result: FAILED!\nTemperature: 42 Celsius"),qr{ui_fg_danger[^>]*>FAILED.*42 }s,'NVMe');
like(smart_summary("194 Temperature_Celsius 0x0022 100 100 000 Old_age Always - 36 (Min/Max 12/43)"),qr{Unknown.*36 }s,'ATA raw field');
unlike(smart_summary('SMART Health Status: OK',1),qr{>OK<},'no reassurance on unsupported device');
{
    local *main::get_module_acl=sub { (partitions=>0,datasets=>1,destroy_table=>1) };
    ok(disk_access('datasets'),'dataset-only admin');
    ok(!disk_access('destroy_table'),'destroy needs partition access');
    local $ENV{REQUEST_METHOD}='POST';
    eval { begin_disk_write() };
    like($@,qr/\Q$text{disk_denied}\E/,'block write before lock');
    local *main::is_readonly_mode=sub { 1 };
    ok(!disk_access('datasets'),'global read-only overrides local grant');
}
require "$FindBin::Bin/../acl_security.pl";
%in=(datasets=>1,partitions=>0,destroy_table=>'other');
my %acl;
acl_security_save(\%acl,\%in);
is_deeply(\%acl,{datasets=>1,partitions=>0,destroy_table=>0,install_tools=>0},'save explicit grants only');
done_testing();
