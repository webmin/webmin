#!/usr/local/bin/perl
# Show a form for creating a new slice

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
our $bsdfdisk_reads;
local $bsdfdisk_reads = {};

# Get the disk
my @disks = &list_disks_partitions();
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/
  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'device'} !~ /\.\./ or disk_error( $text{'disk_edevice'} || 'Invalid device' );
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk || disk_error( $text{'disk_egone'} );

my $url_device = &urlize( $in{'device'} );

&ui_print_header( html_escape($disk->{'desc'}), $text{'nslice_title'}, "", "intro");

my $scheme = $disk->{'scheme'} || '';
my $is_gpt = $scheme eq 'GPT';
print mbr_slot_notice($disk);
my $new = new_slice_defaults($disk, $in{'start'}, $in{'end'});
if ($new->{'error'}) {
    print disk_result(0,$new->{'error'});
    &ui_print_footer( "edit_disk.cgi?device=$url_device", $text{'disk_return'} );
    exit;
}

my ($n, $start, $end) = @$new{qw(number start end)};
$start = aligned_start($start,$end,$disk->{'sectorsize'},0)
    if is_using_gpart() && !defined $in{'start'};
print &ui_form_start( "create_slice.cgi", "post" );
print &ui_hidden( "device", $in{'device'} );
print &ui_hidden( "scheme", $scheme );
print &ui_table_start( $text{'nslice_header'}, undef, 2 );

# Slice number (first free)
my $num_field =
  $is_gpt
  ? "<input type='text' name='number' value='"
  . &html_escape($n)
  . "' size='6' readonly> <span style='color:#666;font-style:italic'>"
  . $text{'nslice_autonext'}
  . "</span>"
  : &ui_textbox( "number", $n, 6 );
print &ui_table_row( $text{'nslice_number'}, $num_field );

my $disk_blocks = $disk->{'end_exclusive'} || $disk->{'blocks'};
print &ui_table_row( $text{'nslice_diskblocks'}, $disk_blocks );

print &ui_table_row( $text{'nslice_start'},
    &ui_textbox( "start", $start, 10 ) );
print &ui_table_row( $text{'nslice_end'}, &ui_textbox( "end", $end, 10 ) );
print creation_size_row($disk->{'sectorsize'}, is_using_gpart() ? 'size_hint' : 'fdisk_size_hint');

# Slice type
if ( is_using_gpart() ) {
    my $default_stype = ( $scheme =~ /GPT/i ) ? 'freebsd-zfs' : 'freebsd';
    print &ui_table_row( $text{'nslice_type'},
        &ui_select( "type", $default_stype, [ list_partition_types($scheme) ] )
        . '<br><small>'.html_escape($is_gpt ? $text{nslice_gpt_hint} : $text{nslice_mbr_hint}).'</small>'
    );
}
else {
    print &ui_table_row(
        $text{'nslice_type'},
        &ui_select(
            "type", 'a5',
            [
                sort { $a->[1] cmp $b->[1] }
                map  { [ $_, &fdisk::tag_name($_) ] } fdisk_slice_tags()
            ]
        )
    );
}

# Also create partition? (only for MBR slices with BSD disklabel support)
if ( !$is_gpt ) {
    print &ui_table_row( $text{'nslice_bsd_init'}, &ui_yesno_radio( "makepart", 1 ) );
}

print &ui_table_end();
print &ui_form_end( [ [ undef, $text{'save'} ] ] );

# Existing slices summary
print &ui_hr();
print &ui_subheading( $text{'nslice_existing_slices_label'} );
print &ui_columns_start(
    [
        $text{'disk_no'},  $text{'disk_type'}, $text{'disk_start'},
        $text{'disk_end'}, $text{'disk_size'}
    ],
    $text{'nslice_existing_header'}
);
foreach
  my $s ( sort { $a->{'number'} <=> $b->{'number'} } @{ $disk->{'slices'} } )
{
    my $stype = is_using_gpart() ? get_type_description($s->{type})
                                 : fdisk::tag_name($s->{type}) || $s->{type};
    my $szb   = $s->{'size'};
    my $sz    = defined $szb ? safe_nice_size($szb) : '-';
    print &ui_columns_row(
        [
            $s->{'number'},     &html_escape($stype),
            $s->{'startblock'}, $s->{'startblock'} + $s->{'blocks'} - 1,
            $sz,
        ]
    );
}
print &ui_columns_end();

# Existing partitions summary
my @parts_rows;
foreach
  my $s ( sort { $a->{'number'} <=> $b->{'number'} } @{ $disk->{'slices'} } )
{
    next unless @{ $s->{'parts'} || [] };
    foreach my $p ( @{ $s->{'parts'} } ) {
        my $ptype = get_type_description( $p->{'type'} ) || $p->{'type'};
        my $pb    = $p->{'size'};
        my $psz   = defined $pb ? safe_nice_size($pb) : '-';
        push @parts_rows,
          [
            $s->{'number'},                          uc( $p->{'letter'} ),
            &html_escape($ptype),                    $p->{'startblock'},
            $p->{'startblock'} + $p->{'blocks'} - 1, $psz
          ];
    }
}
if (@parts_rows) {
    print &ui_subheading( $text{'nslice_existing_parts_label'} );
    print &ui_columns_start(
        [
            'Slice',              $text{'slice_letter'}, $text{'slice_type'},
            $text{'slice_start'}, $text{'slice_end'},    $text{'slice_size'}
        ],
        $text{'nslice_existing_parts'}
    );
    foreach my $row (@parts_rows) { print &ui_columns_row($row); }
    print &ui_columns_end();
}

&ui_print_footer( "edit_disk.cgi?device=$url_device", $text{'disk_return'} );
