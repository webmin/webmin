#!/usr/local/bin/perl
# Change the type of a slice

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
begin_disk_write();
&error_setup( $text{'slice_err'} );

# Get the disk and slice
my @disks = &list_disks_partitions();
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/
  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'device'} !~ /\.\./  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'slice'}  =~ /^\d+$/ or disk_error( $text{'slice_egone'} );
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk || disk_error( $text{'disk_egone'} );
my ($slice) = grep { $_->{'number'} eq $in{'slice'} } @{ $disk->{'slices'} };
$slice || disk_error( $text{'slice_egone'} );

# Apply changes
my $oldslice = {%$slice};
$in{'type'} =~ /^[a-zA-Z0-9._-]+$/
  or disk_error( $text{'nslice_etype'} || 'Invalid slice type' );
$slice->{'type'}   = $in{'type'};
if (defined $in{'active'} && ($disk->{'scheme'} || '') eq 'MBR') {
    $in{'active'} =~ /\A[01]\z/ or disk_error($text{'nslice_etype'});
    $slice->{'active'} = $in{'active'};
}

my $err = &modify_slice( $disk, $oldslice, $slice );
end_disk_write();
disk_error($err) if ($err);

&webmin_log( "modify", "slice", $slice->{'device'}, $slice );
my $url_device = &urlize( $in{'device'} );
&redirect("edit_disk.cgi?device=$url_device");
