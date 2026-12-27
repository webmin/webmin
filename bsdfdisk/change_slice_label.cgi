#!/usr/local/bin/perl
# Change the label of a slice (GPT label or glabel)

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();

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
my $current_label;
my $override_state;
if ($gpt) {
    my $provider = gpt_label_provider($disk, $slice) or disk_error($text{'slice_label_read'});
    $current_label = $provider->{'label'};
    $slice->{'write_uuid'} = $provider->{'rawuuid'};
    if ($in{'override'}) {
        $override_state = label_override_state($disk, $slice, $provider)
          or disk_error($text{'write_changed'});
    }
}
else {
    ($disk->{'scheme'} // '') eq 'MBR' && !$slice->{'scheme'} && !@{ $slice->{'parts'} }
      or disk_error($text{'slice_label_noglabel'});
    $current_label = persistent_geom_label($slice->{'device'});
    defined $current_label or disk_error($text{'slice_label_noglabel'});
}

# Keep the actual label for display and the stale-form check on save.
my $suggest_name = $gpt && !length($current_label);
my $new_label = $suggest_name ? disk_name($slice->{'device'}) : $current_label;

&ui_print_header( html_escape($slice->{'desc'}), $text{'slice_label_title'}, "", "intro");

if ($override_state) {
    print ui_alert_box($text{'label_override_risk'}, 'warning');
}
print table_backup_offer($disk);
print &ui_form_start( "save_slice_label.cgi", "post" );
print &ui_hidden( "device", $in{'device'} );
print &ui_hidden( "slice",  $in{'slice'} );
print &ui_hidden( "identity", partition_identity($slice) );
print &ui_hidden( "original_label", $current_label );
print &ui_table_start( $gpt ? $text{gpt_label} : $text{geom_label}, undef, 2 );
print &ui_table_row( $text{'part_device'},
    "<tt>" . html_escape( $slice->{'device'} ) . "</tt>" );
print &ui_table_row( $text{'slice_label_current'},
    length($current_label) ? "<tt>" . html_escape($current_label) . "</tt>" : "-" );
print &ui_table_row( $text{'slice_label_new'},
    label_input($disk->{scheme}, $new_label, !$suggest_name) );
if ($override_state) {
    print ui_hidden('override', 1), ui_hidden('override_state', $override_state);
}
print ui_table_row(text('label_type_device', html_escape($slice->{'device'})),
    ui_textbox('confirm_device', '', 24, 0, undef, 'required autocomplete="off"'));
print &ui_table_end();
my $hint = $suggest_name ? $text{'slice_label_suggestion'}
         : $gpt ? $text{'slice_label_hint'} : $text{'slice_label_geom_hint'};
print '<p>', $hint, "</p>\n";
print danger_controls(ui_form_end([[undef,$override_state ? $text{label_apply} : $text{label_change}]]));

my $url_device = &urlize( $in{'device'} );
my $url_slice  = &urlize( $in{'slice'} );
&ui_print_footer( "edit_slice.cgi?device=$url_device&slice=$url_slice",
    $text{'slice_return'} );
