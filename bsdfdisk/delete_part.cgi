#!/usr/local/bin/perl
# Delete a partition, after asking for confirmation

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
begin_disk_write() if $in{'confirm'};

# Get the disk and slice
my @disks = &list_disks_partitions();
# Validate inputs
($in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/ && $in{'device'} !~ /\.\./)
  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'slice'}  =~ /^\d+$/ or disk_error( $text{'slice_egone'} );
$in{'part'}   =~ /^[a-z]$/ or disk_error( $text{'part_egone'} );
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk || disk_error( $text{'disk_egone'} );
my $in_slice_num = int($in{'slice'});
my ($slice) = grep { int($_->{'number'}) == $in_slice_num } @{ $disk->{'slices'} };
$slice || disk_error( $text{'slice_egone'} );
my ($part) = grep { $_->{'letter'} eq $in{'part'} } @{ $slice->{'parts'} };
$part || disk_error( $text{'part_egone'} );
disk_error($text{delete_path_error}) if $in{confirm}
    && (!length($part->{device} // '') || ($in{confirm_device} // '') ne $part->{device});

my $guard = $in{'confirm'} ? undef : partition_write_error($disk, $slice, $part);
disk_error($guard) if $guard;
my $identity = partition_identity($slice, $part);
&ui_print_header( html_escape($part->{'desc'}), $text{'dpart_title'}, "", "intro");

if ( $in{'confirm'} ) {

    # Delete it
    print &text( 'dpart_deleting', &html_escape( $part->{'device'} ) ), "<p>\n";
    my $err = &delete_partition( $disk, $slice, $part, $in{'identity'} // '' );
    end_disk_write();
    if ($err) {
        print disk_result(0,text('dpart_failed',$err));
    }
    else {
        print disk_result(1,$text{dpart_done});
        &webmin_log( "delete", "part", $part->{'device'}, $part );
    }
}
else {
    # Ask first
    my $use = disk_status_link(fdisk::device_status($part->{device}));
    print ui_alert_box($text{'backup_destructive'}, 'warning'), table_backup_offer($disk);
    print danger_controls(ui_confirmation_form(
        "delete_part.cgi",
        &text(
            'dpart_rusure',
            "<tt>" . &html_escape( $part->{'device'} ) . "</tt>"
        ),
        [
            [ "device", $in{'device'} ],
            [ "slice",  $in{'slice'} ],
            [ "part",   $in{'part'} ], [ 'identity', $identity ]
        ],
        # Use partition-specific confirmation text key if available
        [ [ "confirm", $text{'dpart_confirm'} || $text{'dslice_confirm'} ] ],
        confirm_device_field($part->{device}),
        $use ? &text( 'dpart_warn', $use ) : undef
    ));
}

my $url_device = &urlize( $in{'device'} );
my $url_slice  = &urlize( $in{'slice'} );
&ui_print_footer( "edit_slice.cgi?device=$url_device&slice=$url_slice",
    $text{'slice_return'} );
