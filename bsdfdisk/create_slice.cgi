#!/usr/local/bin/perl
use strict;
use warnings;
no warnings 'redefine';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
begin_disk_write();
error_setup( $text{'nslice_err'} );

$in{'device'} =~ /\A[a-zA-Z0-9_\/.-]+\z/ && $in{'device'} !~ /\.\./
  or disk_error( $text{'disk_edevice'} );
my @disks = list_disks_partitions();
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk or disk_error( $text{'disk_egone'} );
# A stale form must not initialize a disk whose table has disappeared.
if ( !$disk->{'scheme'} || $disk->{'corrupt'} ||
     ( defined $in{'scheme'} && $in{'scheme'} ne $disk->{'scheme'} ) ) {
    disk_error( $text{'nslice_etable'} );
}

my $number = _safe_uint( $in{'number'} );
$number or disk_error( $text{'nslice_enumber'} );
my $slice = { number => $number };

# Start and end blocks
$in{'start'} =~ /\A[0-9]+\z/ or disk_error( $text{'nslice_estart'} );
$in{'end'} = creation_end(\%in,$disk->{'sectorsize'},slice_free_ranges($disk));
$in{'end'}   =~ /^\d+$/ or disk_error( $text{'nslice_eend'} );
( $in{'start'} < $in{'end'} ) or disk_error( $text{'nslice_erange'} );

$slice->{'startblock'} = $in{'start'};
$slice->{'blocks'}     = $in{'end'} - $in{'start'} + 1;

# Slice type
$in{'type'} =~ /^[a-zA-Z0-9_-]+$/ or disk_error( $text{'nslice_etype'} );
length( $in{'type'} ) <= 20       or disk_error( $text{'nslice_etype'} );
$slice->{'type'} = $in{'type'};

# Do the creation
ui_print_header( html_escape($disk->{'desc'}), $text{'nslice_title'}, "", "intro");
print text( 'nslice_creating', $number, &html_escape( $disk->{'desc'} ) ),
  "<p>\n";
my $err = create_slice( $disk, $slice );
if ($err) {
    print disk_result(0,text('nslice_failed',$err));
}
else {
    print disk_result(1,text('nslice_done'));

    webmin_log( "create", "slice", $slice->{'device'}, $slice );
}
if ( !$err && $in{'makepart'} && can_initialize_slice( $disk, $slice ) ) {

    # Also create a partition (initialize slice label)
    my $part_err = initialize_slice( $disk, $slice );
    if ($part_err) {
        print disk_result(0,text('nslice_pfailed',$part_err));
    }
    else {
        print disk_result(1,text('nslice_pdone'));
    }
}
end_disk_write();
my $url_device = &urlize( $in{'device'} );
ui_print_footer( "edit_disk.cgi?device=$url_device", $text{'disk_return'} );
