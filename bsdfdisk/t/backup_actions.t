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
my ($access,$locked,%hidden,@log);
$access=1;
sub init_config {}
sub foreign_require {}
sub has_command { $_[0] eq 'gpart' }
sub ReadParse {}
sub get_module_acl { (partitions=>$access) }
sub error { die "$_[0]\n" }
sub text { my ($k,@args)=@_; my $s=$text{$k}; $s =~ s/\$(\d+)/$args[$1-1]/g; $s }
sub html_escape { $_[0] }
sub urlize { $_[0] }
sub ui_print_header {}
sub ui_print_footer { die "END PAGE\n" }
sub ui_alert_box { $_[0] }
sub ui_table_start { '' }
sub ui_table_end { '' }
sub ui_table_row { $_[1] }
sub ui_form_start { "<form method='$_[1]'>" }
sub ui_form_end { ($_[0] ? $_[0][0][1] : '').'</form>' }
sub ui_select { "<select name='$_[0]'>".join('',map { "<option value='$_->[0]'>$_->[1]</option>" } @{$_[2]}).'</select>' }
sub ui_submit { "<input type='submit' name='".($_[1] // '')."' value='$_[0]'>" }
sub ui_hidden { $hidden{$_[0]}=$_[1]; '' }
sub ui_checkbox { $_[2] }
sub lock_file { $locked=1 }
sub unlock_file { $locked=0 }
sub webmin_log { push @log, $_[2] }
sub backquote_command { die 'unexpected disk command' }
require "$FindBin::Bin/../bsdfdisk-lib.pl";
local $INC{'./bsdfdisk-lib.pl'}=1;
my $dir=table_backup_dir();
mkdir $dir or die $!;
sub save_file {
    my ($name,$content)=@_;
    my ($stamp)=$name =~ m{^([^/]+)/};
    mkdir "$dir/$stamp" or die $! if $stamp && !-d "$dir/$stamp";
    open my $fh,'>:raw',"$dir/$name" or die $!;
    print {$fh} $content // "GPT 128\n";
    close $fh or die $!;
    return $name;
}
sub page {
    local $ENV{REQUEST_METHOD}=shift;
    local %in=@_;
    %hidden=();
    local *STDOUT;
    my $out='';
    open STDOUT,'>',\$out or die $!;
    do "$FindBin::Bin/../backups.cgi";
    return $@ eq "END PAGE\n" ? $out : $@;
}
my $new=save_file('20261223231306-86281-1/da11.gpart');
my $anchor=save_file('20261223153012-80459-1/da11.gpart');
my $tie=save_file('20261223153012-10459-1/da11.gpart');
my $first=save_file('20261223100000-80000-1/da11.gpart');
my $child=save_file('20261223100000-80000-1/da11p2.gpart',"BSD 8\n");
my $geom=save_file('20261223100000-80000-1/.geometry',"512 10000\n");
my $legacy=save_file('20251223101010-101-1-da11.fdisk');
my $other=save_file('20251223101010-102-1/da110.gpart');
my $single=save_file('20261223151814-56734-1/da11.gpart');
my $form=page('GET',file=>$new);
like($form,qr{<form method='get'><select name='file'>.*name='review_one'.*name='review_older'.*</form>}s,
    'both reviews submit the current selection');
like($form,qr{\Q$new\E'>da11.gpart  \|  2026-12-23 23:13:06 UTC},'readable time and original file value');
my $review=page('GET',remove=>'review',file=>$single,xnavigation=>1);
like($review,qr{\Q$single\E.*<form method='post'>}s,'Authentic GET review renders a POST confirmation');
my %one=(%hidden,ack=>1);
is($one{file},$single,'review uses the requested file');
like(page('GET',%one),qr/\Q$text{write_post}\E/,'GET cannot confirm');
like(page('POST',%one,ack=>0),qr/\Q$text{backup_ack_required}\E/,'ack required');
like(page('POST',%one,file=>$other),qr/\Q$text{backup_changed}\E/,'cannot change target');
like(page('POST',%one,scope=>'older'),qr/\Q$text{backup_changed}\E/,'cannot expand scope');
$access=0;
unlike(page('GET'),qr/review_one|review_older/,'read-only user sees no actions');
like(page('GET',file=>$single,review_one=>1),qr/\Q$text{disk_denied}\E/,'review ACL');
like(page('POST',%one),qr/\Q$text{disk_denied}\E/,'apply ACL');
$access=1;
ok(-f "$dir/$single" && !@log,'rejected actions leave the filesystem alone');
like(page('POST',%one),qr/\Q$text{backup_deleted}\E/,'single delete succeeds');
ok(!-e "$dir/$single" && -f "$dir/$other",'only selected set deleted');
like(page('GET',review_one=>1,file=>'../da11.gpart'),qr/\Q$text{backup_changed}\E/,'reject traversal');
my $list=page('GET',review_older=>1,file=>$anchor,other=>$new);
like($list,qr/\Q$first\E/,'shows older main file');
like($list,qr/\Q$child\E/,'shows nested member');
like($list,qr/\Q$legacy\E/,'includes earlier flat summary');
unlike($list,qr/\Q$other\E|\Q$tie\E|\Q$new\E/,'no prefix match, same-second save or newer set');
my %bulk=(%hidden,ack=>1);
is($bulk{scope},'older','review binds scope');
save_file($child,"BSD 8\n1 freebsd-ufs 0 120\n");
like(page('POST',%bulk),qr/\Q$text{backup_changed}\E/,'changed child stops the whole batch');
ok(-e "$dir/$legacy" && -e "$dir/$first",'no deletion before full validation');
page('GET',review_older=>1,file=>$anchor);
%bulk=(%hidden,ack=>1);
my $extra=save_file('20261223102500-1-1/da11.gpart');
like(page('POST',%bulk),qr/\Q$text{backup_changed}\E/,'new candidate requires fresh review');
page('GET',review_older=>1,file=>$anchor);
like(page('POST',%hidden,ack=>1),qr/Deleted 3 older backup sets for \/dev\/da11/,'count complete sets');
is_deeply([sort { $a cmp $b } table_backup_names()],[sort ($anchor,$tie,$new,$other)],'retain selected, same second, newer and unrelated');
ok(!-e "$dir/$geom" && !$locked,'metadata removed and lock released');
is_deeply(\@log,[$single,$legacy,$first,$extra],'one log per deleted set');
like(page('POST',%bulk),qr/\Q$text{backup_changed}\E/,'stale form cannot run');
like(page('GET',file=>$anchor,review_older=>1),qr/No earlier backups/,'no earlier sets');
ok(!exists $hidden{snapshot},'no confirmation for an empty batch');
my $nested=save_file('20261226100000-9-1/da11p2.gpart');
save_file('20261226100000-9-1/da11.gpart');
my $otherpart=save_file('20261225100000-8-1/da11p20.gpart');
my $previous=save_file('20261225100000-7-1/da11p2.gpart');
my $parent=save_file('20261225100000-7-1/da11.gpart');
my $parts=page('GET',file=>$nested,review_older=>1);
like($parts,qr/\Q$previous\E/,'match nested provider');
like($parts,qr/\Q$parent\E/,'clearly list parent in the same set');
unlike($parts,qr/\Q$otherpart\E|\Q$anchor\E/,'preserve sibling and unrelated parent sets');
save_file('20261225100000-7-1/da12.gpart');
like(page('POST',%hidden,ack=>1),qr/\Q$text{backup_changed}\E/,'refuse foreign disk in set');
ok(-e "$dir/$previous" && -e "$dir/$parent",'keep mixed sets intact');
done_testing();
