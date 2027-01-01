use strict;
use warnings;
use Test::More;
use FindBin;
BEGIN { $INC{'WebminCore.pm'}=1 }
our (%in,%text,$module_config_directory);
$module_config_directory='/mock';
open my $lang,'<',"$FindBin::Bin/../lang/en" or die $!;
while (<$lang>) { $text{$1}=$2 if /^(\w+)=(.*)/ }
my (%hidden,%tools,@calls,$locked,$log,$fail,$back,$tool);
my %acl=(partitions=>1,install_tools=>1);
my ($admin,$ro)=(1,0);
my $plan='<dep>';
my $part={device=>'/dev/da11p12',type=>'ms-basic-data',number=>12,size=>1048576};
my $disk={device=>'/dev/da11',scheme=>'GPT',slices=>[$part]};
my $pkg='/usr/local/sbin/pkg';
%tools=($pkg=>1,gpart=>1,newfs_msdos=>1);
sub init_config {}
sub foreign_require {}
sub get_module_acl { %acl }
sub webmin_user_is_admin { $admin }
sub is_readonly_mode { $ro }
sub ReadParse {}
sub error_setup {}
sub error { die "$_[0]\n" }
sub text { my ($k,@args)=@_; my $s=$text{$k}; $s =~ s/\$(\d+)/$args[$1-1]/g; $s }
sub html_escape { my $s=shift; $s =~ s/</&lt;/g; $s }
sub urlize { $_[0] }
sub has_command { $tools{$_[0]} }
sub ui_print_header {}
sub ui_print_unbuffered_header {}
sub ui_print_footer { $back=$_[0] }
sub ui_form_start { "<form action='$_[0]'>" }
sub ui_form_end { $_[0] ? "<button>$_[0][0][1]</button></form>" : '</form>' }
sub ui_hidden { $hidden{$_[0]}=$_[1]; '' }
sub ui_checkbox { $_[2] }
sub ui_select { join ',',map { "$_->[0]($_->[2])" } @{$_[2]} }
sub ui_alert_box { $_[0] }
sub webmin_log { $log="$_[0] $_[2]" }
sub additional_log {}
sub lock_file { $locked=1 }
sub unlock_file { $locked=0 }
sub backquote_command {
    my $cmd=shift;
    push @calls,$cmd;
    $?=0;
    if ($cmd =~ m{^\Q$pkg\E install -U -n }) {
        my ($name)=$cmd =~ / -n (\S+)/;
        $?=$fail eq 'fatal' ? 512 : $fail eq 'zero' ? 0 : 256;
        return "pkg: No packages available\n" if $fail eq 'plan';
        return "The following 2 package(s) will be affected (of 0 checked):\n\n".
            "New packages to be INSTALLED:\n\t$name: 1.47.4_1 [FreeBSD-ports]\n\t$plan\n\n".
            "Number of packages to be installed: 2\n";
    }
    die "Unexpected command: $cmd" unless $locked && $cmd =~ m{^\Q$pkg\E install -U -y };
    $?=256 if $fail eq 'install';
    $tools{$tool}=1 unless $fail;
    return '<result>';
}
require "$FindBin::Bin/../bsdfdisk-lib.pl";
local $INC{'./bsdfdisk-lib.pl'}=1;
no warnings qw(once redefine);
local *main::list_disks_partitions=sub { ($disk) };
local *main::filesystem_signature=sub { '' };
sub request {
    my ($method,%params)=@_;
    local $ENV{REQUEST_METHOD}=$method;
    local %in=(device=>'/dev/da11',slice=>12,%params);
    %hidden=@calls=();
    $locked=0;
    $log=$back='';
    local *STDOUT;
    my $out='';
    open STDOUT,'>',\$out or die $!;
    do "$FindBin::Bin/../install_tool.cgi";
    return $@ || $out;
}
$fail='';
my $html=data_format_button($part,'',$disk);
like($html,qr/FAT12\(\),FAT16\(disabled\),FAT32\(disabled\),exFAT\(disabled\),NTFS\(disabled\)/,
    '1 MiB shows all MS choices but only FAT12 enabled');
like($html,qr/exFAT, NTFS.*4 MiB.*mkexfatfs.*mkntfs/s,'show both size and tool constraints');
like($html,qr{</form>.*install_tool.cgi.*exfat-utils.*</form>.*install_tool.cgi.*fusefs-ntfs}s,
    'separate installation forms outside format form');
ok(!@calls,'no package queries on display');
for my $case (['exfat-utils','mkfs.exfat'],['fusefs-ntfs','mkntfs'],['e2fsprogs-core','mke2fs']) {
    my $name=$case->[0];
    $tool=$case->[1];
    $part->{type}=$tool eq 'mke2fs' ? 'linux-data' : 'ms-basic-data';
    $html=data_format_button($part,'',$disk);
    is(scalar(()=$html=~/Review installation of \Q$name\E/g),1,"one offer for $name");
    like(request('POST',package=>$name),qr/&lt;dep>.*Install \Q$name\E/s,'escaped preview');
    my $probe="$pkg install -U -n $name </dev/null 2>&1";
    is_deeply(\@calls,[$probe],'only dry run before approval');
    my %apply=(%hidden,ack=>1);
    like(request('POST',%apply),qr/formatter from \Q$name\E is available.*&lt;result>/s,'verified tool');
    is_deeply(\@calls,[$probe,"$pkg install -U -y $name </dev/null 2>&1"],'recheck then one installation');
    is($log,"pkg_install $name",'audit success');
    is($back,'edit_slice.cgi?device=/dev/da11&slice=12','return to original slice');
    ok(!$locked,'unlocked');
    unlike(data_format_button($part,'',$disk),qr/\Q$name\E/,'offer removed');
    request('POST',%apply);
    ok(!@calls,'already installed');
}
delete $tools{mke2fs};
{
    local $tools{'/usr/local/sbin/mke2fs'}=1;
    is(formatter_command('mke2fs'),'/usr/local/sbin/mke2fs','tool outside Webmin PATH');
    unlike(data_format_button($part,'',$disk),qr/install_tool\.cgi/,'no unnecessary installation');
}
request('POST',package=>'e2fsprogs-core');
my %apply=(%hidden,ack=>1);
for my $case ([package=>'e2fsprogs-core; echo'],[package=>'fusefs-ntfs'],[package=>''],
              [device=>'/dev/da99'],[slice=>13],[part=>'a'],[stage=>'force'],[ack=>0]) {
    request('POST',%apply,@$case);
    ok(!@calls,"rejected @$case");
}
request('GET',%apply);
ok(!@calls,'POST only');
for my $v (\$acl{install_tools},\$acl{partitions},\$admin,\$tools{gpart},\$tools{$pkg},\$ro) {
    $$v=!$$v;
    request('POST',%apply);
    ok(!@calls,'no installation if permission or prerequisite is missing');
    $$v=!$$v;
}
$plan='New packages: different';
like(request('POST',%apply),qr/plan has changed/,'changed plan');
ok(@calls==1 && !$locked,'changed plan never installed');
$fail='plan';
like(request('POST',package=>'e2fsprogs-core'),qr/pkg update/,'catalogue failure visible');
ok(!exists $hidden{snapshot},'failed plan cannot be approved');
$fail='fatal';
like(request('POST',package=>'e2fsprogs-core'),qr/pkg update/,'fatal exit rejected even with plan');
$fail='zero';
like(request('POST',package=>'e2fsprogs-core'),qr/Install e2fsprogs-core/,'successful dry run');
for my $failure ('install','unverified') {
    $fail=$failure;
    like(request('POST',package=>'e2fsprogs-core'),qr/Install e2fsprogs-core/,'fresh preview');
    my $out=request('POST',%hidden,ack=>1);
    is($log,'pkg_failed e2fsprogs-core',"audit $fail") or diag $out;
    like($out,$fail eq 'install' ? qr/installation of .* failed/i : qr/was not found/,'specific failure reason');
    unlike($out,qr/is available/,'no false success');
}
done_testing();
