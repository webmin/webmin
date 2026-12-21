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
    [ 'EFI',      40, 532480, $disk, 'danger', 0, 1 ],
    [ 'gap',      532520, 2008, $disk, 'success', 0.1, 1 ],
    [ 'swap',     534528, 4194304, $disk, 'danger', 0.1, 1 ],
    [ 'ZFS',      4728832, 464132096, $disk, 'danger', 1, 99 ],
    [ 'last gap', 468860928, 1160, $disk, 'success', 99, 1 ],
    [ 'whole',    0, 100, 100, 'danger', 0, 100 ],
    [ 'extended', 25, 50, 100, 'info', 25, 50 ],
    [ 'last block', 999, 1, 1000, 'success', 99, 1 ],
) {
    my ( $name, $start, $size, $total, $state, $left, $width ) = @$case;
    undef $segments;
    my $html = disk_extent( $start, $size, $total, $state );
    like( $html, qr/class=['"]bsdfdisk_extent['"]/, "$name scoped styling" );
    if ($segments) {
        is_deeply( $segments->[0], { pct => $left, empty => 1 }, "$name offset" );
        is_deeply( $segments->[1], { pct => $width, state => $state }, "$name marker" );
        next;
    }
    my @widths = $html =~ /width:\s*([\d.]+)%/g;
    is_deeply( \@widths, [ $left, $width ], "$name position and width" );
    like( $html, qr/\bui_bg_$state\b/, "$name color" );
}
is( disk_extent( 0, 0, 100, 'danger' ), '', 'empty range' );
is( disk_extent( 0, 1, 0, 'danger' ), '', 'unknown total' );
is( disk_extent( 100, 1, 100, 'danger' ), '', 'outside disk' );
done_testing();
