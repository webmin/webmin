#!/usr/local/bin/perl
use strict;
use warnings;

# Load required libraries
require "./bsdfdisk-lib.pl";
our ( %in, %text, $module_name );
read_disk_inputs();
our $bsdfdisk_reads;
local $bsdfdisk_reads = {};

# Cache input parameters to avoid repeated hash lookups
my $device      = $in{'device'};
my $slice_num   = $in{'slice'};
my $part_letter = $in{'part'};
my $url_device  = &urlize($device);
my $url_slice   = &urlize($slice_num);
my $url_part    = &urlize($part_letter);

# Get the disk and slice using first() to stop at the first matching element
my @disks = list_disks_partitions();
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/ or disk_error( $text{'disk_edevice'} );
$in{'device'} !~ /\.\./                or disk_error( $text{'disk_edevice'} );
$in{'slice'}  =~ /^\d+$/               or disk_error( $text{'slice_egone'} );
$in{'part'}   =~ /^[a-z]$/             or disk_error( $text{'part_egone'} );
my $disk;
foreach my $d (@disks) {
    if ( $d->{'device'} eq $device ) {
        $disk = $d;
        last;
    }
}
$disk or disk_error( $text{'disk_egone'} );
my $slice;
foreach my $s ( @{ $disk->{'slices'} } ) {
    if ( $s->{'number'} eq $slice_num ) {
        $slice = $s;
        last;
    }
}
$slice or disk_error( $text{'slice_egone'} );
my $part;
foreach my $p ( @{ $slice->{'parts'} } ) {
    if ( $p->{'letter'} eq $part_letter ) { $part = $p; last; }
}
$part or disk_error( $text{'part_egone'} );
ui_print_header( html_escape($part->{'desc'}), $text{'part_title'}, "", "intro");

# Check if this is a boot partition
my $is_boot = is_boot_partition($part, $disk->{'mounts'});
if ($is_boot) {
    print ui_alert_box( $text{'part_bootdesc'}, 'info' );
}

# Show current details
my $zfs_info = get_all_zfs_info();
my @st       = fdisk::device_status( $part->{'device'} );

# calculate $use from either ZFS info or from a status link
my $device_path = $part->{'device'};
my $use         = $zfs_info->{$device_path} ? html_escape($zfs_info->{$device_path}) : disk_status_link(@st);
my $canedit     = ( disk_access('partitions') && !@st && !$zfs_info->{$device_path} && !$is_boot
  && !$part->{'used'} && !$disk->{'corrupt'} && !$slice->{'corrupt'} );

# Prepare hidden fields once
my $hiddens =
    ui_hidden( "device", $device ) . "\n"
  . ui_hidden( "slice", $slice_num ) . "\n"
  . ui_hidden( "part",  $part_letter ) . "\n";
if ($canedit) {
    print ui_form_start( "save_part.cgi", "post" ), $hiddens;
}
print ui_table_start( $text{'part_header'}, undef, 2 );
print ui_table_row( $text{'part_device'},
    "<tt>" . html_escape( $part->{'device'} ) . "</tt>" );
my $part_bytes = $part->{'size'};
print ui_table_row( $text{'part_size'},
    $part_bytes ? safe_nice_size($part_bytes) : '-' );
print ui_table_row( $text{'part_start'}, $part->{'startblock'} );
print ui_table_row( $text{'part_end'},
    $part->{'startblock'} + $part->{'blocks'} - 1 );
print adjacent_space_rows( $disk, $slice, $part );
my $disk_geom = $disk->{'geom'} || get_detailed_disk_info( $disk->{'device'} );
my $stripesize =
  ( $disk_geom && $disk_geom->{'stripesize'} )
  ? $disk_geom->{'stripesize'}
  : '-';
print ui_table_row( $text{'disk_stripesize'}, html_escape($stripesize) );

if ($canedit) {

    # BSD disklabel partitions only support FreeBSD types
    print ui_table_row(
        $text{'part_type'},
        ui_select(
            "type", $part->{'type'}, [ list_partition_types('BSD') ],
            1,      0,               1
        )
    );
}
else {
    print ui_table_row( $text{'part_type'}, html_escape(get_format_type($part)) );
}
my $use_text = (
    ( !@st && !$zfs_info->{ $part->{'device'} } ) ? $text{'part_nouse'}
    : (
        ( $st[2] || $zfs_info->{ $part->{'device'} } )
        ? text( 'part_inuse',  $use )
        : text( 'part_foruse', $use )
    )
);
print ui_table_row( $text{'part_use'}, $use_text );

# Add a row for the partition role
print ui_table_row( $text{'part_role'},
    get_partition_role($part, $zfs_info, $disk->{'mounts'}) );
print ui_table_end();
if ($canedit) {
    print ui_form_end( [ [ undef, $text{'save'} ] ] );
}

# Existing partitions on this slice
if ( @{ $slice->{'parts'} || [] } ) {
    print ui_hr();
    print ui_columns_start(
        [
            $text{'slice_letter'}, $text{'slice_type'}, $text{'slice_start'},
            $text{'slice_end'},    $text{'slice_size'}, $text{'slice_use'},
            $text{'slice_role'}
        ],
        $text{'epart_existing'}
    );
    foreach my $p ( sort { $a->{'startblock'} <=> $b->{'startblock'} }
        @{ $slice->{'parts'} } )
    {
        my $ptype = get_type_description( $p->{'type'} ) || $p->{'type'};
        my @stp   = fdisk::device_status( $p->{'device'} );
        my $usep =
             $zfs_info->{ $p->{'device'} }
          || $stp[0]
          || $text{'part_nouse'};
        my $rolep = get_partition_role($p, $zfs_info, $disk->{'mounts'});
        my $pb2   = $p->{'size'};
        print ui_columns_row(
            [
                uc( $p->{'letter'} ),
                &html_escape($ptype),
                $p->{'startblock'},
                $p->{'startblock'} + $p->{'blocks'} - 1,
                ( $pb2 ? safe_nice_size($pb2) : '-' ),
                html_escape($usep),
                &html_escape($rolep)
            ]
        );
    }
    print ui_columns_end();
}

my $mount_return = "edit_part.cgi?device=$url_device&slice=$url_slice&part=$url_part";
my $managed = !$zfs_info->{$device_path} && show_ufs_management(
    $disk, $slice, $part, $canedit, $hiddens, \@st, $mount_return);

# Show newfs and mount buttons if editing is allowed
if ($canedit) {
    print ui_hr();
    if ( growth_target($disk, $slice, $part) && (filesystem_signature($part->{device}) // '') eq 'ufs' ) {
        print disk_action( 'resize.cgi', $text{'grow_title'},
            $text{'grow_desc'}, $hiddens );
    }
    show_filesystem_buttons( $hiddens, \@st, $part, $mount_return, $disk, $managed );
    print danger_controls(disk_action( "delete_part.cgi", $text{'part_delete'},
        $text{'part_deletedesc'}, $hiddens ));
}
else {
    print $is_boot
      ? "<b>$text{'part_bootcannotedit'}</b><p>\n"
      : "<b>$text{'part_cannotedit'}</b><p>\n";
}

# SMART button (physical device)
if ( &has_command("smartctl") ) {
    print ui_hr();
    print disk_action( "smart.cgi", $text{'disk_smart'},
        $text{'disk_smartdesc'}, ui_hidden( "device", $disk->{'device'} ) );
}
ui_print_footer( "edit_slice.cgi?device=$url_device&slice=$url_slice",
    $text{'slice_return'} );
