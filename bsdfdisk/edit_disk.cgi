#!/usr/local/bin/perl
# Show details of a disk, and slices on it
use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
our $bsdfdisk_reads;
local $bsdfdisk_reads = {};
my $extwidth = 100;

# Get the disk
my @disks = &list_disks_partitions();

# Validate input parameters
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/ or disk_error( $text{'disk_edevice'} );
$in{'device'} !~ /\.\./                or disk_error( $text{'disk_edevice'} );
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk || disk_error( $text{'disk_egone'} );

# Cache commonly used values
my $device     = $disk->{'device'};
my $device_url = &urlize($device);
my $desc       = $disk->{'desc'};

# Prefer total blocks from gpart header when available
my $base_device = $disk->{'device'};
$base_device =~ s{^/dev/}{};
my $disk_structure = &get_disk_structure($base_device);
my $disk_blocks =
  ( $disk_structure && $disk_structure->{'total_blocks'} )
  ? $disk_structure->{'total_blocks'}
  : ( $disk->{'blocks'} || 0 );

&ui_print_header( html_escape($disk->{'desc'}), $text{'disk_title'}, "", "intro");
print disk_result(0,$text{fdisk_unreadable}) if $disk->{fdisk_unreadable};

# Debug toggle bar
print
  "<div class='debug-toggle' style='margin-bottom: 15px; text-align: right;'>";
if ( $in{'debug'} ) {
    print
"<a href='edit_disk.cgi?device=$device_url' class='btn btn-default'><i class='fa fa-bug'></i> $text{'disk_hide_debug'}</a>";
}
else {
    print
"<a href='edit_disk.cgi?device=$device_url&debug=1' class='btn btn-default'><i class='fa fa-bug'></i> $text{'disk_show_debug'}</a>";
}
print "</div>";
print disk_action('backups.cgi', $text{'backup_now'}, $text{'backup_desc'},
    [ ['device', $device], ['save', 1] ]) if $disk->{'scheme'} && disk_access('partitions');
print "<a href='backups.cgi'>$text{'backup_title'}</a>";

# Get detailed disk information from geom and disk structure from gpart show (cache disk_structure entries)
my $geom_info = $disk->{'geom'} || &get_detailed_disk_info($device);
my $entries   = $disk_structure
  && $disk_structure->{'entries'} ? $disk_structure->{'entries'} : [];
print &ui_table_start( $text{'disk_details'}, "width=100%", 2 );

# Prefer mediasize (bytes) for accurate size; fallback to stat-based size
my $disk_bytes =
  ( $disk_structure && $disk_structure->{'mediasize'} )
  ? $disk_structure->{'mediasize'}
  : $disk->{'size'};
print &ui_table_row( $text{'disk_dsize'}, &safe_nice_size($disk_bytes) );
if ( $disk->{'model'} ) {
    print &ui_table_row( $text{'disk_model'},
        &html_escape( $disk->{'model'} ) );
}
print &ui_table_row( $text{'disk_device'},
    "<tt>" . &html_escape( $disk->{'device'} ) . "</tt>" );

# Get disk scheme
print &ui_table_row( $text{'disk_scheme'},
    $disk->{no_table} ? $text{table_none}
    : html_escape($disk_structure->{scheme} || $disk->{scheme} || $text{disk_unknown}) );

# GEOM details
if ($geom_info) {
    print ui_table_end();
    print geom_access_style();
    print ui_table_start($text{disk_geom_details}, 'width=100%', 2);
    print geom_detail_rows($device, $geom_info);
}

# Advanced information (cylinders, blocks)
print &ui_table_hr();
print &ui_table_row( $text{'disk_advanced_header'},
    "<b>$text{'disk_advanced_details'}</b>", 2 );
if ( $disk->{'cylinders'} ) {
    print &ui_table_row( $text{'disk_cylinders'}, $disk->{'cylinders'} );
}
print &ui_table_row( $text{'disk_blocks'}, $disk->{'blocks'} );
print &ui_table_end();

# Debug: print raw outputs if debug mode is enabled
if ( $in{'debug'} ) {
    print "<div class='debug-section'>";

    my $gpart = is_using_gpart();
    my $cmd = $gpart ? "gpart show -l " . quote_path($base_device) . " 2>&1"
                     : "fdisk -s " . quote_path($device) . " 2>&1";
    my $heading = $text{$gpart ? 'disk_debug_gpart' : 'disk_debug_fdisk'};
    my $out = disk_read($cmd);
    print "<div class='panel panel-default'>";
    print
"<div class='panel-heading'><h3 class='panel-title'>$heading</h3></div>";
    print "<div class='panel-body'>";
    print "<pre>Command: "
      . &html_escape($cmd)
      . "\nOutput:\n"
      . &html_escape($out)
      . "\n</pre>";
    print "</div></div>";

    # Debug: disk structure
    print "<div class='panel panel-default'>";
    print
"<div class='panel-heading'><h3 class='panel-title'>$text{'disk_debug_structure'}</h3></div>";
    print "<div class='panel-body'>";
    print "<pre>Disk Structure:\n";
    foreach my $key ( sort keys %$disk_structure ) {
        if ( $key eq 'entries' ) {
            print "entries: [\n";
            foreach my $entry ( @{ $disk_structure->{'entries'} } ) {
                print "  {\n";
                foreach my $k ( sort keys %$entry ) {
                    print "    ",html_escape($k),": ",html_escape($entry->{$k}),"\n";
                }
                print "  },\n";
            }
            print "]\n";
        }
        else {
            print html_escape($key),": ",html_escape($disk_structure->{$key}),"\n";
        }
    }
    print "</pre>";
    print "</div></div>";

    # Debug: Raw GEOM output
    print "<div class='panel panel-default'>";
    print
"<div class='panel-heading'><h3 class='panel-title'>$text{'disk_debug_geom'}</h3></div>";
    print "<div class='panel-body'>";
    print "<pre>Raw GEOM output:\n";
    print &html_escape(
        disk_read(
            "geom disk list " . &quote_path($base_device) . " 2>/dev/null"
        )
    );
    print "</pre>";
    print "</div></div>";
    print "</div>";
}

# Build partition details from disk_structure (no separate gpart list call)
my %part_details = ();
if ( $disk_structure && $disk_structure->{'partitions'} ) {
    %part_details = %{ $disk_structure->{'partitions'} };
}

# Ensure we have names/labels for any entries missing from partitions map
if ( $disk_structure && $disk_structure->{'entries'} ) {
    foreach my $entry ( @{ $disk_structure->{'entries'} } ) {
        next unless ( $entry->{'type'} eq 'partition' && $entry->{'index'} );
        my $part_num = $entry->{'index'};
        $part_details{$part_num} ||= {};
        $part_details{$part_num}->{'name'} ||=
          $base_device
          . ( ( $disk_structure->{'scheme'} eq 'GPT' )
            ? "p$part_num"
            : "s$part_num" );
        if ( length($entry->{label} // '') && $entry->{label} ne '(null)' ) {
            $part_details{$part_num}->{label} //= $entry->{label};
        }
        $part_details{$part_num}->{'type'} ||=
          $entry->{'part_type'} || 'unknown';
    }
}

# Build ZFS devices cache
my ( $zfs_pools, $zfs_devices ) = &build_zfs_devices_cache();

# Debug ZFS pools if debug mode is enabled
if ( $in{'debug'} ) {
    print "<div class='debug-section'>";
    print "<div class='panel panel-default'>";
    print
"<div class='panel-heading'><h3 class='panel-title'>$text{'disk_debug_zfs'}</h3></div>";
    print "<div class='panel-body'>";
    print "<pre>";
    my $cmd = "zpool status 2>/dev/null";
    my $out = has_command('zpool') ? disk_read($cmd) : '';
    print "Command: "
      . &html_escape($cmd)
      . "\nOutput:\n"
      . &html_escape($out) . "\n";
    print "</pre>";
    print "</div></div>";
    print "</div>";
}

# Debug: Print partition details mapping if debug enabled
if ( $in{'debug'} ) {
    print "<div class='debug-section'>";
    print "<div class='panel panel-default'>";
    print
"<div class='panel-heading'><h3 class='panel-title'>$text{'disk_debug_part_details'}</h3></div>";
    print "<div class='panel-body'>";
    print "<pre>Partition Details Mapping:\n";
    foreach my $pnum ( sort { $a <=> $b } keys %part_details ) {
        print "  ",html_escape($pnum),": {\n";
        foreach my $k ( sort keys %{ $part_details{$pnum} } ) {
            print "    " . html_escape($k) . ": "
              . &html_escape( $part_details{$pnum}->{$k} ) . "\n";
        }
        print "  },\n";
    }
    print "</pre>";
    print "</div></div>";
    print "</div>";
}

# Show partitions table
my %slice_by_number = map { $_->{'number'} => $_ } @{ $disk->{'slices'} || [] };
my $gpt = ($disk->{scheme} // '') eq 'GPT';
my $show_children = !$gpt || grep { $_->{scheme} } values %slice_by_number;
if ($gpt) {
    for my $e (@$entries) {
        next unless $e->{'type'} eq 'partition';
        my $s = $slice_by_number{$e->{'index'}} or next;
        # gpart show supplies the same type as Create Slice. The -l view
        # supplies labels, which may resemble provider or filesystem names.
        $e->{part_type} = $s->{type};
        my $member = $zfs_devices->{$s->{device}};
        next unless $member || $s->{'type'} =~ /\A(?:freebsd-ufs|freebsd-zfs|linux-data|ms-basic-data)\z/;
        $e->{ambiguous} = $member && $member->{ambiguous};
        @$e{qw(detected_fs fs_display)} = $e->{ambiguous}
            ? (undef,$text{zfs_ambiguous}) : gpt_filesystem_display($s, $member, $disk);
        if (!$member && ($e->{detected_fs} // '') eq 'zfs') {
            my $label = zfs_disk_label($s->{device});
            $e->{pool_label} = $label->{name} if $label && !$label->{empty};
        }
    }
}
print disk_extent_style();
my $new = new_slice_defaults($disk);
$new = {} unless disk_access('partitions');
print disk_map($disk, $entries, $device_url, $new->{'free'});
my @links;
push @links, "<a href='slice_form.cgi?device=$device_url&amp;new=1'>$text{'disk_add'}</a>"
  if $new->{'number'};
print mbr_slot_notice($disk);
print &ui_links_row( \@links ) if @links;
if (@$entries) {
    print '<div style="overflow-x:auto">';
    print &ui_columns_start(
        [
            $text{'disk_no'},           # Row number
            $text{'disk_partno'},       # Part. No.
            $text{'disk_partname'},     # Part. Name
            ($disk->{scheme} // '') eq 'GPT' ? $text{gpt_label} : $text{disk_partlabel},
            ($show_children ? $text{'disk_subpart'} : ()),
            $text{'disk_extent'},       # Extent
            $text{'disk_start'},        # Startblock
            $text{'disk_end'},          # Endblock
            $text{'disk_size'},         # Size
            $text{'disk_type'},
            ($gpt ? $text{fs_detected} : ()),
            $text{'disk_use'},          # Used by
            $text{'disk_role'},         # Role Type
        ]
    );
    my $row_number = 1;

    # Keep the extent column wide enough for its bar
    my @tds = ( ("") x ($show_children ? 5 : 4), "width=$extwidth" );
    foreach my $entry (@$entries) {
        my @cols = ();
        push( @cols, $row_number++ );
        my $slice = $slice_by_number{$entry->{index} // ''};
        my $ext = disk_extent($entry->{start}, $entry->{size}, $disk_blocks,
            disk_region_kind($entry, $slice));
        if ( $entry->{'type'} eq 'free' ) {
            my $start = $entry->{'start'};
            my $end   = $entry->{'start'} + $entry->{'size'} - 1;
            my $create_url = slice_gap_url($new->{'free'}, $device_url, $entry);
            push @cols, $create_url
              ? "<a href='$create_url' style='color: green;'>$text{'disk_free'}</a>"
              : $text{'disk_free'};
            push( @cols, "-" );
            push( @cols, "-" );
            push( @cols, "-" ) if $show_children;
            push( @cols, $ext );
            push( @cols, $start );
            push( @cols, $end );
            push( @cols, $entry->{'size_human'} );
            push( @cols, $text{'disk_free_space'} );
            push @cols, '-' if $gpt;
            push( @cols, $text{'disk_unallocated'} );
            push( @cols, disk_gap_note($disk, $start, $entry->{'size'}) || "-" );
        }
        else {
            my $part_num = $entry->{'index'};
            my $url = "edit_slice.cgi?device=$device_url&amp;slice="
              . &urlize($part_num);
            push( @cols, "<a href='$url'>" . &html_escape($part_num) . "</a>" );

            my $part_info = $part_details{$part_num};
            my $part_name = $part_info->{'name'} || "-";
            push( @cols, &html_escape($part_name) );
            my $part_label = $part_info ? $part_info->{label} : $entry->{label};
            $part_label = '-' unless length($part_label // '') && $part_label ne '(null)';
            push( @cols, &html_escape($part_label) );

            # Find sub-partitions if available
            my $sub_part_info =
              ( $slice && scalar( @{ $slice->{'parts'} || [] } ) > 0 )
              ? join( ", ", map { $_->{'letter'} } @{ $slice->{'parts'} } )
              : "-";
            $sub_part_info = "$slice->{scheme} ($sub_part_info)" if $gpt && $slice->{scheme};
            push( @cols, &html_escape($sub_part_info) ) if $show_children;

            push( @cols, $ext );
            push( @cols, $entry->{'start'} );
            push( @cols, $entry->{'start'} + $entry->{'size'} - 1 );
            push( @cols, $entry->{'size_human'} );

            my ( $declared, $usage, $role ) = classify_partition_row(
                device          => $slice->{device},
                entry_part_type => $slice->{type} || $entry->{part_type} || $part_info->{type},
                entry_rawtype   => $part_info->{rawtype},
                used            => $slice->{used},
                zfs_devices => $zfs_devices,
            );
            push @cols, html_escape($declared);
            if ($gpt) {
                my $fs = $entry->{detected_fs};
                my $shown = html_escape($entry->{fs_display} // '-');
                if ($fs && !filesystem_matches_type($entry->{part_type},$fs)) {
                    my $hint = $fs eq 'exfat' && $entry->{part_type} eq 'freebsd-zfs'
                        ? $text{exfat_gpt} : $text{fs_mismatch};
                    $shown = '<strong class="text-warning" title="'.html_escape($hint || $text{fs_mismatch}).
                        '">&#9888; '.$shown.'</strong>';
                }
                elsif (defined $fs && $fs eq '') {
                    $shown = html_escape($text{fs_not_recognized});
                }
                push @cols, $shown;
            }
            $usage = text('pool_on_disk', $entry->{pool_label}) if $entry->{pool_label};
            push( @cols, &html_escape( $usage       || $text{'part_nouse'} ) );
            push( @cols, &html_escape( $role        || '-' ) );
        }
        print &ui_columns_row( \@cols, \@tds );
    }
    print &ui_columns_end();
    print '</div>';
    print '<small>',html_escape($text{disk_fs_hint}),'</small>' if $gpt;
}
else {
    if ( @{ $disk->{'slices'} || [] } ) {
        print &ui_columns_start(
            [
                $text{'disk_no'},     $text{'disk_type'},
                $text{'disk_extent'}, $text{'disk_start'},
                $text{'disk_end'},    $text{'disk_use'},
            ]
        );
        # Keep the extent column wide enough for its bar
        my @tds = ( ("") x 2, "width=$extwidth" );
        foreach my $s ( @{ $disk->{'slices'} } ) {
            my @cols = ();
            my $ext = disk_extent( $s->{'startblock'}, $s->{'blocks'},
                $disk_blocks, disk_region_kind($s) );
            my $url = "edit_slice.cgi?device=$device_url&amp;slice="
              . &urlize( $s->{'number'} );
            push( @cols,
                "<a href='$url'>" . &html_escape( $s->{'number'} ) . "</a>" );
            my $type = is_using_gpart() ? get_type_description($s->{type})
                                        : fdisk::tag_name($s->{type});
            push @cols, html_escape($type || $s->{type});
            push( @cols, $ext );
            push( @cols, $s->{'startblock'} );
            push( @cols, $s->{'startblock'} + $s->{'blocks'} - 1 );
            my @st  = &fdisk::device_status( $s->{'device'} );
            push @cols, disk_status_link(@st) || $text{part_nouse};
            print &ui_columns_row( \@cols, \@tds );
        }
        print &ui_columns_end();
    }
    else {
        print "<p>$text{'disk_none'}</p>\n";
    }
}

# Show SMART status link if available
if ( &has_command("smartctl") ) {
    print &ui_hr();
    print disk_action( "smart.cgi", $text{'disk_smart'},
        $text{'disk_smartdesc'}, &ui_hidden( "device", $device ) );
}

# Keep whole-disk operations apart from ordinary slice editing. Opening
# the review page performs the full check without changing the device.
if (is_using_gpart() && !$disk->{corrupt} && disk_access('partitions')) {
    if ($disk->{no_table}) {
        print ui_hr();
        for my $scheme (qw(GPT MBR)) {
            print disk_action('disk_table.cgi',text('table_create',$scheme),
                $text{table_create_hint},[['device',$device],['operation',$scheme]]);
        }
    }
    elsif (($disk->{scheme} // '') =~ /\A(?:GPT|MBR)\z/ && disk_access('destroy_table')) {
        print ui_hr(), '<details><summary style="background:#ffe0e0!important;color:#820e0e!important;',
            'border-left:4px solid #c74141;padding:.6em .8em;cursor:pointer;font-weight:600">',
            html_escape($text{table_danger}),'</summary>';
        my @busy;
        for my $p ($disk,@{$disk->{slices}},map { @{$_->{parts} || []} } @{$disk->{slices}}) {
            my $member = $zfs_devices->{$p->{device}};
            my $why = $member ? ($member->{ambiguous} ? $text{zfs_ambiguous}
                : text('table_pool_busy',$member->{pool})) : $p->{used};
            next unless $why;
            my $name = html_escape($p->{device});
            $name = "<a href='edit_slice.cgi?device=$device_url&amp;slice=".urlize($p->{number})."'>$name</a>"
                if $p->{number} && !$p->{letter};
            push @busy, '<li>'.$name.' &mdash; '.html_escape($why).'</li>';
        }
        if (!@busy && ($geom_info->{mode} // '') eq 'r0w0e0') {
            print danger_controls(disk_action('disk_table.cgi',$text{table_destroy},
                html_escape($text{table_destroy_hint}),[['device',$device],['operation','destroy']]));
        }
        else {
            print danger_controls(disk_action(undef,$text{table_destroy},html_escape($text{table_busy}),undef,1));
            print '<ul>',@busy,'</ul>' if @busy;
            print '<p>GEOM ',html_escape($device),' &mdash; ',html_escape($geom_info->{mode} || $text{status_unknown}),'</p>'
                unless @busy;
        }
        print '</details>';
    }
}

# Debug: ZFS cache detail
if ( $in{'debug'} ) {
    print "<div class='debug-section'>";
    print "<div class='panel panel-default'>";
    print
"<div class='panel-heading'><h3 class='panel-title'>$text{'disk_debug_zfs_cache'}</h3></div>";
    print "<div class='panel-body'>";
    print "<pre>Pools: " . html_escape(join(", ", keys %$zfs_pools)) . "\n\nDevices:\n";
    foreach my $device_id ( sort keys %$zfs_devices ) {
        next if $device_id =~ /^_debug_/;
        my $device_info = $zfs_devices->{$device_id};
        print html_escape(
"$device_id => Pool: $device_info->{'pool'}, Type: $device_info->{'vdev_type'}, Mirrored: "
          . ( $device_info->{'is_mirrored'} ? "Yes" : "No" )
          . ", RAIDZ: "
          . ( $device_info->{'is_raidz'}
            ? "Yes (Level: $device_info->{'raidz_level'})"
            : "No" )
          . ", Single: "
          . ( $device_info->{'is_single'} ? "Yes" : "No" )
          . ", Striped: "
          . ( $device_info->{'is_striped'} ? "Yes" : "No" ) . "\n");
    }
    print "</pre>";
    print "</div></div>";
    print "</div>";
}
&ui_print_footer( "", $text{'disk_return'} );
