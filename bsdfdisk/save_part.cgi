#!/usr/local/bin/perl
# Change the type of a partition

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
begin_disk_write();
&error_setup( $text{'part_err'} );

# Get the disk and slice
my @disks = &list_disks_partitions();
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/
  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'device'} !~ /\.\./  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'slice'}  =~ /^\d+$/ or disk_error( $text{'slice_egone'} );
$in{'part'}   =~ /^[a-z]$/ or disk_error( $text{'part_egone'} );
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk || disk_error( $text{'disk_egone'} );
my ($slice) = grep { $_->{'number'} eq $in{'slice'} } @{ $disk->{'slices'} };
$slice || disk_error( $text{'slice_egone'} );
my ($part) = grep { $_->{'letter'} eq $in{'part'} } @{ $slice->{'parts'} };
$part || disk_error( $text{'part_egone'} );

# Check if in use
my @st  = &fdisk::device_status( $part->{'device'} );
if ( @st && $st[2] ) {
    disk_error( text( 'part_esave', $st[0] ) );
}

# Make the change
$in{'type'} =~ /^[a-zA-Z0-9._-]+$/
  or disk_error( $text{'part_etype'} || 'Invalid partition type' );
my $original = { %$part };
$part->{'type'} = $in{'type'};
my $err = &save_partition( $disk, $slice, $part, $original );
end_disk_write();
disk_error($err) if ($err);

&webmin_log( "modify", "part", $part->{'device'}, $part );
my $url_device = &urlize( $in{'device'} );
my $url_slice  = &urlize( $in{'slice'} );
&redirect("edit_slice.cgi?device=$url_device&slice=$url_slice");
