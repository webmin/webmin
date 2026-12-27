use strict;
use warnings;
use Test::More;
use FindBin;
BEGIN { $INC{'WebminCore.pm'}=1 }
our (%in,%text);
sub init_config {}
sub foreign_require {}
sub get_module_acl { (partitions=>1) }
sub ReadParse {}
sub error { die $_[0] }
sub has_command { $_[0] =~ /^(gpart|glabel|zpool|fstyp)$/ }
sub quote_path { $_[0] }
sub urlize { $_[0] }
sub nice_size { "$_[0] bytes" }
sub html_escape {
    my $s=shift // '';
    $s =~ s/</&lt;/g;
    $s =~ s/>/&gt;/g;
    return $s;
}
sub text {
    my ($key,@args)=@_;
    my $s=$text{$key} // $key;
    $s =~ s/\$(\d+)/$args[$1-1]/g;
    return $s;
}
my (@headers,@rows,@calls);
sub ui_columns_start { @headers = @{$_[0]}; '' }
sub ui_alert_box { $_[0] }
sub ui_columns_row { push @rows,$_[0]; '' }
sub ui_progress { defined $_[0] ? sprintf('bar %.1f',$_[0]) : '' }
sub mount::list_mounted { (['/boot/efi','/dev/gpt/efi0','msdosfs']) }
require "$FindBin::Bin/../bsdfdisk-lib.pl";
local $INC{'./bsdfdisk-lib.pl'}=1;
no warnings qw(once redefine);
{
    no strict 'refs';
    for (qw(ui_print_header ui_print_footer help_search_link ui_hr ui_table_hr
        ui_table_start ui_table_row ui_table_end ui_form_start ui_form_end ui_columns_end
        ui_select ui_buttons_start ui_buttons_end ui_buttons_row ui_links_row
        ui_subheading ui_hidden ui_textbox)) {
        *{$_}=sub { '' };
    }
}
sub language {
    open my $fh,'<',"$FindBin::Bin/../lang/$_[0]" or die $!;
    %text=();
    while (<$fh>) { $text{$1}=$2 if /^(\w+)=(.*)/ }
}
language('en');

# The 22-partition USB example, including non-sequential physical order,
# old UFS signatures on p1 and p4, and a label that looks like a type.
my @types=('',( ('freebsd-zfs') x 5 ),qw(freebsd-swap efi bios-boot freebsd-boot
    bios-boot freebsd-vinum ms-basic-data ms-reserved ms-recovery linux-data
    linux-swap linux-lvm linux-raid apple-boot apple-hfs apple-raid apple-label));
my $header="=> 40 121077680 da11 GPT (58G)\n";
my ($table,$labels,$list)=($header,$header,"Geom name: da11\nscheme: GPT\nentries: 128\nProviders:\n");
my $start=40;
my %sizes=(1=>10099160,3=>20001536,4=>30000000,5=>4194304,2=>30976984);
for my $i (1,3..22,2) {
    if ($i==2) {
        my $gap="    $start ".(90100736-$start)." - free - (12G)\n";
        $table.=$gap;
        $labels.=$gap;
        $start=90100736;
    }
    my $blocks=$sizes{$i} || 2048;
    my $label=$i==11 ? 'swap' : $i==19 ? 'label/ES5' : "da11p$i";
    $table.="    $start $blocks $i $types[$i] (1M)\n";
    $labels.="    $start $blocks $i $label (1M)\n";
    $list.="$i. Name: da11p$i\n   index: $i\n   label: $label\n";
    $list.="   type: $types[$i]\n" unless $i==13;
    $start+=$blocks;
}
local *main::_disk_devices=sub { qw(da11 da2) };
local *main::_disk_geometry=sub { $_[0] eq '/dev/da2' ? (4096,4096000,'Test <SSD>')
                                                       : (512,61991813120,'Kingston') };
my $read_geom = \&get_detailed_disk_info;
local *main::get_detailed_disk_info=sub { +{} };
sub backquote_command {
    my ($cmd)=@_;
    push @calls,$cmd;
    $?=0;
    return "/dev/da11p6 1024 0 1024 0%\n" if $cmd =~ /^swapinfo /;
    return "gpt/efi0 N/A da11p7\nlabel/ES5 N/A da11p3\n" if $cmd =~ /^glabel /;
    return "  pool: hopp\n state: ONLINE\nconfig:\n NAME STATE READ WRITE CKSUM\n hopp ONLINE 0 0 0\n   label/ES5 ONLINE 0 0 0\nerrors: No known data errors\n"
        if $cmd eq 'zpool status 2>/dev/null';
    return $table."=> 10 980 da2 GPT (4M)\n  10 100 - free - (400K)\n  110 480 1 freebsd-ufs (2M)\n  590 400 - free - (2M)\n"
        if $cmd eq 'gpart show 2>/dev/null';
    return $labels if $cmd =~ /^gpart show -l da11/;
    return $list if $cmd =~ /^gpart list da11/;
    return "ufs\n" if $cmd =~ m{^fstyp -u /dev/da11p[14] };
    return "ext2fs\n" if $cmd =~ m{^fstyp -u /dev/da11p15 };
    return "exfat\n" if $cmd =~ m{^fstyp -u /dev/da11p12 };
    if ($cmd =~ m{^fstyp -u (/dev/da11p[25]) }) {
        $?=256;
        return "fstyp: $1: filesystem not recognized\n";
    }
    die "Unexpected command $cmd";
}
sub page {
    my ($name)=@_;
    local %in=(device=>'/dev/da11');
    @calls=@headers=@rows=();
    local *STDOUT;
    my $html='';
    open STDOUT,'>',\$html or die $!;
    do "$FindBin::Bin/../$name.cgi";
    die $@ if $@;
    return $html;
}
page('index');
is_deeply(\@headers,[map { $text{$_} } qw(index_dname index_dmodel index_dsize disk_sectorsize
    index_scheme index_dparts disk_unallocated disk_use)],'overview columns');
like($rows[0][0],qr/>da2</,'natural order');
is($rows[0][1],'Test &lt;SSD&gt;','model escaped');
like($rows[0][6],qr/1638400 bytes.*2048000 bytes.*50\.0%.*bar 50\.0/,'two 4K gaps, largest gap and total');
is($rows[1][5],22,'outer slices only');
like($rows[1][7],qr/ZFS hopp.*ONLINE.*Swap.*\/boot\/efi/,'pool, active swap and alias mount');
is(scalar(grep /^zpool status /,@calls),1,'one pool snapshot');
is(scalar(grep /^glabel /,@calls),1,'one GEOM snapshot');
ok(!grep(/smartctl|fstyp|zdb|gpart list|fdisk /,@calls),'no per-partition queries on overview');
my $full={blocks=>100,sectorsize=>512,free=>[],scheme=>'GPT'};
like(disk_space_cell($full),qr/bar 0\.0/,'known full disk');
for (qw(corrupt estimated_sector estimated_size)) {
    is(disk_space_cell({%$full,$_=>1}),'-',"no false percentage for $_");
}
is(disk_space_cell({blocks=>100,no_table=>1}),'-','missing table does not mean available space');
is(disk_space_cell({%$full,free=>[[1,8],[6,11]]}),'-','reject overlapping ranges');
{
    local *main::has_command=sub { $_[0] eq 'fdisk' };
    local *main::backquote_command=sub {
        $?=0;
        return '' if $_[0] =~ /^swapinfo /;
        die $_[0] unless $_[0] =~ /^fdisk -s /;
        return "Part Start Size Type Flags\n 1: 1 499 0x07 0x00\n";
    };
    page('index');
    is($rows[0][4],'MBR','legacy overview uses fdisk');
    like($rows[0][6],qr/bar 50\.0/,'legacy range excludes MBR');
}
for my $lang (qw(en hu)) {
    language($lang);
    my %menu=map { @$_ } list_partition_types('GPT');
    page('slice_form');
    my %created=map { $_->[0]=>$_->[1] } @rows;
    my $edit=page('edit_disk');
    my ($type,$fs,$use) = map { my $key=$_; (grep { $headers[$_] eq $text{$key} } 0..$#headers)[0] }
        qw(disk_type fs_detected disk_use);
    is(scalar @rows,23,'22 partitions and a gap');
    ok(!grep(@$_ != @headers,@rows),'column alignment including free space');
    my %by=map { $_->[2]=>$_ } @rows;
    for my $i (1..22) {
        my $expected = $menu{$types[$i]};
        is($created{$i},$expected,"$lang Create Slice #$i");
        is($by{"da11p$i"}[$type],$expected,"$lang Edit Disk #$i $types[$i]");
    }
    like($by{da11p1}[$fs],qr/UFS \(GPT: ZFS\)/,'old signature visible');
    is($by{da11p5}[$fs],$text{fs_not_recognized},'unformatted ZFS');
    is($by{da11p3}[$fs],'ZFS','active ZFS');
    is($by{da11p12}[$fs],'exFAT','Microsoft data with exFAT');
    is($by{da11p15}[$fs],'EXT2/3/4','Linux data with EXT family');
    is($by{da11p11}[$use],$text{part_nouse},'label swap is not proof of use');
    is($by{da11p16}[$use],$text{part_nouse},'inactive swap');
    is($by{da11p19}[$use],$text{part_nouse},'label alone never implies ZFS membership');
    is($by{da11p7}[$use],'/boot/efi','actual mount');
    like($edit,qr/\Q$menu{'apple-boot'}\E/,'legend names Apple boot');
    unlike($edit,qr{/dev/da11p20 da11p20},'no repeated device in legend');
}
is(get_type_description('!21686148-6449-6E6F-744E-656564454649'),get_type_description('bios-boot'),'raw BIOS GUID');
is(get_type_description('426f6f74-0000-11aa-aa11-00306543ecac'),get_type_description('apple-boot'),'raw Apple Boot GUID');
is(get_type_description('new-type'),'new-type','preserve unfamiliar types');
for my $scheme (qw(GPT MBR)) {
    for my $item (list_partition_types($scheme)) {
        my ($type) = classify_partition_row(entry_part_type=>$item->[0]);
        is($type,$item->[1],"all $scheme types match the menu including $item->[0]");
    }
}
{
    language('en');
    local *main::ui_table_row = sub { "$_[0] = $_[1]\n" };
    local *main::has_command = sub { $_[0] eq 'diskinfo' };
    my $verbose = "\tYes\t# TRIM/UNMAP support\n";
    my $extra = '';
    local *main::backquote_command = sub {
        $? = 0;
        if ($_[0] eq 'geom disk list da11 2>/dev/null') {
            return "Geom name: da11\n  Mode: r0w0e0\n  Mediasize: 62000000000 (58G)\n  Sectorsize: 512\n".
                   "  ident: USB\n  lunid: ID\n  descr: Test <drive>\n  rotationrate: 0\n$extra";
        }
        die $_[0] unless $_[0] eq 'diskinfo -v da11 2>/dev/null';
        $? = 256 unless defined $verbose;
        return $verbose // "Yes # TRIM/UNMAP support\n";
    };
    my $g = $read_geom->('/dev/da11');
    my $rows = geom_detail_rows('/dev/da11',$g);
    like($rows,qr{Media Size = 58G.*Sector Size = 512 bytes.*Access Mode = .*Idle <code>r0w0e0</code>.*Media Type = Non-rotating.*Identifier = USB.*LUN ID = ID.*Description = Test &lt;drive&gt;.*TRIM / UNMAP = Supported}s,
        'balanced GEOM columns with non-rotating USB and escaped description');
    like(geom_access_mode('r12w1e2'),qr/Read 12, write 1, exclusive 2.*r12w1e2/,'access counters');
    my $access = geom_access_mode('r3w3e6');
    unlike($access,qr/<(?:details|summary)\b/,'avoid full-width theme section headers');
    like($access,qr/title="GEOM counts.*r3w3e6.*<button type="button".*popovertarget="bsd-access-help".*id="bsd-access-help" popover="auto">GEOM counts/s,
        'explain the open counts on hover and from the inline help button');
    like(geom_access_style(),qr/width: min\(34em, calc\(100vw - 2rem\)\)/,'bound the help width on narrow screens');
    like(geom_detail_rows('/dev/da11',{descr=>'Kingston DataTraveler 3.0'}),
        qr/Media Type = USB flash drive/,'identify DataTraveler even when rotation is unavailable');
    {
        local *main::has_command = sub { $_[0] eq 'camcontrol' };
        local *main::backquote_command = sub {
            die $_[0] unless $_[0] eq 'camcontrol devlist -v 2>/dev/null';
            $?=0;
            return "scbus4 on umass-sim1 bus 0:\n<Drive> at scbus4 target 0 lun 0 (pass1,da11)\n".
                "scbus5 on mps0 bus 0:\n<SAS> at scbus5 target 1 lun 0 (da1,pass3)\n";
        };
        like(geom_detail_rows('/dev/da11',{}),qr/Media Type = USB storage/,'USB bus alone does not prove flash');
        like(geom_detail_rows('/dev/da11',{rotationrate=>5400}),qr/USB storage \(5400 RPM\)/,'keep USB HDD speed');
        like(geom_detail_rows('/dev/da1',{}),qr/Media Type = Unknown/,'do not match a prefix or the wrong bus');
    }
    like(geom_access_mode('<other>'),qr/Unknown.*&lt;other&gt;/,'unexpected mode is escaped');
    $verbose = " No # TRIM/UNMAP support\n";
    like(geom_detail_rows('/dev/da11',{rotationrate=>7200}),qr/7200 RPM.*UNMAP = Unsupported/s,'rotating disk and explicit negative capability');
    $verbose = undef;
    like(geom_detail_rows('/dev/da11',{}),qr/Access Mode = Unknown.*Media Type = Unknown.*UNMAP = Unknown/s,'failed probe stays unknown');
    $extra = "  candelete: 0\n";
    like(geom_detail_rows('/dev/da11',$read_geom->('/dev/da11')),qr/UNMAP = Unsupported/,'GEOM false is preserved');
    $extra = "  candelete: true\n";
    like(geom_detail_rows('/dev/da11',$read_geom->('/dev/da11')),qr/UNMAP = Supported/,'GEOM true is preserved');
}
done_testing();
