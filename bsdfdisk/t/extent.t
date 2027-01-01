use strict;
use warnings;
use Test::More;
use FindBin;

# Run without a Webmin session or disk access.
BEGIN { $INC{'WebminCore.pm'} = 1 }
sub init_config {}
sub foreign_require {}
sub quote_escape { $_[0] }
sub html_escape { $_[0] }
require "$FindBin::Bin/../bsdfdisk-lib.pl";
my $ui = -f "$FindBin::Bin/../ui-lib.pl"
    ? "$FindBin::Bin/../ui-lib.pl" : "$FindBin::Bin/../../ui-lib.pl";
no warnings qw(once redefine);
my $segments;
if ( -f $ui ) {
    require $ui;
}
else {
    # A standalone module checkout has no Webmin renderer.
    *main::ui_progress = sub { $segments = $_[1]->{'segments'}; return '' };
}
local *main::ui_page_assets = sub { "" };

my $disk = 468862128;
for my $case (
    [ 'EFI',      40, 532480, $disk, 'efi', '#2772bb', 0, 1 ],
    [ 'gap',      532520, 2008, $disk, 'free', '#258251', 0.1, 1 ],
    [ 'swap',     534528, 4194304, $disk, 'swap', '#e3ac2a', 0.1, 1 ],
    [ 'ZFS',      4728832, 464132096, $disk, 'zfs', '#7950ae', 1, 99 ],
    [ 'last gap', 468860928, 1160, $disk, 'free', '#258251', 99, 1 ],
    [ 'whole',    0, 100, 100, 'ufs', '#b74240', 0, 100 ],
    [ 'extended', 25, 50, 100, 'other', '#247c8b', 25, 50 ],
    [ 'last block', 999, 1, 1000, 'free', '#258251', 99, 1 ],
) {
    my ( $name, $start, $size, $total, $kind, $color, $left, $width ) = @$case;
    my $state = $kind eq 'free' ? 'success' : 'info';
    undef $segments;
    my $html = disk_extent( $start, $size, $total, $kind );
    like( $html, qr/class=['"]bsdfdisk_extent['"]/, "$name scoped styling" );
    like( $html, qr/--bsd-extent-color:$color'/, "$name marker uses layout color" );
    if ($segments) {
        is_deeply( $segments->[0], { pct => $left, empty => 1 }, "$name offset" );
        is_deeply( $segments->[1], { pct => $width, state => $state }, "$name marker" );
        next;
    }
    my @widths = $html =~ /width:\s*([\d.]+)%/g;
    is_deeply( \@widths, [ $left, $width ], "$name position and width" );
    like( $html, qr/\bui_bg_$state\b/, "$name Webmin fallback" );
}
is( disk_extent( 0, 0, 100, 'ufs' ), '', 'empty range' );
is( disk_extent( 0, 1, 0, 'ufs' ), '', 'unknown total' );
is( disk_extent( 100, 1, 100, 'ufs' ), '', 'outside disk' );
like(disk_extent_style(),qr/\.bsdfdisk_extent \.ui_progress_bar:last-child\s*\{[^}]*background:\s*var\(--bsd-extent-color\)/,
     'only the marker gets a color, never the offset');
is(disk_region_kind({type=>'4.2BSD'}),'ufs','legacy UFS partition');
is(disk_region_kind({type=>'partition'}, {type=>'freebsd-swap'}),'swap','use the slice type if the entry has no type');
is(disk_region_kind({part_type=>'freebsd-zfs', detected_fs=>''}),'other','unformatted GPT ZFS');
is(disk_region_kind({part_type=>'freebsd-ufs', detected_fs=>undef}),'other','failed probe');
{
    local $main::theme_forbid_nice_size = 0;
    local *main::nice_size = sub {
        return "$_[0] bytes" if $main::theme_forbid_nice_size;
        return qq{<span data-filesize-bytes="$_[0]">$_[0] bytes</span>};
    };
    local *main::html_escape = sub { my $s=shift; $s =~ s/</&lt;/g; $s =~ s/"/&quot;/g; $s };
    local %main::text = map { $_=>$_ } qw(map_title map_hint map_hint_enlarged map_hint_proportional map_proportional map_efi map_free map_reserved
        map_swap map_zfs part_start part_end gap_at_alignment gap_at_end);
    my $obj = {blocks=>100,sectorsize=>4096,slices=>[{number=>1,type=>'efi'}]};
    {
        local *main::text = sub { "Largest gap $_[1]" };
        local $main::text{disk_unallocated} = 'Unallocated';
        my $cell = disk_space_cell({%$obj,scheme=>'GPT',free=>[[10,25],[75,85]]});
        like($cell,qr/Largest gap 61440 bytes.*102400 bytes.*25\.0%/s,'largest and total unallocated space');
        like(disk_overview_style(),qr/\.bsd-space \.ui_progress_bar \{background:#258251/,'same green as the map');
        if (-f $ui) {
            like($cell,qr/<div\b(?=[^>]*ui_progress_bar ui_bg_success)[^>]*width:25%/,'Webmin draws the unallocated fraction');
        }
    }
    my $entries = [{start=>10,size=>80,type=>'free'},
                   {start=>1,size=>9,index=>1,label=>'<efi>',type=>'partition'}];
    my $map = disk_map($obj,$entries,'ada0',[[10,90]]);
    unlike($map,qr/checkbox|bsd-map-zoom/,'no separate enlargement checkbox');
    like($map,qr/<button type="button"[^>]*aria-pressed="false"[^>]*>.*map_title.*map_proportional.*<\/button>/s,
        'one non-submitting button with both layout names');
    like($map,qr/\.bsd-track>\* \{flex-basis:var\(--bsd-share\)/,'enlarged on initial display');
    like($map,qr/\[aria-pressed="true"\]~\.bsd-track>\* \{flex-basis:0\}/,'proportional when pressed');
    like($map,qr/<small class="bsd-hint"[^>]*>\s*<span class="bsd-enlarged">map_hint_enlarged<\/span>\s*<span class="bsd-proportional">map_hint_proportional<\/span>\s*map_hint<\/small>/,'scale hints next to button share the free-space warning');
    like($map,qr/\[aria-pressed="false"\]~\.bsd-hint \.bsd-proportional,\s*.*\[aria-pressed="true"\]~\.bsd-hint \.bsd-enlarged,[^{]+\{display:none\}/,'hide opposite hint on each scale');
    like($map,qr/map_reserved.*slice=1.*start=10&amp;end=89.*map_reserved/s,'physical order and reserved edges');
    like($map,qr/36864 bytes/,'sector-aware map');
    unlike($map,qr/<efi>/,'label escaped');
    unlike($map,qr/data-filesize-bytes/,'no theme HTML in legend or tooltips');
    is($main::theme_forbid_nice_size,0,'theme restored outside map');
    is(disk_map({%$obj,corrupt=>1},$entries,'ada0'),'','no interactive map for corrupt table');

    my $ada = {blocks=>$disk,sectorsize=>512,end_exclusive=>468862088};
    my @ranges = (
        {start=>40, size=>532480, type=>'partition', index=>1, part_type=>'efi'},
        {start=>532520, size=>2008, type=>'free'},
        {start=>534528, size=>4194304, type=>'partition', index=>2, part_type=>'freebsd-swap'},
        {start=>4728832, size=>464132096, type=>'partition', index=>3, part_type=>'freebsd-zfs'},
        {start=>468860928, size=>1160, type=>'free'},
    );
    $map = disk_map($ada,\@ranges,'ada0',[[532520,534528],[468860928,468862088]]);
    my @colors = $map =~ /flex-grow:\d+;background:(#[a-f0-9]{6})/g;
    is_deeply(\@colors,['#a5abb4','#2772bb','#258251','#e3ac2a','#7950ae','#258251','#a5abb4'],
        'fixed reserved edges, EFI, gaps, swap and ZFS');
    is_deeply([$map =~ /<i style="background:(#[a-f0-9]{6})"/g],\@colors,'legend matches the layout');
    my @weights = $map =~ /flex-grow:(\d+)/g;
    is_deeply(\@weights,[40,532480,2008,4194304,464132096,1160,40],
        'preserve both reserved ends, both gaps and all partition sizes');
    like($map,qr/--bsd-share:calc\(42% \/ 7\)/,'share one width budget across all seven regions');
    unlike($map,qr/width:400%|overflow-x:auto|min-width:max-content/,'no oversized track or scrollbar');
    like($map,qr/start=468860928&amp;end=468862087/,'last link retains the real range');
    is(disk_gap_note($ada,532520,2008),'gap_at_alignment','gap ends at a 1 MiB boundary');
    is(disk_gap_note($ada,468860928,1160),'gap_at_end','tail ends before GPT metadata');
    is(disk_gap_note($ada,532520,2007),'','no alignment claim for a shorter gap');
    is(disk_gap_note({sectorsize=>4096},200,56),'gap_at_alignment','4K logical sectors');
    is(disk_gap_note($ada,2048,2048),'','no alignment hint for a full MiB');
    {
        local *main::nice_size = sub { '<span data-filesize-bytes="593920">580 KiB</span>' };
        local *main::html_strip = sub { my $s = shift; $s =~ s/<[^>]*>//g; return $s };
        my $wrapped = disk_map($ada,\@ranges,'ada0');
        like($wrapped, qr/580 KiB/, 'text retained if theme ignores plain text flag');
        unlike($wrapped,qr/data-filesize-bytes|&lt;span/,'size markup never displayed');
    }
}
done_testing();
