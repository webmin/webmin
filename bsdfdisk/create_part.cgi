#!/usr/local/bin/perl
# Actually create a new partition

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
begin_disk_write();
&error_setup( $text{'npart_err'} );

# Get the disk
my @disks = &list_disks_partitions();

# Validate input parameters
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/
  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'device'} !~ /\.\./  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'slice'}  =~ /^\d+$/ or disk_error( $text{'slice_egone'} );
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk || disk_error( $text{'disk_egone'} );
my ($slice) = grep { $_->{'number'} eq $in{'slice'} } @{ $disk->{'slices'} };
$slice || disk_error( $text{'slice_egone'} );

# Validate inputs, starting with slice number
my $part = {};
$in{'letter'} =~ /^[a-h]$/i || disk_error( $text{'npart_eletter'} );
$in{'letter'} = lc( $in{'letter'} );

# Partition 'c' is reserved in BSD disklabels (represents the whole slice)
$in{'letter'} ne 'c' || disk_error( $text{'npart_ereserved'} );
my ($clash) = grep { $_->{'letter'} eq $in{'letter'} } @{ $slice->{'parts'} };
$clash && disk_error( &text( 'npart_eclash', $in{'letter'} ) );
$part->{'letter'} = $in{'letter'};

# Start and end blocks
$in{'start'} =~ /\A[0-9]+\z/ || disk_error( $text{'nslice_estart'} );
$in{'end'} = creation_end(\%in,$disk->{'sectorsize'},partition_free_ranges($slice));
$in{'end'}   =~ /^\d+$/ || disk_error( $text{'nslice_eend'} );
$in{'start'} < $in{'end'} || disk_error( $text{'npart_erange'} );
$part->{'startblock'} = $in{'start'};
$part->{'blocks'}     = $in{'end'} - $in{'start'} + 1;

# Slice type
$in{'type'} =~ /^[a-zA-Z0-9._-]+$/
  or disk_error( $text{'npart_etype'} || 'Invalid partition type' );
$part->{'type'} = $in{'type'};

# Do the creation
&ui_print_header( html_escape($slice->{'desc'}), $text{'npart_title'}, "", "intro");

print &text( 'npart_creating', $in{'letter'},
    &html_escape( $slice->{'desc'} ) ), "<p>\n";

# Actually create the partition inside the slice (initialize BSD label if needed)
my $err = &create_partition( $disk, $slice, $part );
end_disk_write();
if ($err) {
    print disk_result(0,text('npart_failed',$err));
}
else {
    print disk_result(1,text('npart_done'));
    &webmin_log( "create", "part", $part->{'device'}, $part );
}

my $url_device = &urlize( $in{'device'} );
my $url_slice  = &urlize( $in{'slice'} );
&ui_print_footer( "edit_slice.cgi?device=$url_device&slice=$url_slice",
    $text{'slice_return'} );
