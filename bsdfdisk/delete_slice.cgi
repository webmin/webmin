#!/usr/local/bin/perl
# Delete a slice, after asking for confirmation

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
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/
  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'device'} !~ /\.\./  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'slice'}  =~ /^\d+$/ or disk_error( $text{'slice_egone'} );
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk || disk_error( $text{'disk_egone'} );
my ($slice) = grep { $_->{'number'} eq $in{'slice'} } @{ $disk->{'slices'} };
$slice || disk_error( $text{'slice_egone'} );
my $clear = ($in{clear_bsd} // '') eq '1';
my $nested = is_using_gpart() && ($slice->{scheme} // '') eq 'BSD';
disk_error($text{table_changed}) if $clear && !$nested;
my $title = $clear ? $text{nested_clear} : $text{dslice_title};
disk_error($text{delete_path_error}) if $in{confirm}
    && (!length($slice->{device} // '') || ($in{confirm_device} // '') ne $slice->{device});

my $guard = $in{'confirm'} ? undef : partition_write_error($disk, $slice);
disk_error($guard) if $guard;
my $identity = ($clear ? 'BSD:' : '').partition_identity($slice);
&ui_print_header( html_escape($slice->{'desc'}), $title, "", "intro");

if ( $in{'confirm'} ) {

    # Delete it
    print ($clear ? html_escape($title) : text('dslice_deleting',html_escape($slice->{device})));
    print "<p>\n";
    my $review = $in{identity} // '';
    disk_error($text{table_changed}) if $clear && $review !~ s/^BSD://;
    my $err = &delete_slice( $disk, $slice, $review, $clear );
    end_disk_write();
    if ($err) {
        print disk_result(0,text('dslice_failed',$err));
    }
    else {
        print disk_result(1,$text{dslice_done});
        &webmin_log( $clear ? 'clear_bsd' : 'delete', "slice", $slice->{'device'}, $slice );
    }
}
else {
    # Ask first
    print ui_alert_box($text{'backup_destructive'}, 'warning'), table_backup_offer($disk);
    print '<p role="alert">',html_escape($text{nested_remove}),' ',
        html_escape(join(', ',map { $_->{device} } @{$slice->{parts}})),'</p>' if $nested;
    print '<p role="alert">',html_escape($text{pool_delete_warn}),'</p>'
        if $slice->{type} eq 'freebsd-zfs';
    my @warn;
    my @st = &fdisk::device_status( $slice->{'device'} );
    if (@st) {
        push( @warn, &fdisk::device_status_link(@st) );
    }
    foreach my $p ( @{ $slice->{'parts'} } ) {
        my @st = &fdisk::device_status( $p->{'device'} );
        if (@st) {
            push( @warn, &fdisk::device_status_link(@st) );
        }
    }
    print danger_controls(ui_confirmation_form(
        "delete_slice.cgi",
        $clear ? html_escape($text{nested_warn}) : &text(
            'dslice_rusure',
            "<tt>" . &html_escape( $slice->{'device'} ) . "</tt>"
        ),
        [ [ "device",  $in{'device'} ], [ "slice", $in{'slice'} ], [ 'identity', $identity ], ['clear_bsd',$clear ? 1 : 0] ],
        [ [ "confirm", $clear ? $title : $text{'dslice_confirm'} ] ],
        confirm_device_field($slice->{device}),
        @warn
        ? &text( 'dslice_warn', join( " ", @warn ) )
        : undef
    ));
}

my $url_device = &urlize( $in{'device'} );
if ($clear) {
    ui_print_footer("edit_slice.cgi?device=$url_device&slice=$in{slice}",$text{slice_return});
} else {
    ui_print_footer("edit_disk.cgi?device=$url_device",$text{disk_return});
}
