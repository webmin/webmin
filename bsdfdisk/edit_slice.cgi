#!/usr/local/bin/perl
use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
our $bsdfdisk_reads;
local $bsdfdisk_reads = {};
my $extwidth = 300;

# Get the disk and slice
my @disks = list_disks_partitions();

# Validate input parameters to prevent command injection
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/ or disk_error( $text{'disk_edevice'} );
$in{'device'} !~ /\.\./                or disk_error( $text{'disk_edevice'} );
$in{'slice'}  =~ /^\d+$/               or disk_error( $text{'slice_egone'} );
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks
  or disk_error( $text{'disk_egone'} );
my ($slice) = grep { $_->{'number'} eq $in{'slice'} } @{ $disk->{'slices'} }
  or disk_error( $text{'slice_egone'} );

my $url_device = &urlize( $in{'device'} );
my $url_slice  = &urlize( $in{'slice'} );
ui_print_header( html_escape($slice->{'desc'}), $text{'slice_title'}, "", "intro");

# Show slice details
my ( $zfs_pools, $zfs_devices ) = build_zfs_devices_cache();
my $zfs_info = get_all_zfs_info($zfs_devices);

# Cache slice device status
my @slice_status = fdisk::device_status( $slice->{'device'} );
my $slice_use =
    $zfs_info->{ $slice->{'device'} }
  ? html_escape($zfs_info->{ $slice->{'device'} })
  : disk_status_link(@slice_status);
my $may_partition = disk_access('partitions');
my $member = $zfs_devices->{$slice->{device}};
my $uncertain = $member && $member->{ambiguous};
my $canedit = $may_partition && !$slice_status[2] && !$zfs_info->{$slice->{'device'}}
  && !$slice->{'used'} && !$slice->{'corrupt'} && !$disk->{'corrupt'}
  && !grep { $_->{'used'} || $zfs_info->{$_->{'device'}} } @{ $slice->{'parts'} };

# Prepare hidden fields
my $hiddens = ui_hidden( "device", $in{'device'} ) . "\n"
  . ui_hidden( "slice", $in{'slice'} ) . "\n";

# Derive disk scheme for classifier
my $base_device = $disk->{'device'};
$base_device =~ s{^/dev/}{};
my $disk_structure = ( $disk->{'scheme'} || '' ) eq 'GPT'
  ? get_disk_structure($base_device) : { scheme => $disk->{'scheme'} };

# Device label (GPT label or glabel)
my $slice_label = get_device_label_name(
    disk           => $disk,
    slice          => $slice,
    disk_structure => $disk_structure
);

# Check if this is a boot slice
my $is_boot = is_boot_partition($slice, $disk->{'mounts'});
print ui_alert_box( $text{'slice_bootdesc'}, 'info' ) if $is_boot;
my $is_gpt = is_using_gpart() && ($disk_structure->{'scheme'} // '') eq 'GPT';
my $candidate = $is_gpt && $canedit ? zfs_pool_candidate($disk,$slice) : undef;
my $replace = $candidate && $candidate->{action} eq 'replace_exfat';
if ($candidate && $candidate->{action} eq 'import') {
    $slice_use = html_escape(text('pool_on_disk', $candidate->{name}));
}
# Explain the unavailable action next to the label. The save handler still
# checks the live device independently of these display-time checks.
my $label_reason;
my $label_provider = $is_gpt ? gpt_label_provider($disk, $slice) : undef;
if ($disk->{'corrupt'} || $slice->{'corrupt'}) {
    $label_reason = $text{'slice_label_table'};
}
elsif ($zfs_info->{$slice->{'device'}}) {
    my $pool = $zfs_devices->{$slice->{'device'}}{'pool'};
    $label_reason = $uncertain ? $text{zfs_ambiguous} : text('slice_label_pool', $pool);
}
elsif ($is_boot) {
    $label_reason = $text{'slice_label_boot'};
}
elsif (!$may_partition) {
    $label_reason = $text{disk_denied};
}
elsif (!$canedit) {
    $label_reason = $text{'slice_label_busy'};
}
elsif ($slice->{'scheme'} || @{ $slice->{'parts'} }) {
    $label_reason = $text{'slice_label_container'};
}
elsif ($is_gpt) {
    my $provider = $label_provider;
    if (!$provider || !defined $provider->{'mode'}) {
        $label_reason = $text{'slice_label_read'};
    }
    elsif ($provider->{'mode'} ne 'r0w0e0') {
        $label_reason = $text{'slice_label_busy'};
    }
}
elsif (($disk->{'scheme'} // '') eq 'MBR') {
    $label_reason = $text{'slice_label_noglabel'} unless length $slice_label;
}
else {
    $label_reason = $text{'slice_label_table'};
}
my $confirm_msg = $text{'confirm_overwrite'}
  || 'You will destroy/overwrite existing data structures. Continue?';
$confirm_msg = $text{'fs_type_hint'} if $is_gpt;
my $confirm_js = $confirm_msg;
$confirm_js =~ s/\\/\\\\/g;
$confirm_js =~ s/'/\\'/g;
$confirm_js =~ s/\r?\n/\\n/g;
print ui_form_start( "save_slice.cgi", "post", undef,
    "onsubmit=\"return confirm('$confirm_js')\"" );
print $hiddens;
print ui_table_start( $text{'slice_header'}, undef, 2 );
print ui_table_row( $text{'part_device'},
    "<tt>" . html_escape( $slice->{'device'} ) . "</tt>" );
my $label_html = length($slice_label) ? "<tt>" . html_escape($slice_label) . "</tt>" : "-";
my $can_override = $may_partition && !$uncertain && $label_reason && $label_provider
  && label_override_state($disk, $slice, $label_provider, $zfs_devices);
if ($can_override) {
    my $override = qq{<button type="button" class="btn btn-warning btn-sm"
        aria-controls="bsd-label-action" aria-expanded="false"
        onclick="var action=document.getElementById('bsd-label-action');
        action.hidden=!action.hidden;
        this.setAttribute('aria-expanded',!action.hidden);
        if(!action.hidden)action.scrollIntoView({block:'nearest'})">$text{'label_override'}</button>};
    $label_html .= action_line($override,'<span class="bsd-label-warning">'.html_escape($label_reason).'</span>');
}
elsif ($label_reason) {
    $label_html .= '<div class="bsd-label-warning">'.html_escape($label_reason).'</div>';
}
my $label_title = ($disk->{scheme} // '') eq 'GPT' ? $text{gpt_label}
                : ($disk->{scheme} // '') eq 'MBR' ? $text{geom_label} : $text{slice_label};
print ui_table_row( $label_title, $label_html );
my $slice_bytes = $slice->{'size'};
print ui_table_row( $text{'slice_ssize'},
    $slice_bytes ? safe_nice_size($slice_bytes) : '-' );
print ui_table_row( $text{'slice_sstart'}, $slice->{'startblock'} );
print ui_table_row( $text{'slice_send'},
    $slice->{'startblock'} + $slice->{'blocks'} - 1 );
print adjacent_space_rows( $disk, $disk, $slice );

# Slice type selector (GPT vs legacy)
if ( is_using_gpart() ) {
    my $scheme =
      ( $disk_structure && $disk_structure->{'scheme'} )
      ? $disk_structure->{'scheme'}
      : 'GPT';
    my @opts = list_partition_types($scheme);
    my $hint = '<br><small>'.html_escape($is_gpt ? $text{fs_type_hint} : $text{nslice_mbr_hint}).'</small>';
    if ($is_gpt && !$slice->{scheme} && !$uncertain && !$is_boot) {
        my $match = detected_gpt_data_type(filesystem_signature($slice->{device}));
        if ($match) {
            for my $opt (@opts) {
                $opt->[2] = 'disabled' if $opt->[0] ne $slice->{type}
                    && gpt_type_conflict($match,$opt->[0]);
            }
            $hint .= '<br><small>'.html_escape(text('fs_type_conflict',get_type_description($match))).'</small>'
                unless $replace;
        }
    }

    # Default sensibly per scheme
    my $default_type = ( $scheme =~ /GPT/i ) ? 'freebsd-zfs' : 'freebsd';
    print ui_table_row( $text{'slice_stype'},
        ui_select( "type", $slice->{'type'} || $default_type, \@opts )
        . $hint );
    my @formats = slice_formats($disk,$slice);
    if ($is_gpt && ($slice->{scheme} // '') eq 'BSD') {
        print ui_table_row($text{disk_subpart},html_escape($text{nested_found}));
    }
    elsif (!$is_gpt && @formats) {
        print ui_table_row($text{fs_detected},html_escape(filesystem_name(filesystem_signature($slice->{device}))));
    }
    elsif ($is_gpt && $slice->{'type'} =~ /\A(?:freebsd-ufs|freebsd-zfs|linux-data|ms-basic-data)\z/) {
        my ($fs, $display) = $uncertain ? ('',$text{zfs_ambiguous}) : gpt_filesystem_display($slice, $zfs_info->{$slice->{'device'}}, $disk);
        my $detail = html_escape($display);
        if ($replace) {
            $detail .= '<br>'.html_escape(exfat_layout_message($candidate->{layout}));
            $detail .= '<br>'.html_escape($text{exfat_keep}) if $candidate->{layout} eq 'fits';
        } elsif ($fs && !filesystem_matches_type($slice->{type},$fs)) {
            $detail .= "<br><strong>$text{'fs_mismatch'}</strong>";
        }
        print ui_table_row($text{fs_detected},$detail);
    }
}
else {
    # Pre-cache tag options for the slice type select (legacy fdisk)
    my @tags        = fdisk_slice_tags();
    my @tag_options = map { [ $_, fdisk::tag_name($_) ] } @tags;
    push @tag_options, [ $slice->{type}, "0x$slice->{type}" ]
        unless grep { $_ eq $slice->{type} } @tags;
    @tag_options = sort { $a->[1] cmp $b->[1] } @tag_options;
    print ui_table_row( $text{'slice_stype'},
        ui_select( "type", $slice->{'type'}, \@tag_options ) );
}

# Active slice - only applicable for legacy MBR. For GPT/UEFI and for EFI/freebsd-boot types, the active flag is irrelevant.
if ( !$is_gpt && ( $slice->{'type'} !~ /^(?:efi|freebsd-boot)$/i ) ) {
    my $active_default = $slice->{'active'} ? 1 : 0;
    print ui_table_row( $text{'slice_sactive'},
        ui_yesno_radio( "active", $active_default ) );
}
else {
    # Do not offer the control; display 'No' since active is not used here
    print ui_table_row( $text{'slice_sactive'}, $text{'no'} );
}
print ui_table_row(
    $text{'slice_suse'},
    ( !$slice_use || $slice_use eq $text{'part_nouse'} ) ? $text{'part_nouse'}
    : ( $slice_status[2] ? text( 'part_inuse', $slice_use )
        : text( 'part_foruse', $slice_use ) )
);

# Add a row for the slice role
print ui_table_row( $text{'slice_role'},
    get_partition_role($slice, $zfs_info, $disk->{'mounts'}) );
print ui_table_end();
my $flag_edit = ($disk->{'scheme'} // '') eq 'MBR' && $slice->{'active'};
print ui_form_end( $canedit && (!$is_boot || $flag_edit) ? [ [ undef, $text{'save'} ] ] : [] );
print ui_hr();

# Show partitions table (only for MBR slices that support BSD disklabel)
my $can_have_parts = can_initialize_slice( $disk, $slice );
my @links =
  $canedit && !$is_boot && new_partition_defaults($disk, $slice)
  ? ( "<a href='part_form.cgi?device="
      . $url_device
      . "&slice=$url_slice'>"
      . $text{'slice_add'}
      . "</a>" )
  : ();
if ( @{ $slice->{'parts'} } ) {
    print disk_extent_style();
    print ui_links_row( \@links ) if @links;
    print ui_columns_start(
        [
            $text{'slice_letter'},    $text{'slice_type'},
            $text{'slice_extent'},    $text{'slice_size'},
            $text{'slice_start'},     $text{'slice_end'},
            $text{'disk_stripesize'}, $text{'slice_use'},
            $text{'slice_role'},
        ]
    );

    my @tds = ( ("") x 2, "width=$extwidth" );
    # GEOM disk properties belong to the parent disk.
    my $geom = $disk->{'geom'} || get_detailed_disk_info( $disk->{'device'} );
    my $stripesize = $geom && $geom->{'stripesize'} || '-';
    foreach my $p ( @{ $slice->{'parts'} } ) {
        my $ext = disk_extent( $p->{'startblock'}, $p->{'blocks'},
            $slice->{'blocks'}, disk_region_kind($p) );

        # Cache partition device status information
        my @part_status = fdisk::device_status( $p->{'device'} );
        my $part_use    = $zfs_info->{ $p->{'device'} }
          || $part_status[0];

        # Classify format/use/role via library helper
        my ( $fmt, $use_txt, $role_txt ) = classify_partition_row(
            device          => $p->{device},
            entry_part_type => $p->{'type'},
            used            => $p->{used},
            zfs_devices     => $zfs_devices,
        );
        $use_txt  ||= $part_use;
        $role_txt ||= get_partition_role($p, $zfs_info, $disk->{'mounts'});

        # Build edit URL
        my $url =
            "edit_part.cgi?device="
          . $url_device
          . "&slice="
          . $url_slice
          . "&part="
          . &urlize( $p->{'letter'} );
        my $psz_b = $p->{'size'};
        print ui_columns_row(
            [
                "<a href='$url'>" . uc( $p->{'letter'} ) . "</a>",
                "<a href='$url'>"
                  . html_escape( $fmt || get_format_type($p) ) . "</a>",
                $ext,
                ( $psz_b ? safe_nice_size($psz_b) : '-' ),
                $p->{'startblock'},
                $p->{'startblock'} + $p->{'blocks'} - 1,
                html_escape($stripesize),
                html_escape($use_txt),
                html_escape($role_txt),
            ], \@tds
        );
    }
    print ui_columns_end();
}
else {
    # GPT partitions do not have sub-partitions
    if ( !$can_have_parts ) {

        # No message needed for GPT; partitions are top-level
    }

# If slice is in use by a filesystem OR it is a boot slice, do not allow creating partitions
    elsif ( @slice_status || $zfs_info->{ $slice->{'device'} } || $is_boot ) {
        print "<b>$text{'slice_none2'}</b><p>\n";
    }
    else {
        print "<b>$text{'slice_none'}</b><p>\n";
        print ui_links_row( \@links ) if @links;
    }
}
my $active_pool = $zfs_info->{$slice->{device}} && $zfs_devices->{$slice->{device}}{pool};
my $plan = !$uncertain && growth_partition($disk, $slice);
my $online = $plan && $slice->{type} eq 'freebsd-zfs' ? online_zfs_target($plan) : undef;
print zfs_member_summary($disk->{device},$slice->{device},$member);
print zfs_capacity_notice($online) if $online;
if ($active_pool) {
    print disk_action('newfs_form.cgi',
        $text{'pool_datasets'}, $text{'pool_datasets_desc'}, $hiddens);
}
my ($exportable, $export_reason);
if ($plan) {
    if ($slice->{'type'} eq 'freebsd-zfs') {
        my ($before,$after) = adjacent_space($disk,$slice);
        my $importable = $candidate && $candidate->{action} eq 'import';
        my $resizable = $after && $online && zfs_partition_pool($disk,$slice,$plan,$online);
        if ($online) {
            $active_pool = $online->{name};
            $canedit = 0;
            if ($may_partition && $resizable) {
                print disk_action('resize.cgi',
                    $text{'pool_resize'}, $text{'pool_resize_hint'}, $hiddens);
            }
            my $retry = zfs_expansion_retry($disk,$slice,$plan,$online);
            print '<p>',html_escape($text{expand_retry}),'</p>' if $retry;
            print expansion_button('zfs', $hiddens) if $may_partition && ($online->{extra} > 0 || $retry);
        }
        elsif ($candidate) {
            if (!$importable && !$replace && growth_target($disk,$slice,undef,undef,$candidate)) {
                print disk_action('resize.cgi',$text{pool_resize},$text{pool_grow_empty},$hiddens);
            }
            print disk_action('pool.cgi',
              $importable ? $text{'pool_import'} : $text{'pool_create'},
              $importable ? html_escape(text('pool_found', @$candidate{qw(name id host)}))
                      : $replace ? html_escape(pool_replace_warning($slice->{device})) : $text{'pool_create_hint'},
              $hiddens . ui_hidden('operation',$candidate->{action}), $replace && !$candidate->{boot_digest});
        }
        elsif ($zfs_info->{$slice->{device}}) {
            print disk_result(0,$text{pool_capacity_unknown});
        }
        if ($may_partition && !$resizable && ($importable || $online || $zfs_info->{$slice->{device}}
                || ($candidate && $before && !$after))) {
            my $reason = $member && ($member->{path} // '') =~ m{^/dev/label/} ? $text{pool_geom_label}
                       : !$after && $before ? $text{pool_resize_before}
                       : !$after ? $text{pool_resize_space}
                       : $importable ? $text{pool_resize_import}
                       : ($plan->{resize_error} || $text{pool_resize_check});
            print disk_action(undef,$text{pool_resize},html_escape($reason),undef,1);
        }
        if ($may_partition && $online && !$online->{group} && !$is_boot) {
            $exportable = zfs_export_target($disk,$slice,$plan,$online);
            $export_reason = $plan->{resize_error};
        }
    }
}
my $mount_return = "edit_slice.cgi?device=$url_device&slice=$url_slice";
my $managed = !$uncertain && !$active_pool && !$slice->{scheme} && !@{ $slice->{parts} }
    && show_ufs_management($disk, $slice, undef, $canedit && !$is_boot,
                           $hiddens, \@slice_status, $mount_return);
if ($active_pool && $may_partition) {
    print ui_hr();
    print danger_controls(disk_action(undef,$text{slice_delete},
        html_escape(text('pool_delete_busy',$active_pool)),undef,1));
    if ($exportable) {
        print '<p role="alert">',html_escape($text{pool_export_partial}),'</p>'
            if $exportable->{partial_labels};
        print disk_action('export_pool.cgi',
            $text{pool_export}, html_escape(text('pool_export_hint',$active_pool)), $hiddens);
    }
    else {
        print disk_action(undef,$text{pool_export},html_escape($export_reason || $text{pool_export_blocked}),undef,1);
    }
}
elsif ($is_boot && $may_partition) {
    print ui_hr();
    if ($canedit && !$uncertain && disk_access('destroy_table') && boot_delete_candidate($disk,$slice)) {
        print danger_controls(disk_action('disk_table.cgi',$text{boot_delete},html_escape($text{table_boot_hint}),
            $hiddens.ui_hidden('operation','delete_boot')));
    }
    else {
        print '<p>',html_escape(!disk_access('destroy_table') ? $text{disk_denied} :
            !$canedit || $uncertain ? $text{table_busy} : $text{write_boot}),'</p>';
    }
}
elsif ( $canedit && !$is_boot ) {
    print ui_hr();
    if (is_using_gpart() && ($slice->{scheme} // '') eq 'BSD') {
        print danger_controls(disk_action('delete_slice.cgi',$text{nested_clear},
            html_escape($text{nested_warn}),$hiddens.ui_hidden('clear_bsd',1)));
    }
    my $ufs = $slice->{type} eq 'freebsd-ufs' ? filesystem_signature($slice->{device}) : '';
    if ( !$zfs_info->{ $slice->{'device'} } && growth_target($disk, $slice)
        && defined($ufs) && ($ufs eq '' || $ufs eq 'ufs') ) {
        print disk_action( 'resize.cgi', $text{'grow_title'},
            $text{'grow_desc'}, $hiddens );
    }
    if ( !$slice->{'scheme'} && !@{ $slice->{'parts'} } ) {
        show_filesystem_buttons( $hiddens, \@slice_status, $slice,
            $mount_return, $disk, $managed ) unless $replace;
        unless ($label_reason) {
            print disk_action('change_slice_label.cgi', $text{'slice_chglabel'},
                $text{'slice_chglabeldesc'}, $hiddens);
        }
    }
    print danger_controls(disk_action(
        'delete_slice.cgi',
        $text{'slice_delete'},
        $text{'slice_deletedesc'},
        ui_hidden( "device", $in{'device'} ) . "\n"
          . ui_hidden( "slice", $in{'slice'} )
    ));
}

if ($can_override) {
    print '<div id="bsd-label-action" hidden>';
    print ui_form_start('change_slice_label.cgi', 'post'), $hiddens,
        ui_hidden('override', 1),
        '<button type="submit" class="btn btn-danger" style="background:#b42318;color:white">',
        $text{'label_change'}, '</button>', ui_form_end([]), '</div>';
}

# SMART button (physical device)
if ( &has_command("smartctl") ) {
    print ui_hr();
    print disk_action( "smart.cgi", $text{'disk_smart'},
        $text{'disk_smartdesc'}, ui_hidden( "device", $disk->{'device'} ) );
}

ui_print_footer( "edit_disk.cgi?device=$url_device", $text{'disk_return'} );
