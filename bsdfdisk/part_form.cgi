#!/usr/local/bin/perl
# Show a form for creating a new partition

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
our $bsdfdisk_reads;
local $bsdfdisk_reads = {};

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

can_initialize_slice( $disk, $slice ) or disk_error( $text{'npart_escheme'} );
my $new = new_partition_defaults($disk, $slice, $in{'start'}, $in{'end'})
  or disk_error( $text{'npart_enospace'} );
my ($l, $start, $end) = @$new{qw(letter start end)};
$start = aligned_start($start,$end,$disk->{'sectorsize'},$slice->{'startblock'})
  unless defined $in{'start'};

&ui_print_header( html_escape($slice->{'desc'}), $text{'npart_title'}, "", "intro");

print &ui_form_start( "create_part.cgi", "post" );
print &ui_hidden( "device", $in{'device'} );
print &ui_hidden( "slice",  $in{'slice'} );
print &ui_table_start( $text{'npart_header'}, undef, 2 );

print &ui_table_row( $text{'npart_letter'},
        &ui_textbox( "letter", $l, 4 ) . " <i>("
      . $text{'npart_creserved'}
      . ")</i>" );

# Slice size in blocks
print &ui_table_row( $text{'npart_diskblocks'}, $slice->{'blocks'} );

print &ui_table_row( $text{'nslice_start'} . " " . $text{'npart_slicerel'},
    &ui_textbox( "start", $start, 10 ) );
print &ui_table_row( $text{'nslice_end'} . " " . $text{'npart_slicerel'},
    &ui_textbox( "end", $end, 10 ) );
print creation_size_row($disk->{'sectorsize'});

# Partition type
# For BSD-on-MBR inner label partitions, offer FreeBSD partition types
my $scheme        = 'BSD';
my $default_ptype = is_using_gpart() ? 'freebsd-ufs' : '4.2BSD';
print &ui_table_row( $text{'npart_type'},
    &ui_select( "type", $default_ptype, [ list_partition_types($scheme) ] ) );

print &ui_table_end();
print &ui_form_end( [ [ undef, $text{'save'} ] ] );

# Existing partitions summary
if ( @{ $slice->{'parts'} || [] } ) {
    my $zfs = get_all_zfs_info();
    print &ui_hr();
    print &ui_columns_start(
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
             $zfs->{ $p->{'device'} }
          || $stp[0]
          || $text{'part_nouse'};
        my $rolep = get_partition_role($p, $zfs, $disk->{'mounts'});
        my $pb    = $p->{'size'};
        print &ui_columns_row(
            [
                uc( $p->{'letter'} ),
                &html_escape($ptype),
                $p->{'startblock'},
                $p->{'startblock'} + $p->{'blocks'} - 1,
                ( $pb ? safe_nice_size($pb) : '-' ),
                &html_escape($usep),
                &html_escape($rolep)
            ]
        );
    }
    print &ui_columns_end();
}

my $url_device = &urlize( $in{'device'} );
my $url_slice  = &urlize( $in{'slice'} );
&ui_print_footer( "edit_slice.cgi?device=$url_device&slice=$url_slice",
    $text{'slice_return'} );
