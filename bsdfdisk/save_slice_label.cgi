#!/usr/local/bin/perl
# Save slice label (GPT label or glabel)

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
our $bsdfdisk_reads;
local $bsdfdisk_reads;
begin_disk_write();
&error_setup( $text{'slice_label_err'} );

# Validate input parameters to prevent command injection
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/ or disk_error($text{disk_edevice});
$in{'device'} !~ /\.\./                or disk_error($text{disk_edevice});
$in{'slice'}  =~ /^\d+$/               or disk_error($text{slice_egone});

# Get the disk and slice
my @disks = &list_disks_partitions();
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk || disk_error( $text{'disk_egone'} );
my ($slice) = grep { $_->{'number'} eq $in{'slice'} } @{ $disk->{'slices'} };
$slice || disk_error( $text{'slice_egone'} );

my $gpt = ($disk->{'scheme'} // '') eq 'GPT';
my $override_state;
if ($in{'override'}) {
    $gpt && ($in{'confirm_device'} // '') eq $slice->{'device'}
      or disk_error($text{'label_confirm_error'});
    my $provider = gpt_label_provider($disk, $slice) or disk_error($text{'slice_label_read'});
    $override_state = label_override_state($disk, $slice, $provider);
    $override_state && $override_state eq ($in{'override_state'} // '')
      or disk_error($text{'write_changed'});
    $slice->{'write_uuid'} = $provider->{'rawuuid'};
    $slice->{'write_label'} = $provider->{'label'};
}
else {
    my $guard = partition_write_error($disk, $slice);
    disk_error($guard) if $guard;
}
my $current = $gpt ? $slice->{'write_label'} : persistent_geom_label($slice->{'device'});
defined $current or disk_error($gpt ? $text{'slice_label_read'} : $text{'slice_label_noglabel'});
defined $in{'identity'} && $in{'identity'} eq partition_identity($slice)
  && defined $in{'original_label'} && $in{'original_label'} eq $current
  or disk_error($text{'write_changed'});
my $label = $in{'label'} // '';
my $err;
if ($label ne $current) {
    disk_error($text{label_confirm_error}) unless ($in{confirm_device} // '') eq $slice->{device};
    $err = set_partition_label(disk => $disk, slice => $slice,
        label => $label, original_label => $current, override_state => $override_state);
}
end_disk_write();
disk_error($err) if ($err);

&webmin_log( "label", "slice", $slice->{'device'}, { 'label' => $label,
    ($override_state ? (override => 1, original_label => $current) : ()) } )
  if $label ne $current;
my $url_device = &urlize( $in{'device'} );
my $url_slice  = &urlize( $in{'slice'} );
&redirect("edit_slice.cgi?device=$url_device&slice=$url_slice");
