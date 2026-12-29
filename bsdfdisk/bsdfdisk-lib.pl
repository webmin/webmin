BEGIN { push( @INC, ".." ); }
use WebminCore;
init_config();
foreign_require( "mount", "mount-lib.pl" );
foreign_require( "fdisk", "fdisk-lib.pl" );

# Enabled with local() only in display scripts. Never retain device state
# across requests, or reuse the display cache to authorize a write.
our $bsdfdisk_reads;

# All module forms use scalar, single-line fields. ReadParse joins repeated
# keys with NUL. Never pass those values through to a command or a URL.
sub read_disk_inputs {
    ReadParse();
    for my $key (keys %in) {
        my $value = $in{$key} // '';
        disk_error($text{disk_bad_input}) if $key =~ /[\x00-\x1f\x7f]/
            || ref($value) || $value =~ /[\x00-\x1f\x7f]/;
    }
}

# Accept plain text only, including any external command diagnostics.
sub disk_result {
    my ($success, $message) = @_;
    my $safe = html_escape($message // '');
    my $level = $success ? 'success' : 'danger';
    my $box = defined(&ui_alert_box) ? ui_alert_box($safe, $level) : '';
    return $box || $safe;
}

# Keep Webmin's fatal error handling, logging and lock cleanup.
sub disk_error {
    my ($message) = @_;
    error(disk_result(0, $message));
}

# Webmin builds the link itself but inserts the status text and indexes
# directly. Keep the link for known mount entries and escape the description.
sub disk_status_link {
    my @status = @_;
    return '' unless @status;
    $status[0] = html_escape($status[0]);
    return $status[0] if ($status[1] // '') eq 'iscsi'
        || grep { defined && !/\A(?:-1|[0-9]*)\z/ } @status[3,4];
    return fdisk::device_status_link(@status);
}

sub disk_read {
    my ($cmd) = @_;
    return backquote_command($cmd) unless $bsdfdisk_reads;
    if (exists $bsdfdisk_reads->{$cmd}) {
        $? = 0;  # Only successful probes are cached.
        return $bsdfdisk_reads->{$cmd};
    }
    my $out = backquote_command($cmd);
    $bsdfdisk_reads->{$cmd} = $out if !$? && defined $out;
    return $out;
}

#---------------------------------------------------------------------
# Helper: Cache mount info
# Returns a hash reference of device => mount point and an arrayref
# containing mount entries.
sub get_all_mount_points_cached {
    my %mount_info;
    my @mount_list = mount::list_mounted();
    foreach my $m (@mount_list) {
        # Webmin returns directory, device, filesystem type, options.
        $mount_info{ $m->[1] } = $m->[0];
    }
    my $swapinfo = backquote_command("swapinfo -k 2>/dev/null");
    foreach my $line ( split( /\n/, $swapinfo ) ) {
        if ( $line =~ /^(\/dev\/\S+)\s+\d+\s+\d+\s+\d+/ ) {
            $mount_info{$1} = "swap";
        }
    }

    # ZFS, GEOM, glabel, geli  remain the same as the original.
    if ( has_command("zpool") ) {
        my $zpool_out    = disk_read("zpool status 2>/dev/null");
        my $current_pool = "";
        foreach my $line ( split( /\n/, $zpool_out ) ) {
            if ( $line =~ /^\s*pool:\s+(\S+)/ ) {
                $current_pool = $1;
            }
            elsif ( $line =~ /^\s*(\/dev\/\S+)/ ) {
                my $dev = $1;
                $mount_info{$dev} = "ZFS pool: $current_pool";
            }
        }
    }
    if ( has_command("geom") ) {

        # gmirror
        my $gmirror_out    = backquote_command("gmirror status 2>/dev/null");
        my $current_mirror = "";
        foreach my $line ( split( /\n/, $gmirror_out ) ) {
            if ( $line =~ /^(\S+):/ ) {
                $current_mirror = $1;
            }
            elsif ( $line =~ /^\s*(\/dev\/\S+)/ ) {
                my $dev = $1;
                $mount_info{$dev} = "gmirror: $current_mirror";
            }
        }

        # gstripe
        my $gstripe_out    = backquote_command("gstripe status 2>/dev/null");
        my $current_stripe = "";
        foreach my $line ( split( /\n/, $gstripe_out ) ) {
            if ( $line =~ /^(\S+):/ ) {
                $current_stripe = $1;
            }
            elsif ( $line =~ /^\s*(\/dev\/\S+)/ ) {
                my $dev = $1;
                $mount_info{$dev} = "gstripe: $current_stripe";
            }
        }

        # graid
        my $graid_out    = backquote_command("graid status 2>/dev/null");
        my $current_raid = "";
        foreach my $line ( split( /\n/, $graid_out ) ) {
            if ( $line =~ /^(\S+):/ ) {
                $current_raid = $1;
            }
            elsif ( $line =~ /^\s*(\/dev\/\S+)/ ) {
                my $dev = $1;
                $mount_info{$dev} = "graid: $current_raid";
            }
        }
    }
    if ( has_command("glabel") ) {
        my $glabel_out = disk_read("glabel status -s 2>/dev/null");
        foreach my $line ( split( /\n/, $glabel_out ) ) {
            if ( $line =~ /^\s*(\S+)\s+(\S+)\s+(\S+)/ ) {
                my $label = $1;
                my $dev   = $3;
                $dev =~ s{^/dev/}{};
                my $use = $mount_info{"/dev/$label"};
                $mount_info{"/dev/$dev"} = $use if $use;
            }
        }
    }
    if ( has_command("geli") ) {
        my $geli_out = backquote_command("geli status 2>/dev/null");
        foreach my $line ( split( /\n/, $geli_out ) ) {
            if ( $line =~ /^(\/dev\/\S+)\s+/ ) {
                my $dev = $1;
                $mount_info{$dev} = "geli encrypted";
            }
        }
    }
    return ( \%mount_info, \@mount_list );
}

#---------------------------------------------------------------------
# Fallback for devices with no diskinfo media size.
sub get_dev_stat {
    my ($dev) = @_;
    if ( -e $dev ) {
        my @st = stat($dev);
        if (@st) {
            my $size   = $st[7];
            my $blocks = int( $size / 512 );
            return ( $size, $blocks );
        }
    }
    return ( undef, undef );
}

#---------------------------------------------------------------------
sub boot_partition_type {
    return (partition_type_key($_[0]) // '') =~ /\A(?:freebsd-boot|efi|bios-boot|apple-boot)\z/;
}

# is_boot_partition()
# Accepts a partition hash and an optional mount list to avoid
# re-calling mount::list_mounted()
sub is_boot_partition {
    my ( $part, $mount_list_ref ) = @_;
    return 1 if boot_partition_type($part->{type});
    return 1 if ( $part->{'active'} );
    my @mounts = $mount_list_ref ? @$mount_list_ref : mount::list_mounted();
    foreach my $m (@mounts) {
        if ( $m->[0] eq '/boot' and $m->[1] eq $part->{'device'} ) {
            return 1;
        }
    }
    if ( $part->{'type'} eq 'freebsd-zfs' && has_command('zpool') ) {
        my $out = disk_read("zpool get bootfs 2>/dev/null");
        if ( $out =~ /\s+bootfs\s+\S+\/boot\s+/ ) {
            my $pool_out = disk_read("zpool status 2>/dev/null");
            if ( $pool_out =~ /\Q$part->{'device'}\E/ ) {
                return 1;
            }
        }
    }
    return 0;
}

#---------------------------------------------------------------------
# One snapshot for this enumeration only, including nested BSD providers.
sub _gpart_tables {
    my $out = backquote_command("gpart show 2>/dev/null");
    return undef if $? || !defined $out;
    my %tables;
    foreach my $table ( split( /(?=^=>)/m, $out ) ) {
        next unless $table =~ /\S/;
        return undef unless $table =~ /^=>\h*\d+\h+\d+\h+(\S+)\h+\S+/;
        return undef if exists $tables{$1};
        $tables{$1} = $table;
    }
    # exFAT has the DOS boot signature but no FAT BPB. GEOM can therefore
    # report its boot sector as an MBR with one entirely free range.
    # Never destroy that "MBR": its first sector belongs to the filesystem.
    for my $name (keys %tables) {
        next unless $name =~ /\A([a-z]+[0-9]+)([ps])([1-9][0-9]*)\z/;
        my ($base,$sep,$idx) = ($1,$2,$3);
        my $scheme = $sep eq 'p' ? 'GPT' : 'MBR';
        next if $sep eq 's' && $idx > 4;
        my $outer = $tables{$base} // '';
        next unless $outer =~ /^=>\h*\d+\h+\d+\h+\Q$base\E\h+$scheme\b/
            && $outer =~ /^\h*\d+\h+\d+\h+\Q$idx\E\h+(\S+)\h/m;
        next if $sep eq 's' && $1 ne 'ntfs';
        next unless $tables{$name} =~
            /\A=>\h*(\d+)\h+(\d+)\h+\Q$name\E\h+MBR\h+\([^)]+\)\h*\n\h*\1\h+\2\h+-\h+free\h+-\h+\([^)]+\)\s*\z/;
        delete $tables{$name} if (filesystem_signature("/dev/$name") // '') eq 'exfat';
    }
    return \%tables;
}

sub _provider_table {
    my ( $tables, $name ) = @_;
    return $tables->{$name} || '' if defined $tables;
    # Older systems may only answer a provider-specific query.
    return backquote_command( "gpart show " . quote_path($name) . " 2>/dev/null" );
}

sub _disk_devices {
    my @disk_devices;

    # Get disk devices from /dev directory
    if ( opendir( my $dh, "/dev" ) ) {
        my @all_devs = readdir($dh);
        closedir($dh);
        foreach my $dev (@all_devs) {
            if ( $dev =~ /^(ada|ad|da|amrd|nvd|vtbd|nda)(\d+)$/ ) {
                push( @disk_devices, $dev );
            }
        }
    }

    # Fallback: sysctl
    if ( !@disk_devices ) {
        my $sysctl_out = backquote_command("sysctl -n kern.disks 2>/dev/null");
        if ($sysctl_out) {
            chomp($sysctl_out);
            @disk_devices = split( /\s+/, $sysctl_out );
        }
    }

    # Fallback: dmesg
    if ( !@disk_devices ) {
        my $dmesg_out = backquote_command(
            "dmesg | grep -E '(ada|ad|da|amrd|nvd|vtbd|nda)[0-9]+:' 2>/dev/null"
        );
        while ( $dmesg_out =~ /\b(ada|ad|da|amrd|nvd|vtbd|nda)(\d+):/g ) {
            my $disk = "$1$2";
            push( @disk_devices, $disk ) if ( -e "/dev/$disk" );
        }
    }

    # Fallback: geom
    if ( !@disk_devices ) {
        my $geom_out = backquote_command("geom disk list 2>/dev/null");
        while ( $geom_out =~ /Name:\s+(\S+)/g ) {
            my $disk = $1;
            push( @disk_devices, $disk ) if ( -e "/dev/$disk" );
        }
    }

    return grep { /\A[a-z]+[0-9]+\z/ } @disk_devices;
}

sub list_disks_partitions {
    my @results;
    my @disk_devices = _disk_devices();

    # Get mount information once for all devices
    my ( $mount_info, $mount_list ) = get_all_mount_points_cached();

    my $gpart = is_using_gpart();
    my $tables = $gpart ? _gpart_tables() : undef;
    foreach my $disk (@disk_devices) {
        my $disk_device = "/dev/$disk";
        my $diskinfo    = { device => $disk_device, name => $disk,
                            used => $mount_info->{$disk_device},
                            mounts => $mount_list };

        my ( $sectorsz, $size, $model ) = _disk_geometry($disk_device);
        $size ||= ( get_dev_stat($disk_device) )[0];
        if ( !$model || !$size || !$sectorsz ) {
            my $geom = $diskinfo->{'geom'} = get_detailed_disk_info($disk_device) || {};
            $model ||= $geom->{'descr'} || $geom->{'ident'};
            $size ||= $geom->{'mediasize_bytes'};
            $sectorsz ||= $geom->{'sectorsize'};
        }
        if ( !$sectorsz && $gpart ) {
            my $ds = get_disk_structure($disk);
            $sectorsz = $ds->{'sectorsize'};
            $size ||= $ds->{'mediasize'};
        }
        $diskinfo->{estimated_sector} = 1 unless $sectorsz;
        $sectorsz ||= 512;
        $diskinfo->{'sectorsize'} = $sectorsz;
        $diskinfo->{'model'} = $model;
        if ($size) {
            $diskinfo->{'size'} = $size;
            $diskinfo->{'blocks'} = int( $size / $sectorsz );
        }

        if ( !$diskinfo->{'model'} ) {
            my $cam_id_out =
              backquote_command( "camcontrol identify "
                  . quote_path($disk)
                  . " 2>/dev/null" );
            if ( $cam_id_out =~ /model\s+(.*)/i ) {
                my $m = $1;
                $m =~ s/^\s+|\s+$//g;
                $diskinfo->{'model'} = $m;
            }
        }
        if ( !$diskinfo->{'model'} ) {
            my $inq_out =
              backquote_command( "camcontrol inquiry "
                  . quote_path($disk)
                  . " 2>/dev/null" );
            if ( $inq_out =~ /<([^>]+)>/ ) {
                $diskinfo->{'model'} = $1;
            }
            else {
                my ($vendor) =
                  ( $inq_out =~ /Vendor:\s*(\S.*?)(?:\s{2,}|$)/i );
                my ($product) =
                  ( $inq_out =~ /Product:\s*(\S.*?)(?:\s{2,}|$)/i );
                if ( $vendor || $product ) {
                    $diskinfo->{'model'} = join( ' ',
                        grep { defined && length } ( $vendor, $product ) );
                }
            }
        }

        # Determine disk type
        if ( $disk =~ /^ada/ or $disk =~ /^ad/ ) {
            $diskinfo->{'type'} = 'ide';
        }
        elsif ( $disk =~ /^da/ ) {
            $diskinfo->{'type'} = 'scsi';
        }
        elsif ( $disk =~ /^amrd/ ) {
            $diskinfo->{'type'} = 'memdisk';
        }
          elsif ( $disk =~ /^(?:nvd|nda)/ ) {
              $diskinfo->{'type'} = 'nvme';
          }
        elsif ( $disk =~ /^vtbd/ ) {
            $diskinfo->{'type'} = 'virtio';
        }

        # Process slices and partitions
        $diskinfo->{'slices'} = [];
        if ($gpart) {
            my $gpart_out = _provider_table( $tables, $disk );
            $diskinfo->{'no_table'} = 1 if defined $tables && !exists $tables->{$disk};
            my @lines       = split( /\n/, $gpart_out );
            my $in_disk     = 0;
            my $disk_scheme = undef;                       # GPT, MBR, etc.
            foreach my $line (@lines) {
                if ( $line =~ /^=>\s*(\d+)\s+(\d+)\s+\Q$disk\E\s+(\S+)/ ) {
                    $in_disk = 1;
                    $disk_scheme = $diskinfo->{'scheme'} = $3;
                    $diskinfo->{'end_exclusive'} = $1 + $2;
                    $diskinfo->{'free'} = [];
                    $diskinfo->{'corrupt'} = 1 if $line =~ /\[CORRUPT\]/;
                    next;
                }
                if ( $in_disk and $line =~ /^\s+(\d+)\s+(\d+)\s+(\S+)\s+(\S+)/ )
                {
                    my ( $start, $num_blocks, $name_or_idx, $raw_type ) =
                      ( $1, $2, $3, $4 );
                    if ( $name_or_idx eq '-' && $raw_type eq 'free' ) {
                        push @{ $diskinfo->{'free'} }, [ $start, $start + $num_blocks ];
                        next;
                    }
                    next if ( $name_or_idx eq '-' or $raw_type eq 'free' );
                    my $slice_type =
                      ( $raw_type eq '-' ) ? "freebsd" : $raw_type;

                    # Determine slice index and device name
                    my ( $slice_index, $slice_devname );
                    if ( $name_or_idx =~ /^$disk(?:p|s)(\d+)$/ ) {
                        $slice_index   = $1;
                        $slice_devname = $name_or_idx;
                    }
                    elsif ( $name_or_idx =~ /^\d+$/ ) {
                        $slice_index = $name_or_idx;
                        my $sep =
                          ( defined $disk_scheme && $disk_scheme =~ /GPT/i )
                          ? 'p'
                          : 's';
                        $slice_devname = $disk . $sep . $slice_index;
                    }
                    else {
                        # Fallback: use as provided
                        $slice_devname = $name_or_idx;

                        # Try to extract index from suffix if possible
                        ($slice_index) = ( $slice_devname =~ /(?:p|s)(\d+)$/ );
                        $slice_index ||= $name_or_idx;
                    }
                    my $slice_device = "/dev/$slice_devname";

                    my $slice = {
                        'number'     => $slice_index,
                        'startblock' => $start,
                        'blocks'     => $num_blocks,
                        'size'       => $num_blocks * $sectorsz,
                        'type'       => $slice_type,
                        'device'     => $slice_device,
                        'parts'      => []
                    };
                    $slice->{'used'} = $mount_info->{$slice_device};
                    $slice->{'active'} = $line =~ /\[[^\]]*\bactive\b/i ? 1 : 0
                      if $disk_scheme eq 'MBR';
                    $slice->{'active'} = 1 if $disk_scheme eq 'GPT'
                      && $line =~ /\[[^\]]*\b(?:bootme|bootonce|bootfailed)\b/i;

                    my $gpart_slice_out = _provider_table( $tables, $slice_devname );
                    my @slice_lines = split( /\n/, $gpart_slice_out );
                    my $in_slice    = 0;
                    my $slice_scheme;
                    foreach my $slice_line (@slice_lines) {
                        if ( $slice_line =~ /^=>.*?\s+\Q$slice_devname\E\s+(\S+)/ ) {
                            $in_slice     = 1;
                            $slice_scheme = $slice->{'scheme'} = $1;    # e.g., BSD, GPT
                            $slice->{'free'} = [];
                            $slice->{'corrupt'} = 1 if $slice_line =~ /\[CORRUPT\]/;
                            next;
                        }
                        if (    $in_slice
                            and $slice_line =~
                            /^\s+(\d+)\s+(\d+)\s+(\S+)\s+(\S+)/ )
                        {
                            my (
                                $p_start,          $p_blocks,
                                $part_idx_or_name, $raw_ptype
                            ) = ( $1, $2, $3, $4 );
                            if ( $part_idx_or_name eq '-' && $raw_ptype eq 'free' ) {
                                push @{ $slice->{'free'} }, [ $p_start, $p_start + $p_blocks ];
                                next;
                            }
                            next
                              if ( $part_idx_or_name eq '-'
                                or $raw_ptype eq 'free' );
                            my $part_type =
                              ( $raw_ptype eq '-' and $part_idx_or_name ne '-' )
                              ? "freebsd-ufs"
                              : $raw_ptype;

         # For BSD disklabel, third column is index (1-based), convert to letter
                            my ( $part_letter, $part_device );
                            if (   $slice_scheme
                                && $slice_scheme     =~ /BSD/i
                                && $part_idx_or_name =~ /^\d+$/ )
                            {
                                my $idx = int($part_idx_or_name);
                                $part_letter = chr( ord('a') + $idx - 1 )
                                  ;    # 1 -> 'a', 2 -> 'b', etc.
                                $part_device = $slice_device . $part_letter;
                            }
                            else {
                                # For other schemes or if already a name
                                $part_device = "/dev/$part_idx_or_name";
                                $part_letter = substr( $part_idx_or_name, -1 );
                            }
                            my $part = {
                                'letter'     => $part_letter,
                                'startblock' => $p_start,
                                'blocks'     => $p_blocks,
                                'size'       => $p_blocks * $sectorsz,
                                'type'       => $part_type,
                                'device'     => $part_device,
                            };
                            $part->{'used'} = $mount_info->{$part_device};
                            push( @{ $slice->{'parts'} }, $part );
                        }
                    }
                    push( @{ $diskinfo->{'slices'} }, $slice );
                }
            }
        }
        else {
            # FreeBSD fdisk -s prints index, start, length, type and flags.
            if ( has_command("fdisk") ) {
                my $fdisk_out = backquote_command(
                    "fdisk -s " . quote_path($disk_device) . " 2>/dev/null" );
                my $rows = $? ? undef : _fdisk_summary($fdisk_out, $diskinfo);
                if ($rows) {
                    $diskinfo->{'scheme'} = 'MBR';
                    foreach my $slice (@$rows) {
                        my $slice_device = $disk_device . "s$slice->{number}";
                        $slice->{'device'} = $slice_device;
                        $slice->{'size'} = $slice->{'blocks'} * $sectorsz;
                        $slice->{'used'} = $mount_info->{$slice_device};
                        $slice->{parts} = [];
                        if ($slice->{type} eq 'a5') {
                            my ($label, $err) = _disklabel_read($slice_device);
                            if (!$err) {
                                $slice->{scheme} = 'BSD';
                                $slice->{parts} = _disklabel_parts(
                                    $label, $slice_device, $sectorsz, $mount_info);
                            }
                            elsif ($err !~ /:\s*no valid label found\s*\z/i) {
                                # An unreadable child table must not look like free space.
                                $slice->{corrupt} = 1;
                            }
                        }
                        push( @{ $diskinfo->{'slices'} }, $slice );
                    }
                    $diskinfo->{free} = _free_ranges(1, $diskinfo->{blocks}, $rows);
                }
                else {
                    $diskinfo->{corrupt} = 1;
                    $diskinfo->{fdisk_unreadable} = 1;
                }
            }
        }

        # If size was not determined, estimate from slices if available
        if ( !$diskinfo->{'size'} and @{ $diskinfo->{'slices'} } ) {
            my $total_size = 0;
            $total_size += $_->{'size'} for @{ $diskinfo->{'slices'} };
            if ( $total_size > 0 ) {
                $diskinfo->{estimated_size} = 1;
                $diskinfo->{'size'} = $total_size;
                $diskinfo->{'blocks'} =
                  int( $total_size / ( $diskinfo->{'sectorsize'} || 512 ) );
            }
        }

        # Finally, add this disk (dummy size set if necessary)
        if ( $diskinfo->{'size'} or -e $disk_device ) {
            $diskinfo->{'size'}   = $diskinfo->{'size'}   || 0;
            $diskinfo->{'blocks'} = $diskinfo->{'blocks'} || 0;
            push( @results, $diskinfo );
        }
    }
    return @results;
}

# check_fdisk()  unchanged
sub check_fdisk {
    if ( !has_command("fdisk") and !has_command("gpart") ) {
        return text('index_efdisk','fdisk','gpart');
    }
    return undef;
}

# is_using_gpart()
sub is_using_gpart {
    return has_command("gpart") ? 1 : 0;
}

# Describe the geometry only. Neither boundary proves why a gap was left
# there, or whether the preceding partition can grow into it.
sub disk_gap_note {
    my ($disk, $start, $size) = @_;
    my $limit = $start + $size;
    return $text{'gap_at_end'} if $disk->{'end_exclusive'} && $limit == $disk->{'end_exclusive'};
    my $ss = $disk->{'sectorsize'};
    return '' unless $ss && $ss > 0 && 1048576 % $ss == 0;
    my $step = 1048576 / $ss;
    return $text{'gap_at_alignment'} if $size < $step && $limit % $step == 0;
    return '';
}

sub slice_gap_url {
    my ($free, $url, $entry) = @_;
    my ($start,$size) = @$entry{qw(start size)};
    return unless $free && $size >= 2 && _range_fits($free, $start, $size);
    my $end = $start + $size - 1;
    return "slice_form.cgi?device=$url&amp;new=1&amp;start=$start&amp;end=$end";
}

# One palette for the layout, its legend and the Extent column. Only
# these fixed values may reach the inline styles.
my %region_color = (efi=>'#2772bb', swap=>'#e3ac2a', ufs=>'#b74240', zfs=>'#7950ae',
                    free=>'#258251', reserved=>'#a5abb4', other=>'#247c8b');

sub disk_overview_style {
    return qq{<style>
.bsd-space {min-width:10em;font-variant-numeric:tabular-nums;padding:.25em 0}
.bsd-space>span {display:flex;justify-content:space-between;gap:.8em;margin-bottom:.3em}
.bsd-space .ui_progress_track {height:.5em;border-radius:.25em}
.bsd-space .ui_progress_bar {background:$region_color{free}!important}
.bsd-uses {display:flex;flex-wrap:wrap;gap:.3em .8em;align-items:center;overflow-wrap:anywhere}
.bsd-uses small {font-weight:600;white-space:nowrap}
</style>};
}

# Sum half-open gaps from the selected backend. BSD labels inside MBR
# slices have a separate address space and must not be added here.
sub disk_space_cell {
    my ($disk) = @_;
    my $total = $disk->{blocks};
    return '-' unless $total && $disk->{scheme} && $disk->{free} && $disk->{sectorsize}
        && !$disk->{estimated_sector} && !$disk->{estimated_size} && !$disk->{corrupt};
    my ($blocks,$largest,$previous) = (0,0,0);
    for my $range (@{$disk->{free}}) {
        my ($start,$end) = @$range;
        return '-' if $start < $previous || $end <= $start || $end > $total;
        my $length = $end - $start;
        $blocks += $length;
        $largest = $length if $length > $largest;
        $previous = $end;
    }
    my $pct = 100 * $blocks / $total;
    my $percent = $blocks && $pct < .1 ? '&lt;0.1%' : $pct > 99.9 && $blocks < $total
        ? '&gt;99.9%' : sprintf('%.1f%%',$pct);
    local $main::theme_forbid_nice_size = 1;
    my $tip = text('index_largest',nice_size($largest*$disk->{sectorsize}));
    $tip = html_strip($tip) if $tip =~ /</;
    my $size = nice_size($blocks*$disk->{sectorsize});
    $size = html_strip($size) if $size =~ /</;
    return '<div class="bsd-space" title="'.html_escape($tip).'"><span>'.html_escape($size).
           '<small>'.$percent.'</small></span>'.ui_progress($pct,
               {small=>1,state=>'success',label=>$text{disk_unallocated}}).'</div>';
}

# Reuse the inventory and the request's ZFS snapshot. Never run filesystem
# or SMART probes just to populate the overview.
sub disk_usage_cell {
    my ($disk,$members) = @_;
    my (%seen,@items);
    my @slices = @{$disk->{slices} || []};
    for my $part ($disk,@slices,map { @{$_->{parts} || []} } @slices) {
        my $m = $members->{$part->{device}};
        my $item;
        if ($m && $m->{ambiguous}) {
            $item = '<strong class="text-warning">'.html_escape($text{zfs_ambiguous}).'</strong>';
        }
        elsif ($m) {
            my $health = $m->{health} || $text{status_unknown};
            my $state = $m->{state} || $text{status_unknown};
            my $label = $health eq $state ? $health : "$health / $state";
            my $tone = $label eq 'ONLINE' ? 'success' : 'warning';
            $item = 'ZFS '.html_escape($m->{pool}).' <small class="text-'.$tone.'">'.html_escape($label).'</small>';
        }
        elsif (length($part->{used} // '')) {
            $item = html_escape($part->{used} eq 'swap' ? $text{disk_swap} : $part->{used});
        }
        push @items,"<span>$item</span>" if defined $item && !$seen{$item}++;
    }
    return @items ? '<div class="bsd-uses">'.join('',@items).'</div>' : '-';
}

sub disk_region_kind {
    my ($entry, $slice) = @_;
    return 'free' if ($entry->{type} // '') eq 'free';
    # A probe that found no filesystem also overrides the declared type.
    if (exists $entry->{detected_fs}) {
        my $fs = $entry->{detected_fs} // '';
        return $fs =~ /\A(?:ufs|zfs)\z/ ? $fs : 'other';
    }
    my $type = partition_type_key($entry->{part_type} || ($slice || $entry)->{type} || '');
    return 'swap' if $type =~ /swap/i;
    return 'ufs' if $type eq 'freebsd-ufs' || $type eq '4.2BSD';
    return 'zfs' if $type eq 'freebsd-zfs';
    return 'efi' if $type eq 'efi';
    return 'other';
}

sub disk_map {
    my ($disk, $entries, $url, $free) = @_;
    my $total = $disk->{'blocks'} || $disk->{'end_exclusive'} || 0;
    return '' if !$total || !@$entries || $disk->{'corrupt'};
    my %by_index = map { $_->{'number'} => $_ } @{ $disk->{'slices'} || [] };
    my ($pos, @items) = (0);
    for my $e (sort { $a->{'start'} <=> $b->{'start'} } @$entries) {
        my ($start,$size) = @$e{qw(start size)};
        return '' if $start < $pos || !$size || $start + $size > $total;
        push @items, [$pos, $start-$pos, 'reserved'] if $start > $pos;
        my $part = $by_index{$e->{index} // ''};
        my $key = disk_region_kind($e, $part);
        if ($key eq 'free') {
            my $href = slice_gap_url($free, $url, $e);
            push @items, [$start,$size,$key,$href];
        }
        else {
            my $idx = $e->{'index'};
            return '' unless defined $idx && $idx =~ /\A[1-9]\d*\z/;
            my $name = $part->{'device'} || "#$idx";
            my $label = $e->{label} // '';
            $name .= " $label" if length($label) && $label ne '(null)' && $label ne '-'
                && $label ne disk_name($name);
            my $type = $part->{type} || $e->{part_type} || '';
            my $desc = $type ? get_type_description($type) : '';
            if ($e->{fs_display}) {
                my $fs = $e->{detected_fs};
                $desc .= ' / '.$text{fs_not_recognized} if defined $fs && $fs eq '';
                if ($fs && $type ne "freebsd-$fs") {
                    $desc = $type =~ /\A(?:linux-data|ms-basic-data)\z/ || $fs eq 'exfat'
                        ? "$desc / $e->{fs_display}" : $e->{fs_display};
                }
                $desc .= ' / '.$text{zfs_ambiguous} if !defined $fs && $e->{ambiguous};
            }
            push @items, [$start,$size,$key,"edit_slice.cgi?device=$url&amp;slice=$idx",$name,$desc];
        }
        $pos = $start + $size;
    }
    push @items, [$pos,$total-$pos,'reserved'] if $pos < $total;
    # Give each region an equal share of 42% in enlarged mode. Flex
    # distributes the remaining 58% by block count in both directions.
    my $count = scalar @items;
    my ($bar, $legend) = ('','');
    # The same value is used in text and attributes. Request plain text
    # before escaping it, even if the theme normally wraps sizes in HTML.
    local $main::theme_forbid_nice_size = 1;
    for my $item (@items) {
        my ($start,$size,$key,$link,$name,$fs_display) = @$item;
        my $kind = $fs_display || $text{"map_$key"};
        my $caption = $name ? "$name ($kind)" : $kind;
        my $bytes = nice_size($size * $disk->{'sectorsize'});
        $bytes = html_strip($bytes) if $bytes =~ /</;
        my $note = $key eq 'free' ? disk_gap_note($disk, $start, $size) : '';
        my $tip = html_escape(join(' | ', $caption, $bytes,
            "$text{'part_start'} $start", "$text{'part_end'} " . ($start+$size-1),
            ($note ? ($note) : ())));
        my $tag = $link ? 'a' : 'span';
        my $attr = $link ? " href='$link'" : '';
        my $color = $region_color{$key};
        $bar .= qq{<$tag$attr style="flex-grow:$size;background:$color" title="$tip" aria-label="$tip"></$tag>};
        $legend .= qq{<$tag$attr title="$tip"><i style="background:$color"></i>}
          . html_escape("$caption · $bytes") . "</$tag>";
    }
    return <<HTML;
<style>
.bsd-map {margin:.8em 0;min-width:0;display:flex;flex-wrap:wrap;align-items:center;column-gap:1em}
.bsd-map .bsd-hint {flex:1 1 32em;min-width:0}
.bsd-map .bsd-legend {width:100%}
.bsd-map .bsd-track {display:flex;width:100%;margin:.4em 0;height:2.1em;border-radius:4px;overflow:hidden}
.bsd-map .bsd-track>* {flex-basis:var(--bsd-share);min-width:0;padding:0;margin:0;box-shadow:inset -1px 0 rgba(255,255,255,.55)}
.bsd-map .bsd-track a:hover,.bsd-map .bsd-track a:focus {box-shadow:inset 0 0 0 3px #111}
.bsd-map .bsd-scale[aria-pressed="true"]~.bsd-track>* {flex-basis:0}
.bsd-map .bsd-scale[aria-pressed="false"]~.bsd-hint .bsd-proportional,
.bsd-map .bsd-scale[aria-pressed="true"]~.bsd-hint .bsd-enlarged,
.bsd-map .bsd-scale[aria-pressed="false"] .bsd-proportional,
.bsd-map .bsd-scale[aria-pressed="true"] .bsd-enlarged {display:none}
.bsd-map .bsd-scale:focus-visible {outline:2px solid currentColor;outline-offset:2px}
.bsd-map .bsd-legend {display:flex;flex-wrap:wrap;gap:.3em 1.2em;font-size:.94em}
.bsd-map .bsd-legend>* {min-width:0;overflow-wrap:anywhere;white-space:normal}
.bsd-map i {display:inline-block;width:.8em;height:.8em;border-radius:2px;margin-right:.35em}
</style>
<section class="bsd-map">
<button type="button" class="btn btn-default btn-sm bsd-scale" aria-pressed="false"
 onclick="this.setAttribute('aria-pressed',this.getAttribute('aria-pressed')!=='true')">
<span class="bsd-enlarged">$text{'map_title'}</span>
<span class="bsd-proportional">$text{'map_proportional'}</span>
</button><small class="bsd-hint" aria-live="polite">
<span class="bsd-enlarged">$text{'map_hint_enlarged'}</span>
<span class="bsd-proportional">$text{'map_hint_proportional'}</span>
$text{'map_hint'}</small>
<div class="bsd-track" style="--bsd-share:calc(42% / $count)">$bar</div>
<div class="bsd-legend">$legend</div></section>
HTML
}

# Emit with the table so partial page loads do not need the document head.
sub disk_extent_style {
    return <<'HTML';
<style>
.bsdfdisk_extent .ui_progress_track {
    min-height: 1em;
    min-height: 0.8lh;
}
.bsdfdisk_extent .ui_progress_bar:first-child { flex-shrink: 1; }
.bsdfdisk_extent .ui_progress_bar:last-child {
    min-width: 0.2em;
    background: var(--bsd-extent-color) !important;
}
</style>
HTML
}

# Draw a zero-based block range. Only the marker is enlarged, never the data.
sub disk_extent {
    my ( $start, $size, $total, $kind ) = @_;
    return "" unless defined $start && $total && $total > 0
      && $size && $size > 0 && $start >= 0 && $start < $total;

    # ui_progress rounds each segment independently to tenths of a percent.
    # Use the same units so their sum cannot overflow the right edge.
    my $offset = int( 1000 * $start / $total + 0.5 );
    my $width  = int( 1000 * $size / $total + 0.5 );
    $width  = 10 if $width < 10;    # At least 1% for a non-empty range
    $width  = 1000 if $width > 1000;
    $offset = 1000 - $width if $offset + $width > 1000;

    my $color = $region_color{$kind} || $region_color{other};
    my $state = $kind eq 'free' ? 'success' : 'info';
    my $bar = ui_progress( undef, {
        'small' => 1,
        'segments' => [
            { 'pct' => $offset / 10, 'empty' => 1 },
            { 'pct' => $width / 10, 'state' => $state },
        ],
    } );
    return "<div class='bsdfdisk_extent' style='--bsd-extent-color:$color'>$bar</div>";
}

# disk_name(device) extracts name from /dev/device
sub disk_name {
    my ($device) = @_;
    $device =~ s/^\/dev\///;
    return $device;
}

# slice_name(slice)
sub slice_name {
    my ($slice) = @_;
    if ( $slice->{'device'} =~ /\/dev\/(\S+)/ ) {
        return $1;
    }
    return $slice->{'number'};
}

# slice_number(slice)
sub slice_number {
    my ($slice) = @_;
    if ( $slice->{'device'} =~ /\/dev\/\S+s(\d+)/ ) {
        return $1;
    }
    if ( $slice->{'device'} =~ /\/dev\/\S+p(\d+)/ ) {
        return $1;
    }
    return $slice->{'number'};
}

sub _safe_uint {
    my ($v) = @_;
    return undef unless defined $v;
    return undef unless $v =~ /\A[0-9]+\z/;
    return int($v);
}

sub _safe_letter {
    my ($v) = @_;
    return undef unless defined $v;
    return undef unless $v =~ /\A[a-z]\z/i;
    return lc($v);
}

# Never infer writable gaps from a partial summary or a GPT protective MBR.
sub _fdisk_summary {
    my ($out, $disk) = @_;
    return unless defined $out && $disk->{blocks};
    my ($prefix, $rows) = split /^\h*Part\h+Start\h+Size\h+Type\h+Flags\h*$/m, $out, 2;
    return unless defined $rows;
    my (@slices, %seen);
    for my $line (split /\n/, $rows) {
        next unless $line =~ /\S/;
        return unless $line =~ /^\h*([1-4]):\h+(\d+)\h+(\d+)\h+0x([a-f0-9]{1,2})\h+0x([a-f0-9]{1,2})\h*$/i;
        my ($n, $start, $size, $type, $flag) = ($1, $2, $3, hex($4), hex($5));
        return if $seen{$n}++ || !$type || $type == 0xee || ($flag != 0 && $flag != 0x80) || !$start || !$size
          || $start + $size > $disk->{blocks};
        return if grep { $_->{startblock} < $start + $size
                      && $start < $_->{startblock} + $_->{blocks} } @slices;
        push @slices, { number => $n, startblock => $start, blocks => $size,
                        type => sprintf('%x', $type), active => ($flag & 0x80) ? 1 : 0 };
    }
    if ($prefix =~ /(\d+)\h+cyl\h+(\d+)\h+hd\h+(\d+)\h+sec\s*$/ && $2 && $3) {
        @$disk{qw(cylinders heads sectors)} = ($1, $2, $3);
    }
    return \@slices;
}

# Webmin's fdisk module can also supply parted names. Request only MBR
# tags and keep the empty slot (deletion) out of both type selectors.
sub fdisk_slice_tags {
    local $fdisk::has_parted = 0;
    return grep { /\A[0-9a-f]{1,2}\z/ && hex($_) && hex($_) != 0xee } fdisk::list_tags();
}

sub _fdisk_type_code {
    my ($t) = @_;
    return undef unless defined $t;
    # Webmin tags are hexadecimal even when they contain only digits.
    return hex($1) if $t =~ /\A(?:0x)?([0-9a-f]{1,2})\z/i;
    return int($t) if $t =~ /\A[1-9][0-9]{2}\z/ && $t <= 255;
    return undef;
}

sub _fdisk_apply_config {
    my ( $disk_device, $config_text ) = @_;
    return $text{disk_edevice} unless defined $disk_device;
    return $text{fdisk_config} unless defined $config_text;

    my $tmp = &tempname();
    my $fh;
    if ( !open( $fh, ">", $tmp ) ) {
        return $text{fdisk_config};
    }
    my $written = print $fh $config_text;
    unless ( close($fh) && $written ) {
        unlink($tmp);
        return $text{fdisk_config};
    }

    # FreeBSD fdisk can silently round a requested start or length. Check
    # the proposed DOS entry in test mode before writing the same file.
    my $cmd = "fdisk -f " . quote_path($tmp) . " -v";
    my $target = quote_path($disk_device) . " 2>&1";
    my $trial = backquote_command("$cmd -t $target");
    my $status = $?;
    my ($n, $type, $start, $size) = $config_text =~ /^p ([1-4]) (\d+) (\d+) (\d+)$/m;
    my $flag = $config_text =~ /^a [1-4]$/m ? '80' : '0';
    my $match = defined $n && defined $trial && ($type
        ? $trial =~ /^\h*$n:\h+sysid\h+$type\b[^\n]*\n\h+start\h+$start,\h+size\h+$size\b[^\n]*,\h+flag\h+(?:0x)?0*$flag\b/m
        : $trial =~ /^\h*$n:\h+<UNUSED>\h*$/m);
    if ($status || !$match) {
        unlink($tmp);
        return $status && $trial ? $trial : $text{'fdisk_egeometry'};
    }
    my $out = backquote_command("$cmd $target");
    my $failed = $?;
    unlink($tmp);
    return $failed || !defined $out ? ($out || $text{write_failed}) : undef;
}

sub _disklabel_cmd {
    return "bsdlabel"  if has_command("bsdlabel");
    return "disklabel" if has_command("disklabel");
    return undef;
}

sub _disklabel_parts {
    my ( $label, $device, $sectorsz, $mounts ) = @_;
    my @parts;
    foreach my $line ( split /\n/, $label ) {
        next unless $line =~ /^\s*([a-h]):\s+(\d+)\s+(\d+)\s+(\S+)/;
        my ( $letter, $blocks, $offset, $type ) = ($1, $2, $3, $4);
        next if $letter eq 'c' || !$blocks;
        my $provider = "$device$letter";
        push @parts, {
            letter => $letter, startblock => $offset, blocks => $blocks,
            size => $blocks * $sectorsz, type => $type, device => $provider,
            used => $mounts->{$provider},
        };
    }
    return \@parts;
}

sub _disklabel_read {
    my ($device) = @_;
    return ( undef, $text{disk_edevice} ) unless defined $device;
    my $cmd = _disklabel_cmd();
    return ( undef, $text{fdisk_label_tool} ) unless $cmd;
    my $out = backquote_command( "$cmd " . quote_path($device) . " 2>&1" );
    return ( undef, $out || $text{fdisk_label_read} ) if $? || $out !~ /\S/;
    return ( $out, undef );
}

sub _disklabel_write_default {
    my ($device) = @_;
    return $text{disk_edevice} unless defined $device;
    my $cmd = _disklabel_cmd();
    return $text{fdisk_label_tool} unless $cmd;
    my $out = backquote_command( "$cmd -w " . quote_path($device) . " 2>&1" );
    return ($?) ? ($out || $text{fdisk_label_write}) : undef;
}

sub _disklabel_restore {
    my ( $device, $label_text ) = @_;
    return $text{disk_edevice} unless defined $device;
    return $text{fdisk_config} unless defined $label_text;
    my $cmd = _disklabel_cmd();
    return $text{fdisk_label_tool} unless $cmd;

    my $tmp = &tempname();
    my $fh;
    if ( !open( $fh, ">", $tmp ) ) {
        return $text{fdisk_config};
    }
    my $written = print $fh $label_text;
    unless ( close($fh) && $written ) {
        unlink($tmp);
        return $text{fdisk_config};
    }

    my $out = backquote_command(
        "$cmd -R " . quote_path($device) . " " . quote_path($tmp) . " 2>&1"
    );
    my $failed = $?;
    unlink($tmp);
    return $failed ? ($out || $text{fdisk_label_write}) : undef;
}

sub _disklabel_update_partition_line {
    my (%args) = @_;
    my $label_text = $args{'label_text'};
    my $letter     = _safe_letter( $args{'letter'} );
    my $size       = $args{'size'};
    my $offset     = $args{'offset'};
    my $fstype     = $args{'fstype'};

    return undef unless defined $label_text;
    return undef unless defined $letter;
    return undef unless defined $size;
    return undef unless defined $offset;
    return undef unless defined $fstype;

    my @lines = split( /\n/, $label_text, -1 );
    my $found = 0;
    my $insert_at;
    for ( my $i = 0 ; $i < @lines ; $i++ ) {
        if ( !defined $insert_at
            && $lines[$i] =~ /^\s*#\s*size\s+offset\s+fstype\b/i )
        {
            $insert_at = $i + 1;
        }
        if ( $lines[$i] =~ /^(\s*)([a-h]):\s+(\S+)\s+(\S+)\s+(\S+)/i ) {
            my $indent = $1 // '';
            my $l      = lc($2);
            if ( $l eq $letter ) {
                $lines[$i] = $indent . $letter . ": $size $offset $fstype";
                $found = 1;
                last;
            }
        }
    }
    if ( !$found ) {
        my $newline = "  $letter: $size $offset $fstype";
        if ( defined $insert_at ) {
            splice( @lines, $insert_at, 0, $newline );
        }
        else {
            push( @lines, $newline );
        }
    }
    return join( "\n", @lines );
}

#---------------------------------------------------------------------
# Internally use [start, limit) so adjacent partitions never overlap.
# The reserved BSD 'c' entry describes the whole slice.
sub _free_ranges {
    my ( $start, $limit, $items ) = @_;
    my @free;
    foreach my $p ( sort { $a->{'startblock'} <=> $b->{'startblock'} } @$items ) {
        next if ( $p->{'letter'} || '' ) eq 'c' || !$p->{'blocks'};
        my $left = $p->{'startblock'};
        my $right = $left + $p->{'blocks'};
        return [] if $left < 0 || $right > $limit;
        push @free, [ $start, $left ] if $left > $start;
        $start = $right if $right > $start;
    }
    push @free, [ $start, $limit ] if $start < $limit;
    return \@free;
}

sub slice_free_ranges {
    my ($disk) = @_;
    if ( is_using_gpart() ) {
        return [] if $disk->{'corrupt'};
        return $disk->{'free'} || [];
    }
    return [] if $disk->{corrupt} || ( $disk->{'scheme'} || '' ) ne 'MBR';
    my $gaps = _free_ranges( 1, $disk->{'blocks'}, $disk->{'slices'} );
    # Match the track start and cylinder end used by FreeBSD fdisk -f,
    # including when the user selects the maximum available length.
    if ($disk->{sectors} && $disk->{heads}) {
        my $track = $disk->{sectors};
        my $cylinder = $track * $disk->{heads};
        for my $gap (@$gaps) {
            $gap->[0] += ($track - $gap->[0] % $track) % $track;
            $gap->[1] -= $gap->[1] % $cylinder;
        }
    }
    return [ grep { $_->[0] < $_->[1] } @$gaps ];
}

sub partition_free_ranges {
    my ($slice) = @_;
    return [] if $slice->{'corrupt'};
    return $slice->{'free'} if defined $slice->{'free'};
    # Legacy bsdlabel reserves the first 16 sectors for bootstrap code.
    return _free_ranges( is_using_gpart() ? 0 : 16,
        $slice->{'blocks'}, $slice->{'parts'} || [] );
}

# Use the actual contiguous gaps reported by gpart, in the coordinates
# of the containing table (relative to the slice for a BSD label).
sub adjacent_space {
    my ( $parent, $target ) = @_;
    my ( $before, $after ) = ( 0, 0 );
    my $start = $target->{'startblock'};
    my $limit = $start + $target->{'blocks'};
    foreach my $gap ( @{ $parent->{'free'} || [] } ) {
        my ($lo, $hi) = @$gap;
        $before = $hi - $lo if $hi == $start;
        $after  = $hi - $lo if $lo == $limit;
    }
    return ( $before, $after );
}

sub adjacent_space_rows {
    my ( $disk, $parent, $target ) = @_;
    return '' if $disk->{'corrupt'} || $parent->{'corrupt'} || !$parent->{'free'};
    my ( $before, $after ) = adjacent_space($parent, $target);
    my $ss = $disk->{'sectorsize'};
    return ui_table_row( $text{'grow_before'}, $before ? safe_nice_size($before * $ss) : '0' )
         . ui_table_row( $text{'grow_after'}, $after ? safe_nice_size($after * $ss) : '0' );
}

# Webmin themes may open the initial form through GET navigation.
# All subsequent stages, including confirmation, require POST.
sub growth_request_method {
    my ($stage) = @_;
    my $method = $ENV{REQUEST_METHOD} // '';
    return $method eq 'POST' || ($method eq 'GET' && $stage eq '');
}

# Resolve the selected device from a fresh disk list.
sub growth_request_objects {
    my ($input) = @_;
    ($input->{'device'} // '') =~ m{\A/dev/[a-z]+[0-9]+\z} or disk_error($text{'disk_edevice'});
    ($input->{'slice'} // '') =~ /\A[1-9][0-9]*\z/ or disk_error($text{'slice_egone'});
    my ($disk) = grep { $_->{'device'} eq $input->{'device'} } list_disks_partitions()
      or disk_error($text{'disk_egone'});
    my ($slice) = grep { $_->{'number'} eq $input->{'slice'} } @{ $disk->{'slices'} }
      or disk_error($text{'slice_egone'});
    my $part;
    if (exists $input->{'part'}) {
        ($input->{'part'} // '') =~ /\A[abdefgh]\z/ or disk_error($text{'part_egone'});
        ($part) = grep { $_->{'letter'} eq $input->{'part'} } @{ $slice->{'parts'} }
          or disk_error($text{'part_egone'});
    }
    return ($disk, $slice, $part);
}

# Filesystem expansion can still be possible after the last gap is consumed.
sub growth_partition {
    my ( $disk, $slice, $part ) = @_;
    return unless is_using_gpart() && !$disk->{'corrupt'} && !$slice->{'corrupt'};
    my ( $parent, $target, $idx );
    if ($part) {
        return unless can_initialize_slice($disk, $slice)
          && ( $slice->{'scheme'} || '' ) eq 'BSD'
          && $part->{'letter'} =~ /\A[abdefgh]\z/;
        ( $parent, $target ) = ( $slice, $part );
        $idx = ord($part->{'letter'}) - ord('a') + 1;
    }
    else {
        return unless ( $disk->{'scheme'} || '' ) eq 'GPT'
          && !$slice->{'scheme'} && !@{ $slice->{'parts'} || [] };
        ( $parent, $target ) = ( $disk, $slice );
        $idx = _safe_uint($slice->{'number'});
    }
    return unless $idx && $target->{'blocks'} && !$target->{'active'};
    return {
        parent => disk_name($parent->{'device'}), index => $idx,
        target => $target,
        scheme => $parent->{'scheme'}, sectorsize => $disk->{'sectorsize'},
    };
}

# Growth only. Keep the start fixed and never consume a gap before the target.
sub growth_target {
    my ( $disk, $slice, $part, $pool, $candidate ) = @_;
    my $plan = growth_partition(@_) or return;
    my $target = $plan->{'target'};
    my $zfs = !$part && $target->{'type'} eq 'freebsd-zfs' && $pool && !$pool->{'group'};
    my $empty_zfs = !$part && !$pool && $target->{type} eq 'freebsd-zfs'
        && $candidate && $candidate->{empty} && $candidate->{uuid} && $candidate->{action} eq 'create';
    return if $target->{'used'} && !$zfs;
    return unless $zfs || $empty_zfs || $target->{'type'} eq 'freebsd-ufs'
      || ( !$part && $target->{'type'} =~ /\A(?:linux-data|ms-basic-data)\z/ );
    my ( undef, $after ) = adjacent_space($part ? $slice : $disk, $target);
    return unless $after > 0;
    $plan->{'max'} = $target->{'blocks'} + $after;
    $plan->{empty_zfs} = $candidate->{uuid} if $empty_zfs;
    return $plan;
}

# Check the named provider, not the ordinal in the "Providers" list.
# The ordinal can differ from the actual partition index.
sub checked_provider {
    my ( $plan, $blocks, $allow_active ) = @_;
    my $target = $plan->{'target'};
    my $name = disk_name($target->{'device'});
    my $parent = $plan->{'parent'};
    my $out = disk_read( 'gpart list ' . quote_path($parent) . ' 2>/dev/null' );
    return if $? || !$out;
    my ($header, $providers) = split /^Providers:\s*$/m, $out, 2;
    return unless defined $providers
      && $header =~ /^Geom name:\s*\Q$parent\E\s*$/m
      && $header =~ /^scheme:\s*\Q$plan->{'scheme'}\E\s*$/m
      && $header =~ /^state:\s*OK\s*$/m
      && $header =~ /^modified:\s*false\s*$/m;
    my %info;
    my $found;
    foreach my $line (split /\n/, $providers) {
        last if $line =~ /^Consumers:/;
        if ($line =~ /^\s*\d+\.\s+Name:\s+(\S+)/) {
            last if $found;
            $found = $1 eq $name;
        }
        elsif ($found && $line =~ /^\s+label:\s*(.*?)\s*$/i) {
            $info{'label'} = $1 eq '(null)' ? '' : $1;
        }
        elsif ($found && $line =~ /^\s+(\w+):\s+(\S+)/) {
            my ($key, $value) = (lc $1, $2);
            return if $key eq 'attrib' && $value =~ /\A(?:bootme|bootonce|bootfailed)\z/i;
            return if $key eq 'attrib' && $value eq 'active' && !$allow_active;
            $info{$key} = $value;
        }
    }
    my %expected = (
        index => $plan->{'index'}, type => $target->{'type'},
        start => $target->{'startblock'}, end => $target->{'startblock'} + $blocks - 1,
        sectorsize => $plan->{'sectorsize'}, mediasize => $blocks * $plan->{'sectorsize'},
    );
    foreach my $key (keys %expected) {
        return unless defined $info{$key} && $info{$key} eq $expected{$key};
    }
    return if $plan->{'scheme'} eq 'GPT' && !$info{'rawuuid'};
    return \%info;
}

sub growth_provider {
    my ($plan, $blocks) = @_;
    my $info = checked_provider($plan, $blocks) or return;
    # An unused GPT ZFS entry must still be the same idle provider.
    if ($plan->{empty_zfs}) {
        return unless ($info->{mode} // '') eq 'r0w0e0'
            && ($info->{rawuuid} // '') eq $plan->{empty_zfs};
    }
    elsif ($plan->{'target'}{'type'} eq 'freebsd-zfs') {
        return unless ($info->{'mode'} // '') =~ /\Ar[1-9]\d*w[1-9]\d*e\d+\z/;
    }
    else {
        return unless ($info->{'mode'} // '') eq 'r0w0e0';
    }
    return $info;
}

sub expansion_button {
    my ($kind, $hidden) = @_;
    return '' if $kind eq 'ufs' && !(has_command('growfs') && has_command('dumpfs'));
    return '' if $kind eq 'zfs' && !has_command('zpool');
    return disk_action('expand.cgi', $text{"expand_title_$kind"},
                          $text{"expand_desc_$kind"}, $hidden);
}

# Keep the result in the page even when the theme dismisses alert boxes.
# A zero expandsize by itself does not prove that the pool has grown.
sub zfs_capacity_notice {
    my ($current,$before) = @_;
    local $main::theme_forbid_nice_size = 1;
    my $summary = text('pool_capacity_now', $current->{name}, nice_size($current->{size}));
    my @details;
    if ($before && $current->{size} > $before->{size}) {
        push @details, text('pool_capacity_grew', nice_size($before->{size}),
                            nice_size($current->{size} - $before->{size}));
    }
    elsif ($before && $current->{group}) {
        push @details, $text{expand_wait};
    }
    elsif ($before) {
        push @details, $text{pool_capacity_unchanged};
    }
    if ($current->{extra}) {
        push @details, text('pool_capacity_pending', nice_size($current->{extra}), $current->{path});
    }
    else {
        push @details, $text{pool_capacity_none};
    }
    return '<p role="status"><strong>'.html_escape($summary).'</strong> '.
        html_escape(join(' ', @details)).'</p>';
}

# zfs_growth_info already checked the named tree (one leaf or a single
# mirror/RAID-Z group). Verify the same order again after reading GUIDs.
sub live_member_guid {
    my ($info) = @_;
    my $pool = $info->{name};
    my @paths = split /,/, $info->{members};
    my @selected = grep { $paths[$_] eq $info->{path} } 0..$#paths;
    return unless @selected == 1;
    local $ENV{LC_ALL} = 'C';
    my $guid;
    for my $mode ('-g','-P') {
        my $status = backquote_command("zpool status $mode ".quote_path($pool).' 2>/dev/null');
        return if $? || !$status || $status =~ /in progress|resilvering|suspended/i;
        return unless $status =~ /^\h*pool:\h+\Q$pool\E\h*$/m
            && $status =~ /^\h*state:\h+ONLINE\h*$/m;
        my ($table) = $status =~ /^\h*config:\s+NAME\h+STATE\h+READ\h+WRITE\h+CKSUM\s+
            (?:\Q$pool\E|\Q$info->{id}\E)\h+ONLINE\h+0\h+0\h+0\s+
            (.*?)^\h*errors:\h+No\h+known\h+data\h+errors\s*\z/msx;
        return unless $table;
        my @rows;
        for (grep { /\S/ } split /\n/,$table) {
            /^\h*(\S+)\h+ONLINE\h+0\h+0\h+0\h*$/ or return;
            push @rows,$1;
        }
        if ($info->{group}) {
            my $group = shift @rows;
            return unless $group eq $info->{group} || ($mode eq '-g' && $group =~ /^\d+$/);
        }
        return unless @rows == @paths;
        if ($mode eq '-g') {
            my %seen;
            return if grep { !/^[1-9]\d*$/ || $seen{$_}++ } @rows;
            $guid = $rows[$selected[0]];
        }
        else { return unless join(',',@rows) eq $info->{members} }
    }
    return $guid;
}

# The gap outside a partition says nothing about space inside its ZFS vdev.
# Use the same read-only probes as expand.cgi, which rechecks before writing.

sub online_zfs_target {
    my ($plan) = @_;
    delete $plan->{resize_error} if $plan;
    return unless $plan && $plan->{'target'}{'type'} eq 'freebsd-zfs'
      && has_command('zpool');
    local $ENV{'LC_ALL'} = 'C';
    my $target = $plan->{'target'};
    my $provider = growth_provider($plan, $target->{'blocks'})
        or return resize_blocked($plan, 'pool_gpart');
    $plan->{uuid} = $provider->{rawuuid};
    my $info = zfs_growth_info($target->{'device'},
        $target->{'blocks'} * $plan->{'sectorsize'}, $provider->{'rawuuid'}, $plan);
    return $info;
}

sub resize_blocked {
    my ($plan,$key,@args) = @_;
    $plan->{resize_error} = @args ? text($key,@args) : $text{$key} if $plan;
    return;
}

# Read all distinct labels. Never infer ownership from a historical path.
sub zfs_disk_label {
    my ($dev,$for_export) = @_;
    return unless has_command('zdb');
    my $out = backquote_command('zdb -l ' . quote_path($dev) . ' 2>/dev/null');
    my $rc = $?;
    return unless defined $out;
    return {empty=>1} if $rc == 512 && $out !~ /pool_guid:/;
    # After partition growth zdb can report the same configuration on
    # labels 0 and 1, but exit 1 because both end labels fail to unpack.
    # Only export may use this result, after checking the active pool.
    my $partial = 0;
    if ($rc || $out =~ /^\h*failed to /m) {
        return unless $for_export && ($rc == 256 || $rc == 0);
        my @failed = $out =~ /^\h*(failed to [^\r\n]*?)\h*$/mg;
        return unless @failed == 2 && $failed[0] eq 'failed to unpack label 2'
            && $failed[1] eq 'failed to unpack label 3';
        my @headers = $out =~ /^\h*LABEL\h+(\d+)\h*$/mg;
        return unless @headers == 1 && $headers[0] eq '0'
            && $out =~ /^\h*labels\h*=\h*0\h+1\h*$/m;
        my @ids = $out =~ /^\h*pool_guid:/mg;
        return unless @ids == 1;
        $partial = 1;
    }
    my $info;
    my %asizes;
    for my $block (split /^LABEL\s+\d+\s*$/m, $out) {
        next unless $block =~ /pool_guid:/;
        my ($name) = $block =~ /^\s*name:\s*'([a-zA-Z][a-zA-Z0-9_.:-]*)'\s*$/m;
        my ($id) = $block =~ /^\s*pool_guid:\s*(\d+)\s*$/m;
        my ($guid) = $block =~ /^\s*guid:\s*(\d+)\s*$/m;
        my ($host) = $block =~ /^\s*hostname:\s*'([^'\r\n]+)'/m;
        my ($asize) = $block =~ /^\s*asize:\s*(\d+)\s*$/m;
        $asizes{$asize // 0}=1;
        return unless $name && $id && $guid;
        return if $info && ($info->{id} ne $id || $info->{guid} ne $guid || $info->{name} ne $name);
        $info = {name=>$name,id=>$id,guid=>$guid,host=>$host // '-'};
    }
    ($info->{asize})=keys %asizes if $info && keys(%asizes)==1;
    $info->{partial} = 1 if $info && $partial;
    return $info;
}

# Read only the two exFAT boot regions on the verified GPT provider. Never
# use a path supplied by a form, or infer that a failed read means empty.
sub read_exfat_boot_regions {
    my ($dev,$ss) = @_;
    return unless $dev =~ m{\A/dev/[a-z]+[0-9]+p[1-9][0-9]*\z}
        && $ss =~ /\A(?:512|1024|2048|4096)\z/ && !-l $dev && -c $dev;
    open my $fh, '<:raw', $dev or return;
    my $length = 24 * $ss;
    my $count = sysread($fh, my $data, $length);
    close $fh;
    return unless defined $count && $count == $length;
    return $data;
}

# Microsoft exFAT specification, section 3.4. VolumeFlags and PercentInUse
# can change independently of the checksum and of the backup copy.
sub exfat_boot_checksum_ok {
    my ($region,$ss) = @_;
    my %shift = (512=>9,1024=>10,2048=>11,4096=>12);
    return 0 unless length($region) == 12*$ss && substr($region,3,8) eq 'EXFAT   '
        && substr($region,510,2) eq "\x55\xaa"
        && ord(substr($region,108,1)) == $shift{$ss};
    my $sum = 0;
    for my $i (0 .. 11*$ss-1) {
        next if $i == 106 || $i == 107 || $i == 112;
        $sum = ((($sum >> 1) | (($sum & 1) << 31)) + ord(substr($region,$i,1))) & 0xffffffff;
    }
    return substr($region,11*$ss) eq (pack('V',$sum) x ($ss/4));
}

# This diagnostic never certifies files or makes a partition safe to erase.
sub exfat_layout_state {
    my ($data,$ss,$blocks) = @_;
    return 'unknown' unless defined $data && $ss =~ /\A(?:512|1024|2048|4096)\z/
        && length($data) == 24*$ss && $blocks >= 24;
    my ($primary,$backup) = (substr($data,0,12*$ss),substr($data,12*$ss));
    return 'unknown' unless exfat_boot_checksum_ok($primary,$ss)
        && exfat_boot_checksum_ok($backup,$ss)
        && substr($primary,64,42) eq substr($backup,64,42)
        && substr($primary,108,4) eq substr($backup,108,4);
    my $length = unpack('Q<',substr($primary,72,8));
    return 'unknown' if $length < 24;
    return $length > $blocks ? 'oversize' : 'fits';
}

sub exfat_layout_message {
    my ($state) = @_;
    return ($state eq 'oversize' ? $text{exfat_oversize}
          : $state eq 'fits' ? $text{exfat_fits}
          : $state eq 'unreadable' ? $text{exfat_unreadable}
          : $text{exfat_unknown}) || $text{fs_unknown};
}

sub pool_replace_warning {
    my ($dev) = @_;
    return text('pool_replace_warn',$dev) || text('data_warn',$dev,'ZFS');
}

# Discover only on the selected partition. Match the pool GUID as a string.
sub zfs_pool_candidate {
    my ($disk,$slice,$create_only) = @_;
    local $ENV{'LC_ALL'} = 'C';
    return unless $slice->{type} eq 'freebsd-zfs' && has_command('zpool')
      && has_command('fstyp') && !is_boot_partition($slice,$disk->{mounts}) && !$slice->{used};
    my $provider = gpt_label_provider($disk,$slice) or return;
    return unless $provider->{mode} eq 'r0w0e0';
    my $dev = $slice->{device};
    my $label = zfs_disk_label($dev) or return;
    return if $create_only && !$label->{empty};
    my $q = quote_path($dev);
    my $fs = filesystem_signature($dev);
    return unless defined $fs;
    if ($label->{empty}) {
        if ($fs eq 'exfat') {
            # A reused extent is never eligible for the empty-slice shortcut.
            return if $create_only || !$provider->{rawuuid};
            my $data = read_exfat_boot_regions($dev,$disk->{sectorsize});
            $label->{layout} = defined $data
                ? exfat_layout_state($data,$disk->{sectorsize},$slice->{blocks}) : 'unreadable';
            require Digest::SHA;
            $label->{boot_digest} = Digest::SHA::sha256_hex($data) if defined $data;
            $label->{action} = 'replace_exfat';
            $label->{empty} = 0;
        } else {
            return unless $fs eq '';
            $label->{action} = 'create';
        }
    }
    else {
        return unless $fs eq 'zfs';
        my $out = backquote_command("zpool import -d $q 2>&1");
        return if $? || !$out;
        my @found = grep { /^\s*id:\s*\Q$label->{id}\E\s*$/m }
            split /(?=^[ \t]*pool:)/m, $out;
        return unless @found == 1;
        my $entry = $found[0];
        return unless $entry =~ /^\s*pool:\s*\Q$label->{name}\E\s*$/m
          && $entry =~ /^\s*state:\s*ONLINE\s*$/m;
        $label->{force} = $entry =~ /['\x60"]-f['\x60"]|last accessed by another system|potentially active/i ? 1 : 0;
        $label->{action} = 'import';
    }
    $label->{uuid} = $provider->{rawuuid};
    $label->{snapshot} = join '|', $dev, @$slice{qw(startblock blocks)}, $disk->{sectorsize},
        map { $label->{$_} // '' } qw(action uuid name id guid force host);
    $label->{snapshot} .= '|'.$label->{boot_digest} if $label->{boot_digest};
    return $label;
}

# bootfs also survives an export and an import on another host.
# A separate FAT ESP is normal on FreeBSD. Resolve its actual parent
# before accepting it, including when mounted by GPT label or UUID.
sub zfs_external_boot_pool {
    my ($pool,$plan,$info) = @_;
    my $out = backquote_command('mount -p 2>/dev/null');
    return resize_blocked($plan,'pool_mount_query') if $? || !$out;
    my ($root,$aliases);
    my %boot;
    for (split /\n/, $out) {
        next if /^\s*(?:#|$)/;
        my ($source,$path,$type) = split ' ';
        return resize_blocked($plan,'pool_mount_query') unless defined $type;
        if ($source =~ m{\A(?:/dev/zvol/)?\Q$pool\E(?:/|$)}
            && $path =~ m{\A/(?:usr|var|etc|home|root|tmp|bin|sbin|lib|libexec|dev|rescue)(?:/|$)}) {
            $info->{system_mount} = [$source,$path];
        }
        next unless $path eq '/' || $path =~ m{^/boot(?:/|$)};
        return resize_blocked($plan,'pool_mount_duplicate',$path) if exists $boot{$path};
        $boot{$path} = $source;
        if ($path eq '/boot/efi' && $type =~ /\Amsdos(?:fs)?\z/) {
            my $provider = $source;
            if ($source =~ m{^/dev/gpt(?:id)?/}) {
                $aliases ||= geom_partition_aliases();
                $provider = $aliases->{$source} // '';
            }
            my ($parent) = $provider =~ m{\A/dev/([a-z]+[0-9]+)p[1-9][0-9]*\z};
            return resize_blocked($plan,'pool_efi_unknown',$source) unless $parent;
            return resize_blocked($plan,'pool_efi_same',$source,$parent)
                if $parent eq $plan->{parent};
            $boot{$path} = "$source=$provider";
            next;
        }
        return resize_blocked($plan,'pool_mount_unknown',$source,$path,$type)
            unless $type eq 'zfs' && $source =~ m{^([A-Za-z][\w.:-]*)(?:/|$)};
        return resize_blocked($plan,'pool_boot',$source,$path) if $1 eq $pool;
        if ($path eq '/') {
            $root = $source;
        }
    }
    return resize_blocked($plan,'pool_root_missing') unless defined $root;
    $info->{boot_mounts} = join ',', map { "$_=$boot{$_}" } sort keys %boot;
    return $root;
}

sub zfs_partition_pool {
    my ($disk,$slice,$plan,$info,$for_export) = @_;
    $info ||= online_zfs_target($plan) or return;
    return resize_blocked($plan,'pool_group') if $info->{group};
    return resize_blocked($plan,'pool_boot_marked') if is_boot_partition($slice,$disk->{mounts});
    my $boot = backquote_command('zpool get -H -o value bootfs '.quote_path($info->{name}).' 2>/dev/null');
    return resize_blocked($plan,'pool_boot_query') if $? || !defined $boot || $boot !~ /\S/;
    chomp $boot;
    $info->{bootfs} = $boot;
    $info->{rootfs} = '-';
    $info->{boot_mounts} = '-';
    if ($boot ne '-') {
        return resize_blocked($plan,'pool_boot_query')
            unless $boot =~ m{\A\Q$info->{name}\E(?:/[\w.:-]+)*\z};
        $info->{rootfs} = zfs_external_boot_pool($info->{name},$plan,$info) or return;
    }
    my $label = zfs_disk_label($slice->{device},$for_export);
    return resize_blocked($plan,'pool_label_check') unless $label && !$label->{empty}
        && $label->{id} eq $info->{id}
        && (!$label->{partial} || $label->{name} eq $info->{name});
    $info->{partial_labels} = $label->{partial} ? 1 : 0;
    $info->{member_guid} = $label->{guid};
    $info->{asize} = $label->{asize};
    return $info;
}

# Export affects the entire pool. Require a single verified member and
# check the running system even when the pool has no configured bootfs.
sub zfs_export_target {
    my ($disk,$slice,$plan,$info) = @_;
    return unless $plan && has_command('zdb');
    $info ||= online_zfs_target($plan) or return;
    return if $info->{group};
    return unless $info->{member_guid} || zfs_partition_pool($disk,$slice,$plan,$info,1);
    if ($info->{bootfs} eq '-') {
        $info->{rootfs} = zfs_external_boot_pool($info->{name},$plan,$info) or return;
    }
    return resize_blocked($plan,'pool_boot',@{$info->{system_mount}}) if $info->{system_mount};
    $info->{snapshot} = join '|', @$slice{qw(device startblock blocks)},
        @$plan{qw(uuid sectorsize)}, @$info{qw(name id path member_guid bootfs rootfs boot_mounts partial_labels)};
    return $info;
}

# EXPANDSZ can still be "-" after a partition resize. Offer an explicit
# online -e attempt for a verified single disk. A 1 GiB margin avoids
# treating ordinary label/rounding overhead as expandable capacity.
sub zfs_expansion_retry {
    my ($disk,$slice,$plan,$info) = @_;
    return unless $info && !$info->{extra} && !$info->{group} && has_command('zdb');
    my $capacity=$slice->{blocks}*$plan->{sectorsize};
    my $margin=1024**3;
    return if $capacity-$info->{size} < $margin;
    my $verified=zfs_partition_pool($disk,$slice,$plan,$info) or return;
    return unless $verified->{asize} && $verified->{asize} >= $info->{size}
        && $capacity-$verified->{asize} >= $margin;
    return join '|', @$verified{qw(member_guid asize bootfs rootfs boot_mounts)};
}

# Read the UFS superblock. The size is in fragments, not disk sectors.
sub ufs_growth_info {
    my ($dev, $capacity) = @_;
    my $out = backquote_command('dumpfs -s ' . quote_path($dev) . ' 2>/dev/null');
    return if $? || !$out;
    my ($version) = $out =~ /^magic\s+\w+\s+\((UFS[12])\)/m;
    my ($id1, $id2) = $out =~ /\bid\s+\[\s*([a-f0-9]{8})\s+([a-f0-9]{8})\s*\]/i;
    my ($count) = $out =~ /^ncg\s+\d+\s+size\s+(\d+)\s+blocks\b/m;
    my ($frag) = $out =~ /^fsize\s+(\d+)\s+/m;
    return unless $version && $id1 && $id2 && $count && $frag
      && $out =~ /^cgrotor\b[^\n]*\bclean\s+1\s*$/m
      && $out !~ /^flags\b[^\n]*\b(?:unclean|needs-fsck-run|gjournal)\b/m;
    my $size = $count * $frag;
    return if $size > $capacity;
    my ($label) = $out =~ /^volname\t([^\t\r\n]*)\tswuid\b/m;
    return { name => $version, id => "$id1$id2", size => $size, label => $label,
             extra => $capacity - $capacity % $frag - $size };
}

# A label is usable only if GEOM reports its exact underlying provider.
sub geom_partition_aliases {
    my ($conflicts) = @_;
    return {} unless has_command('glabel');
    my $out = disk_read('glabel status -s 2>/dev/null');
    return {} if $?;
    my %aliases;
    for (split /\n/, $out // '') {
        next unless m{^\s*(?:/dev/)?((?:gpt(?:id)?|label)/[a-zA-Z0-9._+-]+)\s+\S+\s+(?:/dev/)?([a-z]+[0-9]+(?:p[0-9]+|s[0-9]+[a-h]?))\s*$};
        my ($path,$dev) = ("/dev/$1","/dev/$2");
        if ($conflicts && exists $aliases{$path}) {
            $conflicts->{$path}{$_} = 1 for grep { length } ($aliases{$path},$dev);
        }
        $aliases{$path} = exists $aliases{$path} ? '' : $dev;
    }
    return \%aliases;
}

# Verify one healthy data vdev. Multi-device pools report expansion per
# leaf, so a pool-wide size must never be treated as one partition's size.
sub zfs_growth_info {
    my ($dev, $capacity, $uuid, $plan) = @_;
    my %conflicts;
    my $aliases = geom_partition_aliases(\%conflicts);
    return resize_blocked($plan,'zfs_ambiguous') if grep { $_->{$dev} } values %conflicts;
    my %paths = ($dev=>1);
    for my $path (keys %$aliases) {
        next unless $aliases->{$path} eq $dev;
        # A GEOM label provider can reserve space at the end of the partition.
        next if $path =~ m{^/dev/label/};
        next if $path =~ m{/gptid/} && lc($path) ne '/dev/gptid/' . lc($uuid // '');
        $paths{$path} = 1;
    }
    my $out = backquote_command('zpool status -P 2>/dev/null');
    return resize_blocked($plan,'pool_status_check') if $? || !$out;
    my @matches;
    foreach my $section (split /(?=^[ \t]*pool:)/m, $out) {
        my ($pool) = $section =~ /^[ \t]*pool:\s+([A-Za-z][A-Za-z0-9_.:-]*)\s*$/m;
        next unless $pool && $section =~ /^\s*state:\s+ONLINE\s*$/m;
        next if $section =~ /in progress|resilvering|suspended/i;
        my ($table) = $section =~ /^\s*config:\s*(.*?)^\s*errors:\s*No known data errors\s*$/ms;
        next unless $table;
        my @rows = grep { /\S/ } split /\n/, $table;
        next unless @rows >= 3 && shift(@rows) =~ /^\s*NAME\s+STATE\s+READ\s+WRITE\s+CKSUM\s*$/
          && shift(@rows) =~ /^\s*\Q$pool\E\s+ONLINE\s+0\s+0\s+0\s*$/;
        my $group = '';
        if (@rows > 1) {
            my ($g,$parity) = shift(@rows) =~ /^\s*(mirror-\d+|raidz([123])-\d+)\s+ONLINE\s+0\s+0\s+0\s*$/;
            next unless $g && @rows > ($parity || 1);
            $group = $g;
        }
        my @leaves = map { m{^\s*(/dev/(?:gpt(?:id)?/)?[a-zA-Z0-9._+-]+)\s+ONLINE\s+0\s+0\s+0\s*$} } @rows;
        next unless @rows == @leaves;
        my %seen;
        next if grep { $seen{$_}++ } @leaves;
        my @selected = grep { $paths{$_} } @leaves;
        next unless @selected == 1;
        push @matches, [$pool, $selected[0], $group, join(',',@leaves)];
    }
    return resize_blocked($plan,'pool_status_check') unless @matches == 1;
    my ($name,$path,$group,$members) = @{ $matches[0] };
    my $props = backquote_command(
        'zpool list -Hp -o name,guid,health,readonly,size,expandsize,checkpoint '
        . quote_path($name) . ' 2>/dev/null');
    return resize_blocked($plan,'pool_properties') if $? || !$props;
    my ($guid,$readonly,$size,$extra,$checkpoint) = $props =~
      /\A\h*\Q$name\E\h+(\d+)\h+ONLINE\h+(on|off)\h+(\d+)\h+(\d+|-)\h+(\d+|-)\s*\z/;
    return resize_blocked($plan,'pool_properties') unless $guid && $size;
    return resize_blocked($plan,'pool_readonly') if $readonly eq 'on';
    return resize_blocked($plan,'pool_checkpoint') unless $checkpoint eq '-' || $checkpoint eq '0';
    if ($group) {
        my $list = backquote_command('zpool list -HpvP -o name,expandsize,health '
                                     . quote_path($name) . ' 2>/dev/null');
        return resize_blocked($plan,'pool_group') if $? || !$list;
        my @values = $list =~ /^[ \t]*\Q$path\E\t(\d+|-)\tONLINE[ \t]*$/mg;
        return resize_blocked($plan,'pool_group') unless @values == 1;
        $extra = $values[0];
    }
    $extra = 0 if $extra eq '-';
    return resize_blocked($plan,'pool_capacity') if $extra > $capacity
      || (!$group && $size + $extra > $capacity);
    return { name => $name, id => $guid, size => $size, extra => $extra,
             path => $path, group => $group, members => $members };
}

sub size_units {
    return (['blocks',$text{'size_blocks'}],map { [$_,$_] } qw(MiB GiB TiB));
}

# Convert to a whole sector without floating-point rounding near a boundary.
sub size_in_blocks {
    my ($value, $unit, $ss) = @_;
    return unless defined $value && $ss && $ss > 0;
    return $value =~ /\A[1-9][0-9]{0,18}\z/ ? $value : undef if $unit eq 'blocks';
    my %units = (MiB=>1048576, GiB=>1073741824, TiB=>1099511627776);
    return unless $units{$unit} && $value =~ /\A([0-9]{1,14})(?:[.,]([0-9]{1,3}))?\z/;
    my ($whole,$fraction) = ($1,$2 // '');
    require Math::BigInt;
    my $bytes = Math::BigInt->new($whole . $fraction)->bmul($units{$unit});
    my $scale = $ss * (10 ** length $fraction);
    my $blocks = $bytes->badd($scale-1)->bdiv($scale)->bstr();
    return $blocks =~ /\A[1-9][0-9]{0,18}\z/ ? $blocks : undef;
}

sub aligned_start {
    my ($start,$end,$ss,$offset) = @_;
    return $start unless $ss && 1048576 % $ss == 0;
    my $step = 1048576 / $ss;
    my $aligned = $start + (-($start + ($offset || 0)) % $step);
    return $aligned < $end ? $aligned : $start;
}

sub creation_size_row {
    my ($ss, $hint) = @_;
    return ui_table_row($text{'size_length'}, ui_textbox('length', '', 12) . ' ' .
      ui_select('unit','end', [['end',$text{'size_end'}], size_units(), ['max',$text{'size_max'}]])
      . '<br><small>' . text($hint || 'size_hint',$ss) . '</small>');
}

sub creation_end {
    my ($input, $ss, $free) = @_;
    my $unit = $input->{'unit'} // 'end';
    my $start = $input->{'start'};
    if ($unit eq 'end') {
        disk_error($text{'size_invalid'}) if length($input->{'length'} // '');
        return $input->{'end'};
    }
    if ($unit eq 'max') {
        foreach my $gap (@$free) {
            return $gap->[1]-1 if $start >= $gap->[0] && $start < $gap->[1];
        }
        disk_error($text{'nslice_eoccupied'});
    }
    my $len = size_in_blocks($input->{'length'},$unit,$ss) or disk_error($text{'size_invalid'});
    return $start + $len - 1;
}

# Prefer an explicitly selected gap, otherwise the largest usable gap.
# Both form fields are inclusive. Keep the existing two-block minimum.
sub default_block_range {
    my ( $free, $start, $end ) = @_;
    my $best;
    foreach my $gap (@$free) {
        my ($lo, $hi) = @$gap;
        next if $hi - $lo < 2;
        if ( defined $start || defined $end ) {
            my $left = $start // $lo;
            my $right = $end // ($hi - 1);
            return ( $left, $right )
              if $left =~ /\A[0-9]+\z/ && $right =~ /\A[0-9]+\z/
              && $lo <= $left && $left < $right && $right < $hi;
            next;
        }
        $best = $gap if !$best || $hi - $lo > $best->[1] - $best->[0];
    }
    return unless $best;
    return ( $best->[0], $best->[1] - 1 );
}

sub _range_fits {
    my ($free, $start, $length) = @_;
    foreach my $gap (@$free) {
        return 1 if $start >= $gap->[0] && $start + $length <= $gap->[1];
    }
    return 0;
}

# The edit pages and the forms must agree on both a free slot and usable
# sectors. gpart's free ranges already exclude the partition table itself.
sub mbr_slot_notice {
    my ($disk) = @_;
    return '' unless ($disk->{scheme} // '') eq 'MBR';
    my $count = scalar @{$disk->{slices}};
    return '<p role="status">'.html_escape(text('mbr_slots',$count)).
        ($count >= 4 ? ' <strong>'.html_escape($text{nslice_efull}).'</strong>' : '').'</p>';
}

sub new_slice_defaults {
    my ($disk, $start, $end) = @_;
    my $scheme = $disk->{'scheme'} // '';
    return { error => $text{'nslice_etable'} }
      if $disk->{'corrupt'} || $scheme !~ /\A(?:GPT|MBR)\z/;
    my %used = map { $_->{'number'} => 1 } @{ $disk->{'slices'} || [] };
    my $n = 1;
    $n++ while $used{$n};
    return { error => $text{'nslice_efull'} } if $scheme eq 'MBR' && $n > 4;
    my $free = slice_free_ranges($disk);
    my ($left, $right) = default_block_range($free, $start, $end);
    return { error => (defined $start || defined $end)
        ? $text{'nslice_eoccupied'} : $text{'nslice_enospace'} }
      unless defined $left;
    if ($scheme eq 'GPT') {
        my $list = disk_read('gpart list ' . quote_path(disk_name($disk->{'device'})) . ' 2>/dev/null');
        return { error => $text{'nslice_etable'} } if $? || !$list
          || $list =~ /^modified:\s*true\s*$/m || $list =~ /^state:\s*(?!OK\b)\S+/m;
        return { error => $text{'nslice_egptfull'} }
          if $list =~ /^entries:\s*(\d+)\s*$/m && $n > $1;
    }
    return { number => $n, start => $left, end => $right, free => $free };
}

sub new_partition_defaults {
    my ($disk, $slice, $start, $end) = @_;
    return unless can_initialize_slice($disk, $slice);
    my %used = map { $_->{'letter'} => 1 } @{ $slice->{'parts'} || [] };
    my ($letter) = grep { $_ ne 'c' && !$used{$_} } 'a' .. 'h';
    return unless defined $letter;
    my ($left, $right) = default_block_range(partition_free_ranges($slice), $start, $end);
    return unless defined $left;
    return { letter => $letter, start => $left, end => $right };
}

# One file per provider so each gpart dump keeps its native format.
sub table_backup_dir { return "$module_config_directory/table-backups" }

sub table_backup_catalog {
    my $dir = table_backup_dir();
    return {} if -l $dir;
    opendir(my $dh, $dir) or return {};
    my %catalog;
    my $stamp = qr/[0-9]{14}-[0-9]+-[0-9]+/;
    my $file = qr/[a-z]+[0-9]+(?:[sp][0-9]+)?\.(?:gpart|bsdlabel|fdisk)/;
    for my $name (readdir $dh) {
        next if -l "$dir/$name";
        # Older installations have flat files. New sets are published together.
        if ($name =~ /\A$stamp-$file\z/ && -f "$dir/$name") {
            $catalog{$name} = [$name];
        }
        elsif ($name =~ /\A$stamp\z/ && -d "$dir/$name") {
            opendir(my $set,"$dir/$name") or next;
            my @members = map { "$name/$_" }
                grep { /\A$file\z/ && !-l "$dir/$name/$_" && -f "$dir/$name/$_" } readdir $set;
            closedir $set;
            $catalog{$_} = \@members for @members;
        }
    }
    closedir $dh;
    return \%catalog;
}

sub table_backup_names {
    return sort { $b cmp $a } keys %{table_backup_catalog()};
}

sub backup_partition_tables {
    my ($disk) = @_;
    require POSIX;
    require Fcntl;
    my $dir = table_backup_dir();
    my $fail = $text{'backup_error'};
    return $fail unless $module_config_directory && !-l $dir && (-d $dir || mkdir($dir, 0700));
    my $gpart = is_using_gpart();
    my $stamp = POSIX::strftime('%Y%m%d%H%M%S', gmtime) . "-$$";
    require File::Temp;
    my $stage = eval { File::Temp->newdir('.pending-XXXXXXXX',DIR=>$dir) };
    return $fail unless $stage;
    my @tables = ($disk, grep { $_->{'scheme'} || @{ $_->{'parts'} || [] } }
                           @{ $disk->{'slices'} || [] });
    my %copied;
    for my $table (@tables) {
        my $name = disk_name($table->{'device'});
        return $fail unless $name =~ /\A[a-z]+[0-9]+(?:[sp][0-9]+)?\z/;
        my ($data, $ext);
        if ($gpart) {
            $ext = 'gpart';
            $data = backquote_command('gpart backup ' . quote_path($name) . ' 2>/dev/null');
            return $fail if $? || !$data || !$table->{'scheme'}
              || $data !~ /\A\Q$table->{'scheme'}\E\s+[0-9]+\s*$/m;
        }
        elsif ($table == $disk) {
            $ext = 'fdisk';
            $data = backquote_command('fdisk -s ' . quote_path($table->{'device'}) . ' 2>/dev/null');
            return $fail if $? || !_fdisk_summary($data, {blocks=>$disk->{blocks}});
        }
        else {
            $ext = 'bsdlabel';
            ($data, my $err) = _disklabel_read($table->{'device'});
            return $fail if $err || !$data;
        }
        my $path = "$stage/$name.$ext";
        sysopen(my $fh, $path, Fcntl::O_CREAT() | Fcntl::O_EXCL() | Fcntl::O_WRONLY(), 0600)
          or return $fail;
        binmode $fh;
        print {$fh} $data or return $fail;
        close($fh) or return $fail;
        open my $check, '<:raw', $path or return $fail;
        local $/;
        my $saved = <$check>;
        return $fail unless close($check) && defined $saved && $saved eq $data;
        $copied{"$name.$ext"} = $saved if $gpart;
    }
    if ($gpart && $disk->{sectorsize} && $disk->{blocks} && !$disk->{estimated_sector}) {
        open my $geometry,'>:raw',"$stage/.geometry" or return $fail;
        print {$geometry} "$disk->{sectorsize} $disk->{blocks}\n",table_backup_digest(\%copied),"\n" or return $fail;
        close $geometry or return $fail;
    }
    my $serial = 1;
    ++$serial while -e "$dir/$stamp-$serial";
    rename("$stage","$dir/$stamp-$serial") or return $fail;
    return undef;
}

# Work only with complete, published sets in the module's private directory.
# A legacy flat backup can be deleted individually but not restored.
sub table_backup_set {
    my ($file,$catalog) = @_;
    my $dir = table_backup_dir();
    $catalog ||= table_backup_catalog();
    return if -l $dir || !exists $catalog->{$file};
    my ($set) = $file =~ m{\A([^/]+)/};
    my @names = @{$catalog->{$file}};
    if ($set) {
        return if -l "$dir/$set";
        my ($base) = $file =~ m{/([a-z]+[0-9]+)};
        return if grep { !m{\A\Q$set/$base\E(?:[sp][0-9]+)?\.} } @names;
        push @names,"$set/.geometry" if -f "$dir/$set/.geometry";
        opendir my $dh,"$dir/$set" or return;
        my @all = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh;
        return unless @all == @names;
    }
    my %data;
    for my $name (@names) {
        my $path = "$dir/$name";
        return if -l $path || !-f $path || -s $path > 4194304;
        open my $fh,'<:raw',$path or return;
        local $/;
        my $bytes = <$fh>;
        return unless close($fh) && defined $bytes && length $bytes;
        $data{$name} = $bytes;
    }
    return \%data;
}

sub table_backup_digest {
    my ($data) = @_;
    require Digest::SHA;
    return Digest::SHA::sha256_hex(join "\0", map { $_,Digest::SHA::sha256_hex($data->{$_}) } sort keys %$data);
}

# Match the exact provider, not a disk prefix. PID and serial disambiguate
# names but cannot establish which of two saves in one second came first.
sub table_backup_delete_plan {
    my ($file,$older) = @_;
    my $catalog = table_backup_catalog();
    my $anchor = table_backup_set($file,$catalog) or return;
    my ($utc,$provider) = $file =~ m{\A([0-9]{14})-\d+-\d+[-/]([a-z]+\d+(?:[sp]\d+)?)\.} or return;
    my @targets = ($file);
    if ($older) {
        @targets = sort grep {
            m{\A([0-9]{14})-\d+-\d+[-/]\Q$provider\E\.} && $1 lt $utc
        } keys %$catalog;
    }
    my @items;
    my %seen;
    my $anchor_digest = table_backup_digest($anchor);
    for my $target (@targets) {
        my ($set) = split m{/},$target;
        next if $seen{$set}++;
        my $data = $older ? table_backup_set($target,$catalog) : $anchor;
        return unless $data;
        push @items,{file=>$target, names=>[sort keys %$data],
            digest=>$older ? table_backup_digest($data) : $anchor_digest};
    }
    my $snapshot = Digest::SHA::sha256_hex(join "\0", $file, $anchor_digest,
        ($older ? 'older' : 'single'), map { $_->{digest} } @items);
    return {snapshot=>$snapshot,items=>\@items,provider=>$provider,catalog=>$catalog};
}

sub delete_table_backup {
    my ($file,$snapshot,$catalog) = @_;
    my $data = table_backup_set($file,$catalog);
    return $text{backup_changed} unless $data && table_backup_digest($data) eq $snapshot;
    my $dir = table_backup_dir();
    # Unpublish the complete set before removing any member.
    if (my ($set) = $file =~ m{\A([^/]+)/}) {
        my $retired = "$dir/.removed-$set-$$";
        return $text{backup_delete_error} if -e $retired || -l $retired;
        rename("$dir/$set",$retired) or return $text{backup_delete_error};
        for my $name (keys %$data) {
            my (undef,$leaf) = split m{/},$name;
            unlink("$retired/$leaf") or return $text{backup_delete_error};
        }
        rmdir($retired) or return $text{backup_delete_error};
    }
    else {
        unlink("$dir/$file") or return $text{backup_delete_error};
    }
    return undef;
}

# Parse only native gpart backup rows. Check every interval before touching
# the outer table, including children whose start is relative to the parent.
sub parse_saved_table {
    my ($data,$limit,$sector) = @_;
    my ($head,@rows) = split /\n/,$data;
    my ($scheme,$slots) = $head =~ /\A(GPT|MBR|BSD)\h+([1-9]\d{0,5})\h*\z/ or return;
    return if !$limit || ($scheme eq 'MBR' && $slots != 4);
    my $first = $scheme eq 'BSD' ? 0 : 1;
    if ($scheme eq 'GPT' && $sector) {
        # Account for the protective MBR, both headers and entry arrays.
        my $entries = int(($slots*128+$sector-1)/$sector);
        $first = 2+$entries;
        $limit -= 1+$entries;
        return if $first >= $limit;
    }
    my (%parts,@normal);
    for my $line (@rows) {
        next unless $line =~ /\S/;
        my ($i,$type,$start,$blocks,$suffix) = $line =~
            /\A\h*([1-9]\d{0,5})\h+([a-z0-9!_-]+)\h+(\d{1,16})\h+([1-9]\d{0,15})(?:\h+([A-Za-z0-9_.\[\],: -]*))?\z/i;
        return unless $i && $i <= $slots && !$parts{$i} && $start+$blocks <= $limit
            && $start >= $first && ($scheme ne 'BSD' || $i != 3);
        $parts{$i} = {number=>$i,type=>$type,startblock=>$start,blocks=>$blocks};
        $suffix //= '';
        $suffix =~ s/\h+$//;
        push @normal,join(' ',$i,$type,$start,$blocks,$suffix);
    }
    my $end=0;
    for my $p (sort { $a->{startblock} <=> $b->{startblock} } values %parts) {
        return if $p->{startblock} < $end;
        $end=$p->{startblock}+$p->{blocks};
    }
    return {scheme=>$scheme,parts=>\%parts,raw=>$data,
        layout=>join("\n","$scheme $slots",sort @normal)};
}

sub table_restore_plan {
    my ($disk,$file) = @_;
    my $base = disk_name($disk->{device});
    my ($dir) = $file =~ m{\A([^/]+)/\Q$base\E\.gpart\z} or return;
    return if $disk->{estimated_sector} || !$disk->{blocks} || !$disk->{sectorsize};
    my $set = table_backup_set($file) or return;
    my $geom = $set->{"$dir/.geometry"};
    if (defined $geom) {
        my %files = map { (split m{/},$_)[1] => $set->{$_} }
                    grep { $_ ne "$dir/.geometry" } keys %$set;
        return unless $geom eq "$disk->{sectorsize} $disk->{blocks}\n".table_backup_digest(\%files)."\n";
    }
    my $top = parse_saved_table($set->{$file},$disk->{blocks},$disk->{sectorsize}) or return;
    return if $top->{scheme} eq 'BSD';
    my $sep = $top->{scheme} eq 'GPT' ? 'p' : 's';
    my @tables = ({%$top,name=>$base,limit=>$disk->{blocks}});
    for my $key (sort keys %$set) {
        next if $key eq $file || $key eq "$dir/.geometry";
        my ($idx) = $key =~ m{\A\Q$dir/$base$sep\E([1-9]\d*)\.gpart\z} or return;
        my $part = $top->{parts}{$idx} or return;
        my $inner = parse_saved_table($set->{$key},$part->{blocks}) or return;
        return unless $inner->{scheme} eq 'BSD';
        push @tables,{%$inner,name=>"$base$sep$idx",parent=>$part,limit=>$part->{blocks}};
    }
    return {tables=>\@tables,digest=>table_backup_digest($set),legacy=>!defined $geom};
}

sub create_slice {
    my ( $disk, $slice ) = @_;
    my $sn = _safe_uint( $slice->{'number'} );
    my $sb = _safe_uint( $slice->{'startblock'} );
    my $bl = _safe_uint( $slice->{'blocks'} );
    return $text{'nslice_enumber'} unless $sn;
    return $text{'nslice_estart'} unless defined $sb;
    return $text{'nslice_erange'} unless $bl && $bl >= 2;
    return text( 'nslice_eclash', $sn )
      if grep { $_->{'number'} == $sn } @{ $disk->{'slices'} };
    my $limit = $disk->{'end_exclusive'} || $disk->{'blocks'};
    return $text{'nslice_enospace'} unless $limit;
    return text( 'nslice_emax', $limit - 1 ) if $sb + $bl > $limit;
    $slice->{'number'} = $sn;

    if ( is_using_gpart() ) {
        my $base = disk_name( $disk->{'device'} );
        my $scheme = $disk->{'scheme'};
        my $new_table = $disk->{'no_table'} && !@{ $disk->{'slices'} };
        if ($new_table) {
            $scheme = $slice->{'type'} =~ /^(freebsd|fat32|ntfs)$/i
              ? 'MBR' : 'GPT';
        }
        return $text{'nslice_etable'} unless $scheme && $scheme =~ /^(GPT|MBR)$/i
          && !$disk->{'corrupt'};
        return $text{'nslice_enumber'} if $scheme eq 'MBR' && $sn > 4;
        my %allowed = map { $_->[0] => 1 } list_partition_types($scheme);
        return $text{'nslice_etype'} unless $allowed{ $slice->{'type'} };

        if ($new_table) {
            my $init = "gpart create -s $scheme " . quote_path($base);
            my $out = backquote_command("$init 2>&1");
            return $out || $text{'nslice_etable'} if $?;
            # Read the actual usable range after the table changed.
            my $ds = get_disk_structure($base);
            return $text{'nslice_etable'} unless $ds->{'scheme'} eq $scheme;
            delete $disk->{'no_table'};
            $disk->{'scheme'} = $scheme;
            $disk->{'end_exclusive'} = $ds->{'total_blocks'};
            $disk->{'free'} = [ map { [ $_->{'start'}, $_->{'start'} + $_->{'size'} ] }
                grep { $_->{'type'} eq 'free' } @{ $ds->{'entries'} } ];
        }
        return $text{'nslice_eoccupied'}
          unless _range_fits( slice_free_ranges($disk), $sb, $bl );

        # Bind the index, extent and GPT label in the same operation.
        my $provider = $base . ( $scheme eq 'GPT' ? 'p' : 's' ) . $sn;
        my $cmd = "gpart add -i $sn -t $slice->{'type'} -b $sb -s $bl";
        $cmd .= " -l " . quote_path($provider) if $scheme eq 'GPT';
        $cmd .= " " . quote_path($base);
        my $backup = backup_partition_tables($disk);
        return $backup if $backup;
        my $out = backquote_command("$cmd 2>&1");
        return $out || $text{'nslice_eadd'} if $?;
        # Never reuse the pre-write free-space map after a successful add.
        delete $disk->{'free'};
        $slice->{'device'} = "/dev/$provider";
        return undef;
    }
    else {
        return $text{'nslice_eoccupied'}
          unless _range_fits( slice_free_ranges($disk), $sb, $bl );
        my %allowed = map { $_ => 1 } fdisk_slice_tags();
        return $text{'nslice_etype'}
          unless ( defined $slice->{'type'} && $allowed{ $slice->{'type'} } );

        return $text{'nslice_enumber'} if $sn > 4;

        my $tc = _fdisk_type_code( $slice->{'type'} );
        return $text{'nslice_etype'} unless defined $tc;

        my $cfg = "# Created by bsdfdisk (Webmin)\n";
        $cfg .= "p $sn $tc $sb $bl\n";
        my $backup = backup_partition_tables($disk);
        return $backup if $backup;
        my $err = _fdisk_apply_config( $disk->{'device'}, $cfg );
        return $err if $err;

        my $base = disk_name( $disk->{'device'} );
        $slice->{'device'} = "/dev/${base}s" . $slice->{'number'};
        return undef;
    }
}

sub disk_access {
    my ($cap) = @_;
    return 0 if defined(&is_readonly_mode) && is_readonly_mode();
    return 0 unless defined &get_module_acl;
    my %acl = get_module_acl();
    return 0 if ($cap eq 'destroy_table' || $cap eq 'install_tools') && ($acl{partitions} // '') ne '1';
    return 0 if $cap eq 'install_tools' && !(defined(&webmin_user_is_admin) && webmin_user_is_admin());
    return ($acl{$cap} // '') eq '1';
}

sub require_disk_access {
    disk_access($_[0]) or disk_error($text{disk_denied});
}

sub begin_disk_write {
    ($ENV{'REQUEST_METHOD'} // '') eq 'POST' or disk_error($text{'write_post'});
    require_disk_access($_[0] || 'partitions');
    # Webmin releases request locks on error.
    lock_file("$module_config_directory/resize") or disk_error($text{'write_busy'});
}

sub end_disk_write {
    unlock_file("$module_config_directory/resize");
}

sub disk_write_command {
    my ($cmd) = @_;
    my $out = backquote_command("$cmd 2>&1");
    return undef if !$? && defined $out;
    return $out || $text{'write_failed'};
}

# Recheck the original partition (including all children of a container).
# A missing or ambiguous GEOM result must not authorize an overwrite.
sub partition_write_error {
    my ($disk, $slice, $part, $flag_only) = @_;
    return $text{'nslice_etable'} if $disk->{'corrupt'} || $slice->{'corrupt'};
    my $target = $part || $slice;
    my $zfs;
    for my $p ($target, @{ $target->{'parts'} || [] }) {
        return $text{'write_busy'} if $p->{'used'} || !$p->{'device'};
        my $toggle = $flag_only && $p == $slice && ($disk->{'scheme'} || '') eq 'MBR';
        my $original = $toggle ? { %$p, active => 0 } : $p;
        return $text{'write_boot'} if is_boot_partition($original, $disk->{'mounts'});
        my @st = fdisk::device_status($p->{'device'});
        return $text{'write_busy'} if $st[2];
        $zfs ||= has_command('zpool') ? get_all_zfs_info() : {};
        return $text{'write_busy'} if $zfs->{$p->{'device'}};
        next unless is_using_gpart();
        my $inner = $p != $slice;
        my $parent = $inner ? $slice : $disk;
        my $scheme = $parent->{'scheme'} || '';
        return $text{'nslice_etable'} unless $inner
          ? ($scheme eq 'BSD' && ($p->{'letter'} // '') =~ /\A[abdefgh]\z/)
          : ($scheme =~ /\A(?:MBR|GPT)\z/ && _safe_uint($p->{'number'}));
        my $idx = $inner ? ord($p->{'letter'}) - ord('a') + 1 : $p->{'number'};
        my $provider = checked_provider({
            parent => disk_name($parent->{'device'}), target => $p, index => $idx,
            scheme => $scheme, sectorsize => $disk->{'sectorsize'}
        }, $p->{'blocks'}, $toggle);
        return $text{'write_busy'} unless $provider && ($provider->{'mode'} // '') eq 'r0w0e0';
        $p->{'write_uuid'} = $provider->{'rawuuid'} // '';
        $p->{'write_label'} = $provider->{'label'} if $scheme eq 'GPT';
    }
    return undef;
}

sub partition_identity {
    my ($slice, $part) = @_;
    my $obj = $part || $slice;
    return join ':', $slice->{'startblock'}, $slice->{'blocks'}, ($slice->{scheme} // ''),
      map { ( $_->{'device'}, $_->{'type'}, $_->{'startblock'}, $_->{'blocks'},
              $_->{'write_uuid'} // '' ) } ($obj, @{ $obj->{'parts'} || [] });
}

sub confirm_device_field {
    my ($path) = @_;
    return '<label>' . html_escape(text('pool_type_device',$path)) . ' ' .
        ui_textbox('confirm_device','',32,0,undef,'autocomplete="off" required') . '</label>';
}

# An explicit "not recognized" is not proof of empty media. Only the
# operator can confirm that no old data needs to be kept. Probe failures
# and recognized signatures must never take this shortcut.
sub first_format_confirmation {
    my ($path) = @_;
    return ui_checkbox('first_format',1,html_escape(text('format_first',$path)),0,'required');
}

sub format_target_confirmed {
    my ($input,$path,$fs) = @_;
    return 0 unless defined $fs && length($path // '');
    return $input->{confirm_device} eq $path if defined $input->{confirm_device};
    return $fs eq '' && is_using_gpart() && ($input->{first_format} // '') eq '1';
}

# The regular slice writer continues to reject boot partitions. Only the
# separate, reviewed disk_table operation can remove an idle GPT boot entry.
sub boot_delete_candidate {
    my ($disk,$part) = @_;
    return is_using_gpart() && ($disk->{scheme} // '') eq 'GPT'
        && !$disk->{corrupt} && !$part->{corrupt} && !$part->{active}
        && !$part->{scheme} && !@{$part->{parts} || []}
        && boot_partition_type($part->{type});
}

sub boot_deletion_verified {
    my ($disk,$part,$table) = @_;
    my $base = disk_name($disk->{device});
    return unless $table && $table !~ /\[CORRUPT\]/;
    my ($header,@rows) = split /\n/,$table;
    return unless $header =~ /^=>\h*(\d+)\h+(\d+)\h+\Q$base\E\h+GPT\b/
        && $1+$2 == $disk->{end_exclusive};
    my %keep = map { $_->{number} => $_ } grep { $_ != $part } @{$disk->{slices}};
    my $free;
    for (@rows) {
        next unless /\S/;
        if (/^\h*(\d+)\h+(\d+)\h+-\h+free\h+-/) {
            $free = 1 if $1 <= $part->{startblock} && $1+$2 >= $part->{startblock}+$part->{blocks};
            next;
        }
        return unless /^\h*(\d+)\h+(\d+)\h+(\d+)\h+(\S+)/;
        my $p = delete $keep{$3} or return;
        return unless $1 == $p->{startblock} && $2 == $p->{blocks} && $4 eq $p->{type};
    }
    return $free && !keys %keep;
}

sub boot_partition_guid {
    my ($id) = @_;
    return unless defined $id && $id =~ /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i
        && $id =~ /[1-9a-f]/i;
    return lc $id;
}

# The current firmware entry can differ from both / and the mounted ESP.
sub current_boot_guid {
    my ($efi) = @_;
    my @current = $efi =~ /^\h*BootCurrent:\h*([0-9a-f]{4})\h*$/img;
    return unless @current == 1;
    my @entries = $efi =~ /^\h*\+?Boot\Q$current[0]\E\b(.*)$/img;
    return unless @entries == 1;
    my @ids = $entries[0] =~ /HD\(\d+,GPT,([0-9a-f-]{36}),/ig;
    return unless @ids == 1;
    return boot_partition_guid($ids[0]);
}

# Resolve / and /boot, including their ZFS members, down to physical disks.
# Include the results in the confirmation snapshot.
sub separate_boot_disk {
    my ($base,$mounted,$pools,$aliases) = @_;
    my @evidence;
    my $resolve = sub {
        my ($path) = @_;
        $path =~ s{^/dev/}{};
        $path =~ s/\.eli$//;
        $path = $aliases->{$path} if exists $aliases->{$path};
        return unless $path && $path =~ /\A((?:ada|ad|da|amrd|nvd|vtbd|nda)\d+)(?:[ps]\d+[a-h]?)?\z/
            && $1 ne $base;
        return $path;
    };
    my (%members,%unresolved,$pool);
    for (split /\n/, $pools) {
        if (/^\h*pool:\h+(\S+)/) { $pool = $1; next }
        next unless defined $pool;
        push @{$members{$pool}},$1 if /^\h*(\/dev\/\S+)\h+/;
        $unresolved{$pool} = 1 if /^\h*\S+\h+(?:UNAVAIL|REMOVED|OFFLINE|FAULTED)\b/ && !m{^\h*/dev/};
    }
    my %seen;
    for (split /\n/, $mounted) {
        my ($src,$path,$type) = split ' ';
        next unless defined $path && ($path eq '/' || $path =~ m{^/boot(?:/|$)});
        return if $seen{$path}++ || !$type;
        push @evidence, $path, $src;
        my @providers = ($src);
        if ($type eq 'zfs') {
            my ($name) = split m{/},$src;
            @providers = @{$members{$name} || []};
            return if !@providers || $unresolved{$name};
        }
        for my $p (@providers) {
            my $provider = $resolve->($p) or return;
            push @evidence,$provider;
        }
    }
    return unless $seen{'/'};
    return join '|',@evidence;
}

# Keep the description next to the control even in themes which override
# ui_buttons_row. The whole description can move below it on narrow screens.
sub action_line {
    my ($button,$description) = @_;
    return '<div class="bsd-action" style="display:flex;align-items:center;flex-wrap:wrap;gap:.45em 1em;margin:.7em 0">'.
        '<div style="max-width:100%;overflow-wrap:anywhere">'.$button.'</div>'.
        '<div style="flex:1 1 15em;min-width:0;white-space:normal;overflow-wrap:anywhere">'.$description.'</div></div>';
}

# AJAX themes can buffer the complete CGI response. Show the wait indicator
# on the submitting page too, without replacing Webmin's POST or polling.
sub disk_wait_indicator {
    my ($message, $running) = @_;
    my $id = $running ? 'bsd-job-running' : 'bsd-job-wait';
    my $label = html_escape($message);
    my $html = '<div id="'.$id.'"'.($running ? '' : ' hidden').' style="max-width:36em;margin:.8em 0">'.
        '<div style="display:flex;flex-wrap:wrap;justify-content:space-between;gap:.5em">'.
        '<strong role="status">'.$label.'</strong><span style="font-variant-numeric:tabular-nums">'.
        html_escape($text{job_elapsed}).' <span role="timer">00:00</span></span></div>'.
        '<progress aria-label="'.$label.'" style="display:block;width:100%;height:1em;accent-color:#2874bf;margin:.35em 0"></progress>'.
        '<small>'.html_escape($text{job_wait}).'</small></div>';
    return $html . "<script>\n(function () {\nvar box = document.getElementById('$id');\n" . <<'JS';
if (!box) return;
function start() {
    if (box.dataset.started) return;
    box.dataset.started = '1';
    box.hidden = false;
    const timer = box.querySelector('[role=timer]');
    const started = performance.now();
    function stop() {
        clearInterval(tick);
        window.removeEventListener('pagehide', stop);
        box.hidden = true;
        delete box.dataset.started;
        timer.textContent = '00:00';
    }
    const tick = setInterval(function () {
        if (!box.isConnected || box.hidden || getComputedStyle(box).display === 'none') {
            stop();
            return;
        }
        const seconds = Math.floor((performance.now() - started) / 1000);
        timer.textContent = String(Math.floor(seconds / 60)).padStart(2,'0') +
            ':' + String(seconds % 60).padStart(2,'0');
    }, 1000);
    window.addEventListener('pagehide', stop);
}
const form = box.closest('form');
if (box.hidden && form) form.addEventListener('submit', start, true);
else if (!box.hidden && getComputedStyle(box).display !== 'none') start();
})();
</script>
JS
}

# Classic themes stream the header and the indicator before the command.
sub disk_wait_finished {
    return '<style>#bsd-job-running {display:none!important}</style>';
}

sub disk_action {
    my ($script,$label,$description,$hidden,$disabled,$wait_label) = @_;
    my $attr = $disabled ? 'type="button" disabled' : 'type="submit"';
    my $button = '<button class="btn btn-default" style="max-width:100%;white-space:normal;margin:0" '.
        $attr.'>'.html_escape($label).'</button>';
    my $row = action_line($button,$description);
    return $row if $disabled;
    $hidden = join('',map { ui_hidden(@$_) } @$hidden) if ref($hidden);
    my $wait = $wait_label ? disk_wait_indicator($wait_label) : '';
    return ui_form_start($script,'post').($hidden // '').$row.$wait.ui_form_end();
}

# Webmin themes may render a submit control as an input or a button.
# Keep the warning visible even before the theme decorates the page.
sub danger_controls {
    my ($html) = @_;
    my $style = 'background:#ffe0e0!important;color:#820e0e!important;border-color:#c74141!important;';
    $html =~ s{(<(?:button\b|input\b(?=[^>]*\btype\s*=\s*['"]?submit\b))[^>]*>)}{
        my $tag = $1;
        if ($tag !~ s/(\sstyle\s*=\s*["'])/$1$style/i) {
            $tag =~ s/^<(\w+)/<$1 style="$style"/;
        }
        $tag
    }gie;
    return $html;
}

sub clear_bsd_table {
    my ($disk,$slice) = @_;
    my $base = disk_name($disk->{device});
    my $name = disk_name($slice->{device});
    my $sep = $disk->{scheme} eq 'GPT' ? 'p' : 's';
    return $text{table_changed} unless is_using_gpart() && $slice->{scheme} eq 'BSD'
        && $base =~ /\A[a-z]+[0-9]+\z/ && $slice->{number} =~ /\A[1-9]\d*\z/
        && $name eq $base.$sep.$slice->{number} && !$slice->{corrupt};
    my $tables = _gpart_tables();
    return $text{table_changed} unless $tables && $tables->{$base}
        && ($tables->{$name} // '') =~ /^=>\h*\d+\h+\d+\h+\Q$name\E\h+BSD\b/
        && $tables->{$name} !~ /\[CORRUPT\]/ && !grep { /^\Q$name\E[a-h]/ } keys %$tables;
    my %expected = map { (ord($_->{letter})-ord('a')+1) => $_ } @{$slice->{parts}};
    while ($tables->{$name} =~ /^\h*(\d+)\h+(\d+)\h+(\d+)\h+(\S+)/mg) {
        my $p = delete $expected{$3};
        return $text{table_changed} unless $p && $p->{startblock} == $1
            && $p->{blocks} == $2 && $p->{type} eq $4;
    }
    return $text{table_changed} if keys %expected;
    my $err = disk_write_command('gpart destroy '.(@{$slice->{parts}} ? '-F ' : '').quote_path($name));
    return $err if defined $err;
    my $after = _gpart_tables();
    return $text{table_verify} unless $after && !exists $after->{$name} && $after->{$base};
    s/\s+\z// for $after->{$base},$tables->{$base};
    return $text{table_verify} unless $after->{$base} eq $tables->{$base};
    return undef;
}

sub delete_slice {
    my ( $disk, $slice, $identity, $clear_only ) = @_;
    my $nested = is_using_gpart() && $slice->{scheme};
    return $text{table_changed} if $clear_only && !$nested;
    return $text{table_changed} if $nested && $nested ne 'BSD';
    my $err = partition_write_error($disk, $slice);
    return $err if $err;
    return $text{'write_changed'} if defined $identity && $identity ne partition_identity($slice);
    my $backup = backup_partition_tables($disk);
    return $backup if $backup;
    # A pool can be re-imported outside Webmin while the backup is running.
    if ($slice->{type} eq 'freebsd-zfs' || $nested) {
        local $bsdfdisk_reads;
        my $busy = partition_write_error($disk, $slice);
        return $busy if $busy;
        return $text{'write_changed'} if defined $identity && $identity ne partition_identity($slice);
    }
    my $cmd;
    if ( is_using_gpart() ) {
        my $idx = _safe_uint( slice_number($slice) );
        return $text{'slice_egone'} unless defined $idx;
        if ($nested) {
            my $inner = clear_bsd_table($disk,$slice);
            return $inner if defined $inner || $clear_only;
            my $outer = {%$slice,parts=>[],scheme=>undef};
            my $busy = partition_write_error($disk,$outer);
            return $text{nested_partial} if $busy || ($outer->{write_uuid} // '') ne ($slice->{write_uuid} // '');
        }
        $cmd =
            "gpart delete -i "
          . $idx . " "
          . quote_path( disk_name( $disk->{'device'} ) );
        my $failure = disk_write_command($cmd);
        return $nested && defined $failure ? "$text{nested_partial} $failure" : $failure;
    }
    else {
        my $sn = _safe_uint( $slice->{'number'} );
        return $text{'slice_egone'} unless defined $sn;
        return $text{'slice_egone'} if ( $sn < 1 || $sn > 4 );

        my $cfg = "# Created by bsdfdisk (Webmin)\n";
        $cfg .= "p $sn 0 0 0\n";
        my $err = _fdisk_apply_config( $disk->{'device'}, $cfg );
        return $err if $err;
        return undef;
    }
}

sub delete_partition {
    my ( $disk, $slice, $part, $identity ) = @_;
    my $err = partition_write_error($disk, $slice, $part);
    return $err if $err;
    return $text{'write_changed'} if defined $identity && $identity ne partition_identity($slice, $part);
    my $backup = backup_partition_tables($disk);
    return $backup if $backup;
    my $cmd;
    if ( is_using_gpart() ) {

        # BSD disklabel uses 1-based indexing: 'a' = 1, 'b' = 2, etc.
        my $pl = _safe_letter( $part->{'letter'} );
        return $text{'part_egone'} unless defined $pl;
        my $idx = ( ord($pl) - ord('a') ) + 1;
        $cmd = "gpart delete -i $idx " . quote_path( slice_name($slice) );
        return disk_write_command($cmd);
    }
    else {
        my $pl = _safe_letter( $part->{'letter'} );
        return $text{'part_egone'} unless defined $pl;
        my ( $label, $lerr ) = _disklabel_read( $slice->{'device'} );
        return $lerr if $lerr;
        my $new_label = _disklabel_update_partition_line(
            label_text => $label,
            letter     => $pl,
            size       => 0,
            offset     => 0,
            fstype     => 'unused',
        );
        return $text{fdisk_label_write} unless defined $new_label;
        my $err = _disklabel_restore( $slice->{'device'}, $new_label );
        return $err if $err;
        return undef;
    }
}

sub modify_slice {
    my ( $disk, $oldslice, $slice, $part ) = @_;
    my $toggle = ($disk->{'scheme'} || '') eq 'MBR'
      && ($oldslice->{'active'} // 0) != ($slice->{'active'} // 0);
    return $text{'write_separate'} if $toggle && $oldslice->{'type'} ne $slice->{'type'};
    my $guard = partition_write_error($disk, $oldslice, undef, $toggle);
    return $guard if $guard;
    return undef if !$toggle && $oldslice->{'type'} eq $slice->{'type'};
    if (($disk->{scheme} // '') eq 'GPT') {
        my $match = detected_gpt_data_type(filesystem_signature($oldslice->{device}));
        return text('fs_type_conflict', get_type_description($match))
            if gpt_type_conflict($match,$slice->{type});
    }
    my $backup = backup_partition_tables($disk);
    return $backup if $backup;
    my $cmd;
    if ( is_using_gpart() ) {
        my $base   = disk_name( $disk->{'device'} );
        my $scheme = $disk->{'scheme'} || return $text{'nslice_etable'};
        my %allowed =
          map { $_->[0] => 1 } list_partition_types($scheme);
        return $text{'nslice_etype'}
          unless ( defined $slice->{'type'} && $allowed{ $slice->{'type'} } );

        my $idx = _safe_uint( slice_number($slice) );
        return $text{'slice_egone'} unless defined $idx;
        if ($toggle) {
            my $op = $slice->{'active'} ? 'set' : 'unset';
            return disk_write_command("gpart $op -a active -i $idx " . quote_path($base));
        }
        $cmd =
            "gpart modify -i "
          . $idx . " -t "
          . $slice->{'type'} . " "
          . quote_path($base);
        return disk_write_command($cmd);
    }
    else {
        my %allowed = map { $_ => 1 } fdisk_slice_tags();
        return $text{'nslice_etype'}
          unless ( defined $slice->{'type'} && $allowed{ $slice->{'type'} } );

        my $sn = _safe_uint( $oldslice->{'number'} );
        return $text{'slice_egone'} unless defined $sn;
        return $text{'slice_egone'} if ( $sn < 1 || $sn > 4 );

        my $sb = _safe_uint( $oldslice->{'startblock'} );
        my $bl = _safe_uint( $oldslice->{'blocks'} );
        return $text{'slice_egone'} unless defined $sb && defined $bl;

        my $tc = _fdisk_type_code( $slice->{'type'} );
        return $text{'nslice_etype'} unless defined $tc;

        my $cfg = "# Created by bsdfdisk (Webmin)\n";
        $cfg .= "p $sn $tc $sb $bl\n";
        if ( defined $slice->{'active'} && $slice->{'active'} ) {
            $cfg .= "a $sn\n";
        }
        my $err = _fdisk_apply_config( $disk->{'device'}, $cfg );
        return $err if $err;
        return undef;
    }
}

sub save_partition {
    my ( $disk, $slice, $part, $old ) = @_;
    my $guard = partition_write_error($disk, $slice, $old || $part);
    return $guard if $guard;
    my $backup = backup_partition_tables($disk);
    return $backup if $backup;
    my $cmd;
    if ( is_using_gpart() ) {
        my $provider = slice_name($slice);

        # Detect if this provider is a BSD label (sub-partitions) or GPT/MBR
        my $show =
          backquote_command( "gpart show " . quote_path($provider) . " 2>&1" );
        if ( $show =~ /\bBSD\b/ ) {

        # Inner BSD label: index is 1-based a->1, b->2, etc. Only
        # FreeBSD partition types are valid here.
            my $pl = _safe_letter( $part->{'letter'} );
            return $text{'part_egone'} unless defined $pl;
            my $idx = ( ord($pl) - ord('a') ) + 1;
            my %allowed =
              map { $_->[0] => 1 } list_partition_types('BSD');
            return $text{'part_etype'}
              unless ( defined $part->{'type'} && $allowed{ $part->{'type'} } );
            $cmd =
                "gpart modify -i $idx -t "
              . $part->{'type'} . " "
              . quote_path($provider);
        }
        else {
        # Not a BSD label; modifying a top-level partition by letter is
        # invalid. Return an error with guidance.
            return
          "Invalid operation: attempting to modify non-BSD sub-partition "
          . "by letter. Use slice editing for top-level partitions.";
        }
        return disk_write_command($cmd);
    }
    else {
        my $pl = _safe_letter( $part->{'letter'} );
        return $text{'part_egone'} unless defined $pl;
        my %allowed = map { $_->[0] => 1 } list_partition_types('BSD');
        return $text{'part_etype'}
          unless ( defined $part->{'type'} && $allowed{ $part->{'type'} } );
        my $sb = _safe_uint( $part->{'startblock'} );
        my $bl = _safe_uint( $part->{'blocks'} );
        return $text{'part_egone'} unless defined $sb && defined $bl;

        my ( $label, $lerr ) = _disklabel_read( $slice->{'device'} );
        return $lerr if $lerr;
        my $new_label = _disklabel_update_partition_line(
            label_text => $label,
            letter     => $pl,
            size       => $bl,
            offset     => $sb,
            fstype     => $part->{'type'},
        );
        return $text{fdisk_label_write} unless defined $new_label;
        my $err = _disklabel_restore( $slice->{'device'}, $new_label );
        return $err if $err;
        return undef;
    }
}

sub can_initialize_slice {
    my ( $disk, $slice ) = @_;
    if ( is_using_gpart() ) {
        return ( $disk->{'scheme'} || '' ) eq 'MBR' && !$disk->{'corrupt'}
          && !$slice->{'corrupt'}
          && ( $slice->{'type'} || '' ) eq 'freebsd'
          && ( $slice->{'scheme'} || 'BSD' ) eq 'BSD';
    }
    return 0 if $disk->{corrupt} || $slice->{corrupt};
    return ( _fdisk_type_code( $slice->{'type'} ) || 0 ) == 0xA5
      || ( $slice->{'type'} || '' ) eq 'freebsd';
}

sub _partition_range_error {
    my ( $slice, $letter, $start, $blocks ) = @_;
    return text( 'npart_eclash', $letter )
      if grep { $_->{'letter'} eq $letter } @{ $slice->{'parts'} || [] };
    return text( 'npart_emax', $slice->{'blocks'} - 1 )
      if $start + $blocks > $slice->{'blocks'};
    return $text{'npart_eoccupied'}
      unless _range_fits( partition_free_ranges($slice), $start, $blocks );
    return undef;
}

# Validate before creating a label or writing any partition metadata.
sub create_partition {
    my ( $disk, $slice, $part ) = @_;
    return $text{'npart_escheme'} unless can_initialize_slice( $disk, $slice );
    my $pl = _safe_letter( $part->{'letter'} );
    return $text{'npart_eletter'} unless defined $pl && $pl =~ /^[a-h]$/;
    return $text{'npart_ereserved'} if $pl eq 'c';
    my %allowed = map { $_->[0] => 1 } list_partition_types('BSD');
    return $text{'npart_etype'} unless $allowed{ $part->{'type'} };
    my $start_rel = _safe_uint( $part->{'startblock'} );
    my $blocks = _safe_uint( $part->{'blocks'} );
    return $text{'nslice_estart'} unless defined $start_rel;
    return $text{'npart_erange'} unless $blocks && $blocks >= 2;
    my $err = _partition_range_error( $slice, $pl, $start_rel, $blocks );
    return $err if $err;
    my $backup = backup_partition_tables($disk);
    return $backup if $backup;

    if ( is_using_gpart() ) {
        my $init_err = initialize_slice( $disk, $slice );
        return $init_err if $init_err;
        my $idx = ord($pl) - ord('a') + 1;
        my $cmd = "gpart add -i $idx -t $part->{'type'} -b $start_rel -s $blocks "
          . quote_path( slice_name($slice) );
        my $out = backquote_command("$cmd 2>&1");
        return $out || $text{'npart_eadd'} if $?;
        $part->{'device'} = $slice->{'device'} . $pl;
        return undef;
    }

    my ( $label, $lerr ) = _disklabel_read( $slice->{'device'} );
    if ($lerr) {
        my $init_err = initialize_slice( $disk, $slice, $lerr );
        return $init_err if $init_err;
        ( $label, $lerr ) = _disklabel_read( $slice->{'device'} );
        return $lerr if $lerr;
    }
    # Recheck the label we are about to restore, including default partitions.
    my $current = _disklabel_parts( $label, $slice->{'device'},
        $disk->{'sectorsize'} || 512, {} );
    $err = _partition_range_error( { %$slice, parts => $current },
        $pl, $start_rel, $blocks );
    return $err if $err;
    my $new_label = _disklabel_update_partition_line(
        label_text => $label,
        letter     => $pl,
        size       => $blocks,
        offset     => $start_rel,
        fstype     => $part->{'type'},
    );
    return $text{fdisk_label_write} unless defined $new_label;

    $err = _disklabel_restore( $slice->{'device'}, $new_label );
    return $err if $err;

    # Populate the device field for the partition
    $part->{'device'} = $slice->{'device'} . $pl;
    return undef;
}

# Use the same ASCII patterns for HTML constraint validation and Perl.
# UFS and GEOM reserve a byte for NUL. GPT has 36 UTF-16 code units.
sub label_rule {
    my ($kind) = @_;
    return ('[A-Za-z0-9_\-]{1,31}', $text{newfs_elabel}) if $kind eq 'UFS';
    return ('[A-Za-z0-9_\-]{1,36}', $text{slice_label_invalid}) if $kind eq 'GPT';
    return ('[A-Za-z0-9_][A-Za-z0-9_\-]{0,14}', $text{slice_label_geom_invalid}) if $kind eq 'MBR';
    die "Unsupported label type";
}

sub label_input_error {
    my ($kind, $value) = @_;
    my ($pattern, $hint) = label_rule($kind);
    return defined($value) && $value =~ /\A$pattern\z/ ? undef : $hint;
}

sub label_input {
    my ($kind, $value, $required) = @_;
    my ($pattern, $hint) = label_rule($kind);
    $hint = html_escape($hint);
    my $tags = qq{pattern="$pattern" title="$hint" aria-describedby="label-hint" spellcheck="false"};
    # The optional UFS field starts on "None". Webmin enables the text
    # input when the user selects the custom label option.
    $tags .= ' disabled' if $kind eq 'UFS';
    $tags .= ' required' if $kind eq 'UFS' || $required;
    my $field = $kind eq 'UFS'
        ? ui_opt_textbox('label', undef, 20, $text{newfs_none}, undef, 0, [], undef, $tags)
        : ui_textbox('label', $value, 20, 0, undef, $tags);
    return $field . qq{<br><small id="label-hint">$hint</small>};
}

sub get_create_filesystem_command {
    my ( $disk, $slice, $part, $options ) = @_;
    my $device = $part ? $part->{'device'} : $slice->{'device'};
    my @cmd    = ("newfs");
    if ( defined $options->{'free'} && $options->{'free'} =~ /^\d+$/ ) {
        push( @cmd, "-m", $options->{'free'} );
    }
    if ( defined $options->{'label'} && length $options->{'label'} ) {
        push( @cmd, "-L", quote_path( $options->{'label'} ) );
    }
    push( @cmd, "-t" ) if ( $options->{'trim'} );
    push( @cmd, quote_path($device) );
    return join( " ", @cmd );
}

# Read the label and UUID together, from the exact GPT provider. A missing
# label field is a failed lookup, whereas an explicit empty label is valid.
sub gpt_label_provider {
    my ($disk, $slice) = @_;
    my $plan = growth_partition($disk, $slice) or return;
    my $info = checked_provider($plan, $slice->{'blocks'}) or return;
    return unless defined $info->{'label'};
    return $info;
}

# Override usage warnings only for a verified, top-level GPT provider.
# Bind the confirmation to the open mode and pool as well as the normal
# partition identity and original label. Never force GEOM to release it.
sub label_override_state {
    my ($disk, $slice, $provider, $devices) = @_;
    return unless $provider && ($provider->{'mode'} // '') =~ /\Ar\d+w\d+e\d+\z/;
    (undef, $devices) = build_zfs_devices_cache() unless $devices;
    my $member = $devices->{$slice->{'device'}};
    return if $member && $member->{ambiguous};
    my $pool = $member ? $member->{'pool'} : '';
    my @status = fdisk::device_status($slice->{'device'});
    my $boot = is_boot_partition($slice, $disk->{'mounts'}) ? 1 : 0;
    return unless $pool || $boot || $slice->{'used'} || $status[2]
      || $provider->{'mode'} ne 'r0w0e0';
    return join('|', $provider->{'mode'}, $pool, $boot, $slice->{'used'} // '',
        $status[2] ? 1 : 0);
}

sub table_backup_offer {
    return '' unless disk_access('partitions');
    my ($disk) = @_;
    return disk_action('backups.cgi', $text{'backup_now'}, $text{'backup_limits'},
          [['device', $disk->{'device'}], ['save', 1]]);
}

# A glabel stores metadata in the last sector. Only rename an existing
# persistent GEOM label. A UFS alias or a temporary label is insufficient.
sub persistent_geom_label {
    my ($device) = @_;
    return unless $device && has_command('glabel');
    my $out = disk_read('glabel dump ' . quote_path($device) . ' 2>/dev/null');
    return if $? || !$out || $out !~ /^\s*Magic string:\s*GEOM::LABEL\s*$/m;
    return $1 if $out =~ /^[ \t]*Label:[ \t]*([^\r\n]+)$/m;
    return;
}

# Set a partition label, distinct from a filesystem label.
sub set_partition_label {
    my (%args) = @_;
    my $disk   = $args{'disk'};
    my $slice  = $args{'slice'};
    my $part   = $args{'part'};    # optional
    my $label  = $args{'label'};
    return $text{'slice_label_empty'} unless defined $label && length $label;
    return $text{'slice_egone'} if $part;
    local $bsdfdisk_reads;  # Never reuse a pre-write sample for verification.
    my $scheme = $disk->{'scheme'} // '';
    return $text{nslice_etable} unless $scheme eq 'GPT' || $scheme eq 'MBR';
    my $invalid = label_input_error($scheme, $label);
    return $invalid if $invalid;
    my $dev = $slice->{'device'};
    my $cmd;
    if ($scheme eq 'GPT') {
        my $idx = _safe_uint($slice->{'number'});
        return $text{'slice_label_read'} unless $idx && $slice->{'write_uuid'}
          && defined $slice->{'write_label'};
        return undef if $slice->{'write_label'} eq $label;
        $cmd = "gpart modify -i $idx -l " . quotemeta($label)
             . " " . quote_path(disk_name($disk->{'device'}));
    }
    else {
        return $text{'slice_label_noglabel'} if $slice->{'scheme'}
          || @{ $slice->{'parts'} || [] } || !defined $args{'original_label'};
        $cmd = "glabel label " . quotemeta($label) . " " . quote_path($dev);
    }
    my $backup = backup_partition_tables($disk);
    return $backup if $backup;
    if ($scheme eq 'GPT') {
        my $before = gpt_label_provider($disk, $slice);
        return $text{'write_changed'} unless $before
          && $before->{'rawuuid'} eq $slice->{'write_uuid'}
          && $before->{'label'} eq $slice->{'write_label'};
        if ($args{'override_state'}) {
            my $state = label_override_state($disk, $slice, $before);
            return $text{'write_changed'} unless $state && $state eq $args{'override_state'};
        }
        else {
            return $text{'write_busy'} unless $before->{'mode'} eq 'r0w0e0';
        }
    }
    else {
        my $before = persistent_geom_label($dev);
        return $text{'write_changed'} unless defined $before && $before eq $args{'original_label'};
    }
    my $err = disk_write_command($cmd);
    return $err if $err;
    if ($scheme eq 'GPT') {
        my $after = gpt_label_provider($disk, $slice);
        return $text{'slice_label_verify'} unless $after
          && $after->{'rawuuid'} eq $slice->{'write_uuid'} && $after->{'label'} eq $label;
    }
    else {
        return $text{'slice_label_verify'} unless (persistent_geom_label($dev) // '') eq $label;
    }
    return undef;
}

sub remove_partition_label {
    my (%args) = @_;
    my $disk   = $args{'disk'};
    my $backup = backup_partition_tables($disk);
    return $backup if $backup;
    my $slice  = $args{'slice'};
    my $part   = $args{'part'};
    my $base   = $disk->{'device'};
    $base =~ s{^/dev/}{};
    my $ds = get_disk_structure($base);

    # GPT: remove label via gpart modify -l ""
    if ( $ds && $ds->{'scheme'} && $ds->{'scheme'} =~ /GPT/i ) {
        my $idx = $part ? undef : _safe_uint( $slice->{'number'} );
        if ( defined $idx ) {
            my $cmd = "gpart modify -i $idx -l \"\" " . quote_path($base);
            return disk_write_command($cmd);
        }
        return undef;
    }

    # MBR: remove glabel
    my $device = $part ? $part->{'device'} : $slice->{'device'};
    if ( $device && has_command('glabel') ) {
        my $existing = backquote_command(
            "glabel status 2>/dev/null | grep " . quote_path($device) );
        if ( $existing =~ /^(\S+)\s+/ ) {
            my $label = $1;
            my $cmd   = "glabel destroy " . quote_path($label);
            return disk_write_command($cmd);
        }
    }
    return undef;
}

# Get the current label for a slice/partition device (GPT label or glabel)
sub get_device_label_name {
    my (%args) = @_;
    my $disk   = $args{'disk'};
    my $slice  = $args{'slice'};
    my $device = $args{'device'} || ( $slice ? $slice->{'device'} : undef );
    return undef unless $device;

    # A GPT ID or filesystem alias must never become the editable GPT label.
    if ($disk && ($disk->{'scheme'} // '') eq 'MBR') {
        return undef if $slice && ($slice->{'scheme'} || @{ $slice->{'parts'} || [] });
        return persistent_geom_label($device);
    }
    my $base = $disk ? $disk->{'device'} : base_disk_device($device);
    if ($base) {
        $base =~ s{^/dev/}{};
        my $ds = $args{'disk_structure'} || get_disk_structure($base);
        if ( (($disk && $disk->{'scheme'}) || $ds->{'scheme'} || '') eq 'GPT' ) {
            my $idx = $slice ? slice_number($slice) : undef;
            if ( $idx && $ds->{'partitions'} && $ds->{'partitions'}->{$idx} ) {
                my $pl = $ds->{'partitions'}->{$idx}->{'label'};
                return $pl eq '(null)' ? '' : $pl if defined $pl;
            }
            if ( $idx && $ds->{'entries'} ) {
                foreach my $e ( @{ $ds->{'entries'} } ) {
                    next unless ( $e->{'type'} && $e->{'type'} eq 'partition' );
                    next
                      unless ( defined $e->{'index'} && $e->{'index'} == $idx );
                    return $e->{'label'} eq '(null)' ? '' : $e->{'label'};
                }
            }
            return undef;
        }
    }

    return undef;
}

sub preferred_device_path {
    my ($device) = @_;
    return $device unless $device;

    # Check for GPT label first
    if ( is_using_gpart() && -e "/dev/gpt" ) {
        my $gpt_label =
          backquote_command( "gpart list 2>/dev/null | grep -A 10 "
              . quote_path($device)
              . " | grep 'label:' | head -1" );
        if ( $gpt_label =~ /label:\s*(\S+)/ && $1 ne '(null)' ) {
            my $label_path = "/dev/gpt/$1";
            return $label_path if ( -e $label_path );
        }
    }

    # Check for glabel label
    if ( has_command('glabel') ) {
        my $glabel_out = backquote_command("glabel status 2>/dev/null");
        foreach my $line ( split( /\n/, $glabel_out ) ) {
            if ( $line =~ /^(\S+)\s+\S+\s+(.+)$/ ) {
                my ( $label, $provider ) = ( $1, $2 );
                $provider =~ s/^\s+|\s+$//g;
                if ( $provider eq $device || "/dev/$provider" eq $device ) {
                    my $label_path = "/dev/label/$label";
                    return $label_path if ( -e $label_path );
                }
            }
        }
    }

    # Check for UFS label
    my $ufs_label =
      backquote_command( "tunefs -p "
          . quote_path($device)
          . " 2>/dev/null | grep 'volume label'" );
    if ( $ufs_label =~ /volume label.*\[([^\]]+)\]/ && $1 ne '' ) {
        my $label_path = "/dev/ufs/$1";
        return $label_path if ( -e $label_path );
    }

    # Default: return original device
    return $device;
}

# A known signature, an explicit "not recognized" (empty string), or a
# failed probe (undef). An unrecognized partition may still contain data.
sub filesystem_signature {
    my ($dev) = @_;
    return undef unless $dev && has_command('fstyp');
    local $ENV{LC_ALL} = 'C';
    my $cmd = 'fstyp -u ' . quote_path($dev) . ' 2>&1';
    return '' if $bsdfdisk_reads && $bsdfdisk_reads->{"unrecognized:$dev"};
    my $out = disk_read($cmd);
    if ($? == 256 && defined $out
        && $out =~ /\A(?:fstyp: )?\Q$dev\E: filesystem not recognized\s*\z/) {
        $bsdfdisk_reads->{"unrecognized:$dev"} = 1 if $bsdfdisk_reads;
        return '';
    }
    return undef if $? || !defined $out;
    return undef unless $out =~ /\A([a-z0-9_+-]+)\s*\z/i;
    return lc $1;
}

sub gpt_filesystem_display {
    my ($part, $member, $disk) = @_;
    my $fs = $member ? 'zfs' : filesystem_signature($part->{'device'});
    my $declared = $part->{'type'};
    $declared =~ s/^freebsd-//;
    my $name = filesystem_name($fs);
    return ($fs, $text{exfat_signature} || $name)
        if ($fs // '') eq 'exfat' && $declared eq 'zfs';
    if ($disk && ($fs // '') eq 'ufs' && $declared eq 'ufs' && !$part->{used}) {
        my $plan = growth_partition($disk,$part);
        $name = $text{ufs_signature} if $plan && !ufs_view_info($plan);
    }
    $name .= ' (GPT: ' . uc($declared) . ')' if $declared =~ /\A(?:ufs|zfs)\z/ && ($fs // '') ne $declared;
    return ($fs, $name);
}

sub filesystem_name {
    my ($fs) = @_;
    return $text{fs_unknown} unless defined $fs;
    return $text{fs_not_recognized} unless length $fs;
    return 'EXT2/3/4' if $fs eq 'ext2fs';
    return 'FAT' if $fs eq 'msdosfs';
    return 'exFAT' if $fs eq 'exfat';
    return uc $fs;
}

sub detected_gpt_data_type {
    my ($fs) = @_;
    for my $type (qw(ms-basic-data linux-data freebsd-ufs freebsd-zfs)) {
        return $type if filesystem_matches_type($type,$fs);
    }
    return undef;
}

sub gpt_type_conflict {
    my ($match,$type) = @_;
    return $match && $type ne $match
        && $type =~ /\A(?:ms-basic-data|linux-data|freebsd-ufs|freebsd-zfs)\z/;
}

sub filesystem_matches_type {
    my ($type,$fs) = @_;
    return 0 unless $fs;
    return $fs =~ /\A(?:ext2fs|ext[234]|xfs|btrfs)\z/ if $type eq 'linux-data';
    return $fs =~ /\A(?:msdosfs|fat(?:12|16|32)?|exfat|ntfs)\z/ if $type eq 'ms-basic-data';
    return $type eq "freebsd-$fs";
}

# Webmin's PATH may omit the FreeBSD ports directory.
sub formatter_command {
    my ($tool) = @_;
    return $tool if has_command($tool);
    my $path = "/usr/local/sbin/$tool";
    return $path if has_command($path);
    return undef;
}

# All commands, options and expected fstyp families originate here. The
# request may select a key, never a program, argument string or device path.
sub data_formats {
    my ($type) = @_;
    return map { +{name=>"EXT$_",tool=>'mke2fs',package=>'e2fsprogs-core',args=>"-t ext$_ -F",signature=>'ext2fs',
        min=>($_ == 2 ? 1 : 16)} } (2,3,4) if $type eq 'linux-data';
    return () unless $type eq 'ms-basic-data';
    return (
        (map { +{name=>"FAT$_",tool=>'newfs_msdos',args=>"-F $_",signature=>'msdosfs',
             min=>($_ == 32 ? 33 : $_ == 16 ? 2 : 0)} } (12,16,32)),
        {name=>'exFAT',package=>'exfat-utils',tool=>formatter_command('mkexfatfs') ? 'mkexfatfs' : 'mkfs.exfat',
            args=>'',signature=>'exfat',min=>4},
        {name=>'NTFS',package=>'fusefs-ntfs',tool=>'mkntfs',args=>'-Q',signature=>'ntfs',min=>4}
    );
}

sub slice_formats {
    my ($disk,$slice) = @_;
    return () if $slice->{scheme} || @{$slice->{parts} || []} || !is_using_gpart();
    my $type = $slice->{type} // '';
    return data_formats($type) if ($disk->{scheme} // '') eq 'GPT';
    return () unless ($disk->{scheme} // '') eq 'MBR';
    return data_formats($type) if $type eq 'linux-data';
    my %mbr = (fat12=>'FAT12',fat16=>'FAT16',fat16lba=>'FAT16',
               fat32=>'FAT32',fat32lba=>'FAT32',ntfs=>'NTFS');
    return () unless $mbr{$type};
    return grep { $_->{name} eq $mbr{$type} || ($type eq 'ntfs' && $_->{name} eq 'exFAT') }
        data_formats('ms-basic-data');
}

sub data_format_reasons {
    my ($slice,$format,$fs) = @_;
    return $text{ufs_probe_error} unless defined $fs;
    return $text{data_protected} if $fs =~ /\A(?:zfs|geli|swap)\z/;
    my $tool = $format->{tool};
    my @reasons;
    push @reasons,text('data_small',$format->{min}) if $slice->{size} < $format->{min}*1048576;
    push @reasons,text('data_missing',$tool eq 'mkfs.exfat' ? 'mkexfatfs / mkfs.exfat' : $tool)
        unless formatter_command($tool);
    return @reasons;
}

sub data_format_button {
    my ($slice,$hidden,$disk) = @_;
    my $fs = filesystem_signature($slice->{device});
    my (@options,@notes,%why,%packages,@packages);
    for my $format (slice_formats($disk,$slice)) {
        my @reasons = data_format_reasons($slice,$format,$fs);
        my $name = $format->{name};
        push @options,[$name,$name,@reasons ? 'disabled' : ''];
        for my $reason (@reasons) {
            push @notes,$reason unless $why{$reason};
            push @{$why{$reason}},$name;
        }
        my $pkg = $format->{package};
        if ($pkg && !formatter_command($format->{tool})) {
            push @packages,$pkg unless $packages{$pkg};
            push @{$packages{$pkg}},$name;
        }
    }
    my $preferred = ($fs // '') eq 'exfat' ? 'exFAT'
                  : $slice->{type} =~ /^linux/ ? 'EXT4'
                  : $slice->{type} eq 'ntfs' ? 'NTFS'
                  : $slice->{size} >= 64*1048576 ? 'FAT32'
                  : $slice->{size} >= 4*1048576 ? 'FAT16' : 'FAT12';
    my @available = grep { !$_->[2] } @options;
    my ($choice) = grep { $_->[0] eq $preferred } @available;
    my $desc = ui_select('format',@available ? ($choice || $available[0])->[0] : '',
        \@options,undef,0,0,!@available,'aria-label="'.html_escape($text{data_format}).'"').
        ' '.html_escape(@available ? $text{data_hint} : $text{data_none});
    $desc .= '<div><small>'.html_escape(join(', ',@{$why{$_}}).' — '.$_).'</small></div>' for @notes;
    my $html = danger_controls(disk_action('format.cgi',$text{data_format},$desc,$hidden,!@available));
    for my $pkg (@packages) {
        my $why = !disk_access('install_tools') ? $text{pkg_denied}
                : !has_command('/usr/local/sbin/pkg') ? $text{pkg_missing} : '';
        my $hint = text('pkg_hint',join(', ',@{$packages{$pkg}}));
        $html .= disk_action('install_tool.cgi',text('pkg_review',$pkg),html_escape($why || $hint),
            $why ? '' : $hidden.ui_hidden('package',$pkg),$why);
    }
    return $html;
}

sub ufs_target_error {
    my ($disk, $object) = @_;
    return $text{ufs_type_required} if is_using_gpart() && ($disk->{scheme} // '') eq 'MBR'
        && !$object->{letter} && ($object->{type} // '') ne 'freebsd';
    return $text{'ufs_type_required'} if ($object->{'type'} // '') eq 'freebsd-zfs'
      || (($disk->{'scheme'} // '') eq 'GPT' && $object->{'type'} ne 'freebsd-ufs');
    my $fs = filesystem_signature($object->{'device'});
    return $text{'ufs_probe_error'} unless defined $fs;
    return $text{'ufs_zfs_member'} if $fs eq 'zfs';
    return undef;
}

sub detect_filesystem_type {
    my ($device) = @_;
    my $t = filesystem_signature($device) or return;

    # Prefer exact matches first
    return 'ufs'     if ( $t =~ /^(ufs|ffs)$/ );
    return 'msdosfs' if ( $t =~ /^(msdos|msdosfs|fat|fat32)$/ );
    return 'ext2fs'  if ( $t =~ /^(ext2|ext2fs|ext3|ext4)$/ );
    return 'zfs'     if ( $t eq 'zfs' );
    return 'swap'    if ( $t eq 'swap' );

    return $t || undef;
}

sub writable_pool_guid {
    my ($pool) = @_;
    return unless $pool =~ /\A[A-Za-z][A-Za-z0-9_.:-]*\z/;
    local $ENV{LC_ALL} = 'C';
    my $out = backquote_command('zpool list -Hp -o name,guid,health,readonly ' .
                                quote_path($pool) . ' 2>/dev/null');
    return if $? || !$out;
    return $1 if $out =~ /\A\Q$pool\E\h+([1-9]\d*)\h+ONLINE\h+off\s*\z/;
    return;
}

sub verify_create_pool {
    my ($pool,$form) = @_;
    my $guid = writable_pool_guid($pool);
    disk_error($text{pool_changed}) unless $guid && ($form->{parent} // '') eq $pool
        && ($form->{pool_guid} // '') eq $guid;
}

sub valid_dataset_leaf {
    my ($pool,$name) = @_;
    return defined($name) && length("$pool/$name") <= 255
        && $name =~ /\A[A-Za-z0-9_][A-Za-z0-9_.:-]*\z/ && $name !~ /\.\./;
}

# Compare the requested size and reservation in bytes without floating point
# rounding at the upper end of the ZFS size range.
sub zvol_bytes {
    my ($value) = @_;
    return unless defined $value && $value =~ /\A([0-9]{1,20})(?:\.([0-9]{1,18}))?([KMGTP]?)\z/i;
    my ($whole,$fraction,$unit) = ($1,$2 // '',uc $3);
    require Math::BigInt;
    my $bytes = Math::BigInt->new($whole.$fraction)->blsft(10 * index(' KMGTP',$unit));
    $bytes->bdiv(Math::BigInt->new(10)->bpow(length($fraction)));
    return if $bytes->is_zero() || $bytes->bcmp('18446744073709551615') > 0;
    return $bytes;
}

sub zfs_form_url {
    my ($disk, $slice, $part, $mode) = @_;
    my $url = 'newfs_form.cgi?device=' . urlize($disk->{device})
            . '&slice=' . urlize($slice->{number});
    $url .= '&part=' . urlize($part->{letter}) if $part;
    return $url . '&mode=' . $mode;
}

# Leave the response headers unsent until we can redirect to the refreshed list.
sub zfs_create_result {
    my ($url, $title, $message, $err) = @_;
    return redirect($url) unless defined $err;
    ui_print_header(undef, $title, '', "intro");
    print disk_result(0,$message), '<pre>', html_escape($err), '</pre>';
    ui_print_footer($url, $text{'pool_datasets'});
}

# FreeBSD NFSv4 ACLs. Only extend the three unambiguous base allow
# entries. A deny ACE must never become an inheritable allow ACE.
sub apply_acl_inheritance {
    my ($dataset, $skipped) = @_;
    local $ENV{LC_ALL} = 'C';
    my $ds = quote_path($dataset);
    my $props = backquote_command("zfs get -H -o property,value acltype,canmount,mounted,mountpoint $ds 2>&1");
    return $text{acl_probe}.' '.($props // '') if $? || !defined $props;
    my %values = $props =~ /^(acltype|canmount|mounted|mountpoint)\t([^\r\n]+)\r?$/mg;
    return $text{acl_probe} unless keys(%values) == 4;
    # A stale form may still request :fd on a deliberately unmounted child.
    # Never mount it or change the directory underneath its mount point.
    my $mp = $values{mountpoint};
    if ($skipped && ($mp =~ /\A(?:none|legacy)\z/
            || $values{canmount} =~ /\A(?:off|noauto)\z/
            || $values{acltype} =~ /\A(?:off|posix|posixacl)\z/)) {
        $$skipped = 1;
        return undef;
    }
    return $text{acl_type} unless ($values{acltype} // '') eq 'nfsv4';
    return $text{acl_mount} unless $values{canmount} eq 'on'
        && $values{mounted} eq 'yes' && $mp =~ m{\A/[^\r\n]+\z};
    return $text{ds_acl_missing} unless has_command('getfacl') && has_command('setfacl');
    my $mounts = backquote_command('zfs mount 2>&1');
    return $text{acl_mount} unless !$? && defined $mounts && $mounts =~ /^\Q$dataset\E\h+\Q$mp\E\h*$/m;
    my $path = quote_path($mp);
    my $acl = backquote_command("getfacl $path 2>&1");
    return $text{acl_read}.' '.($acl // '') if $? || !defined $acl;
    my %base;
    for (split /\n/,$acl) {
        next if /^\s*(?:#|$)/;
        my ($who,$perms,$flags) = /^\s*((?:owner|group|everyone)@):([a-zA-Z-]+):([-fd]*):allow\s*$/;
        return $text{acl_complex} unless $who && !$base{$who};
        $base{$who} = [$perms,$flags];
    }
    return $text{acl_complex} unless keys(%base) == 3;
    my @changes;
    for my $who (qw(owner@ group@ everyone@)) {
        my ($perms,$flags) = @{$base{$who}};
        next if $flags =~ /f/ && $flags =~ /d/;
        push @changes,join(':',$who,$perms,'fd','allow');
    }
    return undef unless @changes;
    my $cmd = 'setfacl -m '.quote_path(join(',',@changes))." $path";
    my $err = disk_write_command($cmd);
    return defined $err ? "$text{acl_set} $err" : undef;
}

sub get_zfs_device_info {
    my ($object) = @_;
    return unless $object && $object->{device};
    my (undef,$devices) = build_zfs_devices_cache();
    # Only a reported path or its verified GEOM target can authorize
    # dataset management. Partition label guesses are for display only.
    my $member = $devices->{$object->{device}};
    return $member && !$member->{ambiguous} ? $member : undef;
}

sub is_zfs_device {
    my ($object) = @_;
    return 0 unless ( $object && $object->{'device'} );

    # Trust explicit type hints first
    if ( defined $object->{'type'} && $object->{'type'} =~ /zfs/i ) {
        return 1;
    }
    return get_zfs_device_info($object) ? 1 : 0;
}

# FreeBSD's fsck dispatcher may not search the ports directory. Resolve
# the actual checker before offering a check and again on every POST.
sub filesystem_checker {
    my ($type) = @_;
    return unless $type && $type =~ /\A(?:ufs|msdosfs|ext2fs)\z/;
    my $tool = $type eq 'ext2fs' ? 'e2fsck' : "fsck_$type";
    return formatter_command($tool) || (has_command("/sbin/$tool") ? "/sbin/$tool" : undef);
}

sub checker_missing {
    my ($type) = @_;
    return $type eq 'ext2fs' ? $text{fsck_ext_missing} : text('data_missing',"fsck_$type");
}

# fstyp can still see an earlier filesystem at a reused starting block.
# Share the superblock check within the view, never with a write request.
sub ufs_view_info {
    my ($plan) = @_;
    return unless $plan->{sectorsize} && has_command('dumpfs');
    my $target = $plan->{target};
    my $capacity = $target->{blocks} * $plan->{sectorsize};
    my $key = "ufs:$target->{device}:$capacity";
    return $bsdfdisk_reads->{$key} if $bsdfdisk_reads && exists $bsdfdisk_reads->{$key};
    local $ENV{LC_ALL} = 'C';
    my $info = ufs_growth_info($target->{device}, $capacity);
    $bsdfdisk_reads->{$key} = $info if $bsdfdisk_reads;
    return $info;
}

# Keep operations on an existing UFS separate from destructive formatting.
sub show_ufs_management {
    my ($disk, $slice, $part, $editable, $hiddens, $st, $return_url) = @_;
    my $target = $part || $slice;
    return 0 unless $target->{type} eq 'freebsd-ufs'
        && (filesystem_signature($target->{device}) // '') eq 'ufs';
    my $plan = growth_partition($disk, $slice, $part);
    my $info = $editable && $plan ? ufs_view_info($plan) : undef;
    print '<section id="ufs-management">', ui_hr(), '<h4>',html_escape($text{ufs_manage}),'</h4>';
    if ($info) {
        print ui_table_start(html_escape($target->{device}), undef, 2);
        print ui_table_row($text{expand_name_ufs}, $info->{name});
        print ui_table_row($text{newfs_label}, html_escape(length($info->{label} // '') ? $info->{label} : '-'));
        print ui_table_row($text{ufs_id}, $info->{id});
        print ui_table_row($text{ufs_capacity}, nice_size($info->{size}));
        print ui_table_row($text{ufs_inside}, $info->{extra} ? nice_size($info->{extra}) : $text{ufs_full});
        print ui_table_end();
    }
    if ($editable) {
        my $unverified = $plan && !$info;
        print '<p role="alert"><strong>',html_escape($text{ufs_size_unknown}),'</strong></p>' if $unverified;
        print expansion_button('ufs', $hiddens) if $info && $info->{extra};
        show_existing_filesystem_buttons($hiddens, $st, $target, $return_url, $unverified);
    }
    else {
        print '<p>',html_escape($text{ufs_busy}),'</p>';
    }
    print '</section>';
    return 1;
}

sub show_filesystem_buttons {
    my ( $hiddens, $st, $object, $return_url, $disk, $managed ) = @_;
    my @formats = slice_formats($disk,$object);
    if (@formats) {
        print data_format_button($object,$hiddens,$disk);
        show_existing_filesystem_buttons($hiddens,$st,$object,$return_url);
        return;
    }
    my $blocked = ufs_target_error($disk, $object);
    my $hint = $text{part_newfsdesc};
    if (!$blocked && $object->{type} eq 'freebsd-ufs'
        && (filesystem_signature($object->{device}) // '') eq '') {
        $hint = $text{ufs_unrecognized}.' '.$hint;
    }
    my $format = disk_action( "newfs_form.cgi", $managed ? $text{ufs_reformat} : $text{part_newfs},
        $blocked || $hint, $hiddens, $blocked );
    print $blocked ? $format : danger_controls($format);
    show_existing_filesystem_buttons($hiddens, $st, $object, $return_url) unless $managed;
}

sub show_existing_filesystem_buttons {
    my ($hiddens, $st, $object, $return_url, $check_only) = @_;
    if ( $return_url && $return_url !~ m{^/} ) {
        $return_url = "/$module_name/$return_url";
    }

    # Offer fsck only when a filesystem is detectable and supported
    my $is_swap = ( @$st && $st->[1] eq 'swap' )
      || ( $object->{'type'} && $object->{'type'} =~ /freebsd-swap|^82$/i );
    my $fstype = $is_swap ? 'swap' : detect_filesystem_type($object->{device});
    return unless $fstype;
    if ($fstype =~ /\A(?:ufs|msdosfs|ext2fs)\z/ && !is_zfs_device($object))
    {
        my $tool = filesystem_checker($fstype);
        print disk_action( "fsck.cgi", $text{'part_fsck'},
            $tool ? $text{'part_fsckdesc'} : html_escape(checker_missing($fstype)),
            $hiddens, !$tool, $text{job_check} );
    }
    return if $check_only;
    if ( !@$st ) {
        my $preferred_dev = preferred_device_path( $object->{'device'} );
        if (   $object->{'type'} eq 'swap'
            or $object->{'type'} eq '82'
            or $object->{'type'} eq 'freebsd-swap' )
        {
            my $mount_h = ui_hidden( "newdev", $preferred_dev )
              . ui_hidden( "type", "swap" );
            $mount_h .= ui_hidden( "return", $return_url ) if ($return_url);
            print disk_action( "../mount/edit_mount.cgi",
                $text{'part_newmount2'}, $text{'part_mountmsg2'}, $mount_h );
        }
        else {
            my $can_mount =
              ( $fstype && $fstype ne 'zfs' && $fstype ne 'swap' ) ? 1 : 0;
            if ($can_mount) {
                my $mount_h = ui_hidden( "newdev", $preferred_dev )
                  . ui_hidden( "type", $fstype );
                $mount_h .= ui_hidden( "return", $return_url ) if ($return_url);
                print disk_action( "../mount/edit_mount.cgi",
                    $text{'part_newmount'}, $text{'part_mountmsg'}, $mount_h );
            }
        }
    }
}

#---------------------------------------------------------------------
# ZFS and GEOM related functions are largely unchanged.
sub get_all_zfs_info {

    # Wrapper built from the structured ZFS devices cache
    my ($devices) = @_;
    ( undef, $devices ) = build_zfs_devices_cache() unless $devices;
    my %zfs_info;
    foreach my $id ( keys %$devices ) {
        next unless $id =~ /^\/dev\//;    # focus on canonical /dev/* keys
        my $dev = $devices->{$id};
        if ($dev->{ambiguous}) {
            $zfs_info{$id} = $text{zfs_ambiguous};
            next;
        }
        my $suffix =
          ( $dev->{'vdev_type'} && $dev->{'vdev_type'} eq 'log' )
          ? '(log)'
          : '(data)';
        $zfs_info{$id} = $dev->{'pool'} . ' ' . $suffix;
    }
    return \%zfs_info;
}

# gpart can print a raw GPT identifier instead of a symbolic boot type.
sub partition_type_key {
    my ($type) = @_;
    my %boot = (
        'c12a7328-f81f-11d2-ba4b-00a0c93ec93b' => 'efi',
        '21686148-6449-6e6f-744e-656564454649' => 'bios-boot',
        '83bd6b9d-7f41-11dc-be0b-001560b84f0f' => 'freebsd-boot',
        '426f6f74-0000-11aa-aa11-00306543ecac' => 'apple-boot',
    );
    (my $key = lc($type // '')) =~ s/^!//;
    return $boot{$key} || $type;
}

sub get_type_description {
    my ($type) = @_;
    return $text{status_unknown} unless defined $type && length $type && $type ne '-';
    $type = partition_type_key($type);
    my %type_map = (
        'fat32lba'      => 'FAT32 (LBA)',
        'fat32'         => 'FAT32',
        'fat16'         => 'FAT16',
        'ntfs'          => 'NTFS / exFAT',
        'freebsd'       => 'FreeBSD',
        'freebsd-ufs'   => 'FreeBSD UFS',
        'freebsd-swap'  => 'FreeBSD Swap',
        'freebsd-vinum' => 'FreeBSD Vinum',
        'freebsd-zfs'   => 'FreeBSD ZFS',
        'freebsd-boot'  => 'FreeBSD Boot',
        'efi'           => 'EFI System',
        'bios-boot'     => 'BIOS Boot',
        'ms-basic-data' => 'Microsoft Basic Data (FAT/NTFS/exFAT)',
        'ms-reserved'   => 'Microsoft Reserved',
        'ms-recovery'   => 'Microsoft Recovery',
        'apple-ufs'     => 'Apple UFS',
        'apple-hfs'     => 'Apple HFS',
        'apple-boot'    => 'Apple Boot',
        'apple-raid'    => 'Apple RAID',
        'apple-label'   => 'Apple Label',
        'linux-data'    => 'Linux Data (ext2/3/4, xfs, btrfs, etc.)',
        'linux-swap'    => 'Linux Swap',
        'linux-lvm'     => 'Linux LVM',
        'linux-raid'    => 'Linux RAID',
    );
    (my $key = $type) =~ tr/-/_/;
    return $text{"format_$key"} || $type_map{$type} || $type;
}

sub get_disk_structure {
    my ($device) = @_;
    my $result   = { 'entries' => [], 'partitions' => {} };
    return $result unless is_using_gpart();
    my $cmd      = "gpart show -l " . quote_path($device) . " 2>&1";
    my $out      = disk_read($cmd);
    if ( $out =~ /=>\s*(\d+)\s+(\d+)\s+(\S+)\s+(\S+)\s+\(([^)]+)\)/ ) {
        my $start_block = $1;    # starting block
        my $size_blocks = $2;    # number of blocks
        $result->{'total_blocks'} =
          $start_block + $size_blocks;    # last addressable block + 1
        $result->{'device_name'} = $3;    # device name (e.g., da0)
        $result->{'scheme'}      = $4;    # GPT/MBR
        $result->{'size_human'}  = $5;    # human size from header
    }
    foreach my $line ( split( /\n/, $out ) ) {

        # Free space rows
        if ( $line =~ /^\s+(\d+)\s+(\d+)\s+-\s+free\s+-\s+\(([^)]+)\)/ ) {
            push @{ $result->{'entries'} },
              {
                'start'      => $1,
                'size'       => $2,
                'size_human' => $3,
                'type'       => 'free'
              };
            next;
        }

# Partition rows from `gpart show -l` have: start size index label
# [flags] (size_human)
# Some systems include optional tokens like "[active]" after the label.
# Accept them.
        if ( $line =~
            /^\s+(\d+)\s+(\d+)\s+(\d+)\s+(.+?)(?:\s+\[[^\]]+\])?\s+\(([^)]+)\)/
          )
        {
            push @{ $result->{'entries'} },
              {
                'start'      => $1,
                'size'       => $2,
                'index'      => $3,
                'label'      => $4,
                'size_human' => $5,
                'type'       => 'partition'
              };
        }
    }

    # Merge additional info from 'gpart list' directly, keyed by Name -> index
    my $list_out =
      disk_read( "gpart list " . quote_path($device) . " 2>/dev/null" );
    my ( %parts, $current_idx );
    foreach my $line ( split( /\n/, $list_out ) ) {
        if ( $line =~ /^\s*(?:\d+\.\s*)?Name:\s*(\S+)/i ) {
            my $name = $1;    # e.g., da0p2 or da0s2
            if ( $name =~ /[ps](\d+)$/ ) {
                $current_idx = int($1);
                $parts{$current_idx} ||= { name => $name };
            }
            else {
                undef $current_idx;    # not a partition provider line
            }
        }
        elsif ( defined $current_idx && $line =~ /^\s*Index:\s*(\d+)/i ) {

            # Optional cross-check; ignore value and trust Name-derived index
            next;
        }
        elsif ( defined $current_idx && $line =~ /^\s*label:\s*(.*?)\s*$/i ) {
            $parts{$current_idx}->{'label'} = $1 eq '(null)' ? '' : $1;
        }
        elsif ( defined $current_idx && $line =~ /^\s*type:\s*(\S+)/i ) {
            $parts{$current_idx}->{'type'} = $1;
        }
        elsif ( defined $current_idx && $line =~ /^\s*rawtype:\s*(\S+)/i ) {
            $parts{$current_idx}->{'rawtype'} = $1;
        }
        elsif ( defined $current_idx && $line =~ /^\s*length:\s*(\d+)/i ) {
            $parts{$current_idx}->{'length'} = $1;
        }
        elsif ( defined $current_idx && $line =~ /^\s*offset:\s*(\d+)/i ) {
            $parts{$current_idx}->{'offset'} = $1;
        }
        elsif ( $line =~ /Sectorsize:\s*(\d+)/i ) {
            $result->{'sectorsize'} = int($1);
        }
        elsif ( !defined $current_idx && $line =~ /Mediasize:\s*(\d+)/i ) {
            $result->{'mediasize'} = int($1);
        }
    }
    $result->{'partitions'} = \%parts;
    foreach my $entry ( @{ $result->{'entries'} } ) {
        next unless ( $entry->{'type'} eq 'partition' && $entry->{'index'} );
        my $idx = $entry->{'index'};
        if ( $parts{$idx} ) {

            # Explicitly empty and "0" are both valid gpart list results.
            if ( defined $parts{$idx}->{'label'} ) {
                $entry->{'label'} = $parts{$idx}->{'label'};
            }

            # Attach resolved type (rawtype/type) for downstream consumers
            $entry->{'part_type'} =
                 $parts{$idx}->{'type'}
              || $parts{$idx}->{'rawtype'}
              || $entry->{'part_type'};

            # Also store rawtype for downstream consumers
            $entry->{'rawtype'} = $parts{$idx}->{'rawtype'}
              if ( $parts{$idx}->{'rawtype'} );
        }
    }
    return $result;
}

# diskinfo prints values before their comments in verbose mode.
sub _disk_geometry {
    my ($device) = @_;
    my $dev = quote_path( disk_name($device) );
    my $out = backquote_command("diskinfo $dev 2>/dev/null");
    return ($1, $2) if $out =~ /^\S+\s+([1-9]\d*)\s+([1-9]\d*)\b/;

    my $verbose = backquote_command("diskinfo -v $dev 2>/dev/null");
    my ($ss) = $verbose =~ /^\s*(\d+)\s+#\s*sectorsize\b/im;
    my ($size) = $verbose =~ /^\s*(\d+)\s+#\s*mediasize in bytes\b/im;
    my ($model) = $verbose =~ /^\s*(.+?)\s+#\s*Disk descr\b/im;
    ($ss) = $verbose =~ /sectorsize:\s*(\d+)/i unless $ss;
    ($size) = $verbose =~ /mediasize in bytes:\s*(\d+)/i unless $size;
    ($model) = $verbose =~ /descr:\s*(.*)/i unless $model;
    return ( $ss, $size, $model );
}

sub get_disk_sectorsize {
    my ($device) = @_;
    my ($ss) = _disk_geometry($device);
    return $ss if $ss;
    return undef unless is_using_gpart();
    my $ds = get_disk_structure( disk_name($device) );
    return $ds->{'sectorsize'};
}

# Derive the base disk device (e.g., /dev/da0 from /dev/da0p2)
sub base_disk_device {
    my ($device) = @_;
    return undef unless $device;
    my $d = $device;
    $d =~ s{^/dev/}{};
    $d =~ s{(p|s)\d+.*$}{};    # strip partition/slice suffix
    return "/dev/$d";
}

# Compute bytes from a block count for a given device
sub bytes_from_blocks {
    my ( $device, $blocks ) = @_;
    return undef unless defined $blocks;
    my $base = base_disk_device($device)  || $device;
    my $ss   = get_disk_sectorsize($base) || 512;
    return $blocks * $ss;
}

# Safe wrapper for nice_size that ensures bytes input
# Accepts either raw bytes or (device, blocks) pair
sub safe_nice_size {
    my ( $arg1, $arg2 ) = @_;
    my $bytes;
    if ( defined $arg2 ) {

        # Called as (device, blocks)
        $bytes = bytes_from_blocks( $arg1, $arg2 );
    }
    else {
        # Called as (bytes)
        $bytes = $arg1;
    }
    return '-' unless defined $bytes && $bytes >= 0;
    my $s = nice_size($bytes);

    # Normalize IEC suffixes to SI-style labels if present
    $s =~ s/\bKiB\b/KB/g;
    $s =~ s/\bMiB\b/MB/g;
    $s =~ s/\bGiB\b/GB/g;
    $s =~ s/\bTiB\b/TB/g;
    $s =~ s/\bPiB\b/PB/g;
    $s =~ s/\bEiB\b/EB/g;
    return $s;
}

sub zfs_detail_name {
    my ($name,$dataset) = @_;
    my $label = html_escape($name);
    return $label unless defined(&foreign_available) && foreign_available('zfsmanager')
        && defined(&module_root_directory) && -f module_root_directory('zfsmanager').'/status.cgi';
    my $arg = $dataset ? 'zfs' : 'pool';
    return '<a href="../zfsmanager/status.cgi?'.$arg.'='.urlize($name).'">'.$label.'</a>';
}

# Title and optional footer are rendered by the caller. Probe values are text.
sub storage_summary {
    my ($title,$fields,$footer) = @_;
    my %colors = (good=>'success',warn=>'warning',bad=>'danger',unknown=>'neutral');
    my @tiles = map {
        my ($key,$val,$signal) = @$_;
        +{label=>$text{$key},value=>$val // $text{status_unknown},state=>$colors{$signal // ''}}
    } @$fields;
    unless (defined(&ui_stats) && defined(&ui_card)) {
        return ui_table_start($title,undef,2)
            . join('',map { ui_table_row($_->{label},html_escape($_->{value})) } @tiles)
            . ui_table_end() . ($footer // '');
    }
    my $style = <<'HTML';
<style>
.bsd-storage {margin:1em 0;overflow-wrap:anywhere;font-variant-numeric:tabular-nums}
.bsd-storage .ui_stats {display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,11em),1fr));gap:.75em}
.bsd-storage .ui_stat {min-width:0}
.bsd-storage progress {width:clamp(0em,100% - 5em,24em);accent-color:#7950ae;vertical-align:middle;margin-inline-end:.65em}
</style>
HTML
    return $style.ui_card({class=>'bsd-storage',title_html=>$title,
        body=>ui_stats(\@tiles,{small=>1,shape=>'rounded'}),footer=>$footer});
}

# Match the datasets tab: count all descendants, excluding the pool root.
sub zfs_dataset_counts {
    my ($pool) = @_;
    return unless defined $pool && $pool =~ /\A[A-Za-z][A-Za-z0-9_.:-]*\z/ && has_command('zfs');
    my $out = disk_read('zfs list -H -r -t filesystem,volume -o name,type ' .
                        quote_path($pool) . ' 2>/dev/null');
    return if $? || !defined $out;
    my %counts = (filesystem => 0, volume => 0);
    my $roots = 0;
    for my $line (split /\r?\n/, $out) {
        if ($line eq "$pool\tfilesystem") {
            $roots++;
            next;
        }
        return unless $line =~ m{\A\Q$pool\E/[^\t\@#]+\t(filesystem|volume)\z};
        $counts{$1}++;
    }
    return unless $roots == 1;
    return @counts{qw(filesystem volume)};
}

sub zfs_member_summary {
    my ($disk,$device,$m) = @_;
    return '' unless $m;
    return ui_alert_box($text{zfs_ambiguous},'warning') if $m->{ambiguous};
    my $signal = sub { !defined $_[0] ? 'unknown' : $_[0] eq 'ONLINE' ? 'good'
                       : $_[0] =~ /^(FAULTED|UNAVAIL|OFFLINE)$/ ? 'bad' : 'warn' };
    my ($filesystems, $volumes) = zfs_dataset_counts($m->{pool});
    my @status = (['status_pool',$m->{health},$signal->($m->{health})],
                  ['status_member',$m->{state},$signal->($m->{state})],
                  ['status_role',join(' / ',grep { defined && length } @$m{qw(vdev_type vdev_group)})],
                  ['status_filesystems',$filesystems]);
    my @counters;
    for my $key (qw(read write cksum)) {
        my $n = $m->{$key};
        $n = undef unless defined $n && $n =~ /\A\d+(?:\.\d+)?[KMGTPE]?\z/;
        push @counters, ["status_$key",$n,defined $n && $n ne '0' ? 'bad' : undef];
    }
    push @counters, ['status_volumes',$volumes];
    my @paths = ($m->{path} && $m->{path} ne $device ? ($m->{path}) : (),$device,$disk);
    my $foot = '<code>'.join(' &rarr; ',map { html_escape($_) } @paths).'</code>';
    if (my $scan = $m->{scan}) {
        $foot .= '<div style="margin-top:.65em"><strong>'.html_escape(
            $scan =~ /paused/i ? $text{status_paused} : $text{status_scan}).'</strong> '.html_escape($scan).'</div>';
        if (defined $m->{progress}) {
            my $p = $m->{progress};
            $foot .= '<progress max="100" value="'.$p.'" aria-label="'.html_escape($text{status_scan}).'"></progress>'.$p.'%';
        }
    }
    my %tone = (good=>'success',warn=>'warning',bad=>'danger');
    my $html = <<'HTML';
<style>
.bsd-pool {margin:1em 0;border:1px solid rgba(128,128,128,.34);border-radius:.35em;overflow-wrap:anywhere}
.bsd-pool .bsd-title,.bsd-pool .bsd-detail {padding:.6em .85em;background:rgba(128,128,128,.07)}
.bsd-pool .bsd-title {font-weight:600;font-size:1.12em}
.bsd-pool .bsd-tables {display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,25em),1fr))}
.bsd-pool table {width:100%;margin:0;border-collapse:collapse;table-layout:fixed;font-variant-numeric:tabular-nums}
.bsd-pool table th,.bsd-pool table td {padding:.5em .9em;text-align:left;border-top:1px solid rgba(128,128,128,.22)}
.bsd-pool table th {width:52%;font-weight:500}
.bsd-pool table td {font-weight:600}
.bsd-pool progress {width:min(75%,24em);accent-color:#7950ae;vertical-align:middle;margin-inline-end:.65em}
</style>
HTML
    $html .= '<section class="bsd-pool"><div class="bsd-title">ZFS &middot; '.zfs_detail_name($m->{pool}).'</div><div class="bsd-tables">';
    for my $group (\@status, \@counters) {
        $html .= '<table><tbody>';
        for my $field (@$group) {
            my ($key,$val,$signal) = @$field;
            my $color = $tone{$signal // ''};
            my $class = $color ? qq{ class="text-$color ui_fg_$color"} : '';
            $html .= '<tr><th scope="row">'.html_escape($text{$key})."</th><td$class>".
                html_escape($val // $text{status_unknown}).'</td></tr>';
        }
        $html .= '</tbody></table>';
    }
    return $html.'</div><div class="bsd-detail">'.$foot.'</div></section>';
}

sub smart_summary {
    my ($raw,$unsupported) = @_;
    my ($state) = $raw =~ /(?:test result|Health Status):\h*(FAILED|PASSED|OK)\b/i;
    $state = undef if $unsupported;
    my ($temp) = $raw =~ /^\h*(?:Current Drive )?Temperature:\h*(-?\d+)\h*(?:Celsius|C)\b/im;
    ($temp) = $raw =~ /^\h*(?:194|190)\h+(?:\S+\h+){8}(-?\d+)\b/m unless defined $temp;
    return storage_summary('SMART',[
        ['status_health',$state,!$state ? 'unknown' : uc($state) eq 'FAILED' ? 'bad' : 'good'],
        ['status_temp',defined $temp ? text('status_celsius',$temp) : undef]
    ]);
}

sub build_zfs_devices_cache {
    local $ENV{LC_ALL} = 'C';
    my ($health,$scan,$progress);
    my %reported;
    my %pools;
    my %devices;
    my %groups;
    return (\%pools, \%devices) unless has_command('zpool');
    my $out = disk_read('zpool status 2>/dev/null');
    my (
        $current_pool,       $in_config,   $current_vdev_type,
        $current_vdev_group, $is_mirrored, $is_raidz,
        $raidz_level,        $is_single,   $is_striped,
        $vdev_count
    );
    $current_vdev_type = 'data';
    foreach my $line ( split( /\n/, $out ) ) {
        if ( $line =~ /^\s*pool:\s+(\S+)/ ) {
            $current_pool         = $1;
            ($health,$scan,$progress) = ();
            $pools{$current_pool} = 1;
            $in_config            = 0;
            $current_vdev_type    = 'data';
        }
        elsif ($line =~ /^\s*state:\s+(\S+)/) { $health = $1; }
        elsif ($line =~ /^\s*scan:\s+(.+)/) { $scan = $1; }
        elsif (!$in_config && $scan && $line =~ /(\d+(?:\.\d+)?)% done/) {
            $progress = $1 if $1 <= 100;
        }
        elsif ($line =~ /^\s*errors:/) { $in_config = 0; }
        elsif ( $line =~ /^\s*config:/ ) {
            $in_config          = 1;
            $current_vdev_group = undef;
            $is_mirrored        = 0;
            $is_raidz           = 0;
            $raidz_level        = 0;
            $is_single          = 0;
            $is_striped         = 0;
            $vdev_count         = 0;
        }
        elsif ($in_config && $line =~ /^\s*(special|dedup)\s*$/) {
            $current_vdev_type = $1;
            $current_vdev_group = undef;
        }
        elsif ( $in_config and $line =~ /^\s*logs\s*$/ ) {
            $current_vdev_type  = 'log';
            $current_vdev_group = undef;
        }
        elsif ( $in_config and $line =~ /^\s*cache\s*$/ ) {
            $current_vdev_type  = 'cache';
            $current_vdev_group = undef;
        }
        elsif ( $in_config and $line =~ /^\s*spares\s*$/ ) {
            $current_vdev_type  = 'spare';
            $current_vdev_group = undef;
        }
        elsif ( $in_config and $line =~ /^\s+mirror-(\d+)/ ) {
            $current_vdev_group = "mirror-$1";
            $is_mirrored        = 1;
            $is_raidz           = 0;
            $is_single          = 0;
            $is_striped         = 0;
            $vdev_count         = 0;
        }
        elsif ( $in_config and $line =~ /^\s+raidz(\d+)?-(\d+)/ ) {
            $current_vdev_group = "raidz" . ( $1 || "1" ) . "-$2";
            $is_mirrored        = 0;
            $is_raidz           = 1;
            $raidz_level        = $1 || 1;
            $is_single          = 0;
            $is_striped         = 0;
            $vdev_count         = 0;
        }
        elsif ( $in_config and $line =~ /^\s+(\S+)\s+(\S+)(?:\s+(\S+)\s+(\S+)\s+(\S+))?/ ) {
            my ($device,$state,$read,$write,$cksum) = ($1,$2,$3,$4,$5);
            next if $device eq 'NAME' && $state eq 'STATE';
            $device =~ s{^/dev/}{};
            next
              if ( $device eq $current_pool
                or $device =~ /^mirror-/
                or $device =~ /^raidz\d*-/ );
            if   ($current_vdev_group) { $vdev_count++; }
            else                       { $is_single = 1; }
            $devices{$device} = {
                path => "/dev/$device", health => $health, state => $state,
                read => $read, write => $write, cksum => $cksum,
                scan => $scan, progress => $progress,
                'pool'        => $current_pool,
                'vdev_type'   => $current_vdev_type,
                'is_mirrored' => $is_mirrored,
                'is_raidz'    => $is_raidz,
                'raidz_level' => $raidz_level,
                'is_single'   => $is_single,
                'is_striped'  => $is_striped,
                'vdev_group'  => $current_vdev_group,
                'vdev_count'  => $vdev_count
            };
            push @{$reported{"/dev/$device"}}, $devices{$device};
            push @{ $groups{"$current_pool/$current_vdev_group"} }, $devices{$device}
              if $current_vdev_group;
            $devices{"gpt/$device"} = $devices{$device}
              if ( $device !~ /^gpt\// );
            $devices{"/dev/$device"} = $devices{$device};

            if ( $device !~ /^gpt\// ) {
                $devices{"/dev/gpt/$device"} = $devices{$device};
            }
            $devices{ lc($device) } = $devices{$device};
            if ( $device !~ /^gpt\// ) {
                $devices{ "gpt/" . lc($device) }      = $devices{$device};
                $devices{ "/dev/gpt/" . lc($device) } = $devices{$device};
            }
        }
    }
    # All aliases reference the same record. Set the final count once the
    # last member has been seen, including on the first row of the group.
    for my $members (values %groups) {
        $_->{'vdev_count'} = scalar @$members for @$members;
    }
    # Only resolve names actually printed by ZFS, never synthetic GPT aliases.
    my (%conflicts,%resolved);
    my $aliases = geom_partition_aliases(\%conflicts);
    for my $path (keys %reported) {
        my $records = $reported{$path};
        my $entry = @$records == 1 && !$conflicts{$path}
            ? $records->[0] : { ambiguous => 1 };
        $devices{$path} = $entry;
        my @targets = $conflicts{$path} ? keys %{$conflicts{$path}} : ($aliases->{$path} || $path);
        for my $target (@targets) {
            $resolved{$target} = exists $resolved{$target} ? { ambiguous => 1 } : $entry;
        }
    }
    for my $target (keys %resolved) {
        (my $short = $target) =~ s{^/dev/}{};
        $devices{$short} = $devices{$target} = $resolved{$target};
    }
    return ( \%pools, \%devices );
}

sub get_format_type {
    my ($part) = @_;
    if ( $part->{'type'} =~ /^freebsd-/ ) {
        return get_type_description( $part->{'type'} );
    }
    return get_type_description( $part->{'type'} ) || $part->{'type'};
}

# Keep the table's declaration independent of signatures and current use.
sub classify_partition_row {
    my (%args) = @_;
    # GEOM has already resolved aliases. A user-supplied label alone must
    # never associate a partition with another provider's pool.
    my $zdev = $args{device} ? $args{zfs_devices}{$args{device}} : undef;
    my $type = $args{entry_part_type};
    my $raw = $args{entry_rawtype} // '';
    $type = $raw if length($raw) && (!$type || $type eq '-' || $type eq 'unknown');
    $type = partition_type_key($type);
    my $format = get_type_description($type);
    my $usage = $args{used} || $text{part_nouse};
    my $role = '-';
    return ($format,$text{zfs_ambiguous},'-') if $zdev && $zdev->{ambiguous};
    if ($zdev) {
        my $inzfs_txt = $text{'disk_inzfs'};
        my $z_mirror  = $text{'disk_zfs_mirror'};
        my $z_stripe  = $text{'disk_zfs_stripe'};
        my $z_single  = $text{'disk_zfs_single'};
        my $z_data    = $text{'disk_zfs_data'};
        my $z_log     = $text{'disk_zfs_log'};
        my $z_cache   = $text{'disk_zfs_cache'};
        my $z_spare   = $text{'disk_zfs_spare'};
        $usage = $inzfs_txt . ' ' . $zdev->{'pool'};
        my $vt  = $zdev->{'vdev_type'};
        my $cnt = $zdev->{'vdev_count'} || 0;
        if    ( $vt eq 'log' )   { $role = $z_log; }
        elsif ( $vt eq 'cache' ) { $role = $z_cache; }
        elsif ( $vt eq 'spare' ) { $role = $z_spare; }
        elsif ( $zdev->{'is_mirrored'} ) {
            $role = $z_mirror;
            $role .= ' (' . text('disk_group_count', $cnt) . ')' if $cnt;
        }
        elsif ( $zdev->{'is_raidz'} ) {
            my $lvl = $zdev->{'raidz_level'} || 1;
            $role = 'RAID-Z' . $lvl;
            $role .= ' (' . text('disk_group_count', $cnt) . ')' if $cnt;
        }
        elsif ( $zdev->{'is_striped'} ) {
            $role = $z_stripe;
            $role .= ' (' . text('disk_group_count', $cnt) . ')' if $cnt;
        }
        elsif ( $zdev->{'is_single'} ) { $role = $z_single; }
        else                           { $role = $z_data; }
        return ( $format, $usage, $role );
    }

    if (($type // '') =~ /\A(?:efi|bios-boot|freebsd-boot|apple-boot|netbsd-boot|openbsd-boot)\z/i) {
        $role = $text{disk_boot};
    }
    elsif (($type // '') =~ /\A(?:(?:freebsd|linux)-)?swap\z/i) {
        $role = $text{disk_swap_role};
        $usage = $text{disk_swap} if $usage eq 'swap';
    }
    return ( $format, $usage, $role );
}

# list_partition_types()
# Returns a list suitable for ui_select: [ [ value, label ], ... ]
# Adapts to whether the system uses gpart (GPT) or legacy disklabel.
sub list_partition_types {
    my ($scheme) = @_;
    if ( is_using_gpart() ) {

# BSD-on-MBR inner label (used when creating sub-partitions inside an MBR slice)
        if ( defined $scheme && $scheme =~ /BSD/i ) {
            return (
                [ 'freebsd-ufs',   get_type_description('freebsd-ufs') ],
                [ 'freebsd-zfs',   get_type_description('freebsd-zfs') ],
                [ 'freebsd-swap',  get_type_description('freebsd-swap') ],
                [ 'freebsd-vinum', get_type_description('freebsd-vinum') ],
            );
        }

# If outer scheme is not GPT (e.g. MBR), present MBR partition types for
# top-level slices
        if ( defined $scheme && $scheme !~ /GPT/i ) {
            my @mbr_types = (
                [ 'freebsd',    get_type_description('freebsd') ],
                map({ [$_,get_type_description($_)] } qw(fat32lba fat32 fat16 ntfs linux-data)),
                [ 'linux-swap', get_type_description('linux-swap') ],
                [ 'efi',        get_type_description('efi') ],
            );
            return @mbr_types;
        }

        # Default GPT types (common, practical choices)
        my @gpt_types = (
            [ 'efi',           get_type_description('efi') ],
            [ 'bios-boot',     get_type_description('bios-boot') ],
            [ 'freebsd-boot',  get_type_description('freebsd-boot') ],
            [ 'freebsd-zfs',   get_type_description('freebsd-zfs') ],
            [ 'freebsd-ufs',   get_type_description('freebsd-ufs') ],
            [ 'freebsd-swap',  get_type_description('freebsd-swap') ],
            [ 'freebsd-vinum', get_type_description('freebsd-vinum') ],
            [ 'ms-basic-data', get_type_description('ms-basic-data') ],
            [ 'ms-reserved',   get_type_description('ms-reserved') ],
            [ 'ms-recovery',   get_type_description('ms-recovery') ],
            [ 'linux-data',    get_type_description('linux-data') ],
            [ 'linux-swap',    get_type_description('linux-swap') ],
            [ 'linux-lvm',     get_type_description('linux-lvm') ],
            [ 'linux-raid',    get_type_description('linux-raid') ],
            [ 'apple-boot',    get_type_description('apple-boot') ],
            [ 'apple-hfs',     get_type_description('apple-hfs') ],
            [ 'apple-ufs',     get_type_description('apple-ufs') ],
            [ 'apple-raid',    get_type_description('apple-raid') ],
            [ 'apple-label',   get_type_description('apple-label') ],
        );
        return @gpt_types;
    }
    else {
        # Legacy BSD disklabel types
        my @label_types = (
            [ '4.2BSD', 'FreeBSD UFS' ],
            [ 'swap',   'Swap' ],
            [ 'unused', 'Unused' ],
            [ 'vinum',  'FreeBSD Vinum' ],
        );
        return @label_types;
    }
}

sub get_partition_role {
    my ( $part, $zfs_info, $mounts ) = @_;
    $mounts ||= [ mount::list_mounted() ];
    if ( is_boot_partition($part, $mounts) ) { return $text{'part_boot'}; }
    $zfs_info ||= get_all_zfs_info();
    return $text{zfs_ambiguous} if $zfs_info->{$part->{device}}
        && $zfs_info->{$part->{device}} eq $text{zfs_ambiguous};
    if (    $zfs_info->{ $part->{'device'} }
        and $zfs_info->{ $part->{'device'} } =~ /\(log\)$/ )
    {
        return $text{'part_zfslog'};
    }
    if ( $zfs_info->{ $part->{'device'} } ) {
        return $text{'part_zfsdata'};
    }
    foreach my $m (@$mounts) {
        if ( $m->[1] eq $part->{'device'} ) {
            return text( 'part_mounted', html_escape($m->[0]) );
        }
    }
    return $text{'part_unused'};
}

# Bind both the review and the final check to physical media, not just
# the device number that FreeBSD may reuse after a USB disconnect.
sub verified_disk_media {
    my ($disk) = @_;
    require Digest::SHA;
    my $device = $disk->{device};
    my $base = disk_name($device);
    local $bsdfdisk_reads;
    my $g = get_detailed_disk_info($device) or return;
    my $id = $g->{ident} || $g->{lunid} || '';
    return if ($g->{geom_name} // '') ne $base
        || $id =~ /\A\s*(?:-|\(null\)|unknown|0+)?\s*\z/i
        || !$g->{mediasize_bytes} || $g->{mediasize_bytes} != $disk->{size}
        || !$g->{sectorsize} || $g->{sectorsize} != $disk->{sectorsize};
    $g->{identity} = Digest::SHA::sha256_hex(join "\0", $device,
        map { $g->{$_} // '' } qw(ident lunid descr mediasize_bytes sectorsize));
    return $g;
}

sub geom_access_style {
    return <<'HTML';
<style>
button.bsd-access-info {
    all: unset !important;
    color: #2772bb !important;
    cursor: help !important;
    padding-inline: .2em !important;
}
button.bsd-access-info:focus-visible { outline: 2px solid currentColor !important; }
#bsd-access-help {
    display: none;
    box-sizing: border-box;
    width: min(34em, calc(100vw - 2rem));
    padding: .8em 1em;
    border: 1px solid #8794a5;
    border-radius: .5em;
    box-shadow: 0 .25em 1em #0002;
    white-space: normal;
    overflow-wrap: anywhere;
    line-height: 1.5;
}
#bsd-access-help:popover-open { display: block; }
</style>
HTML
}

sub geom_access_mode {
    my ($raw) = @_;
    $raw //= '';
    my $code = length($raw) ? ' <code>'.html_escape($raw).'</code>' : '';
    return html_escape($text{disk_unknown}).$code unless $raw =~ /\Ar(\d+)w(\d+)e(\d+)\z/;
    my ($read,$write,$exclusive) = ($1,$2,$3);
    my $busy = $read || $write || $exclusive;
    my $label = $busy ? text('disk_access_counts',$read,$write,$exclusive) : $text{disk_idle};
    my $color = $busy ? '#cb8300' : '#258251';
    my $help = html_escape($text{disk_access_help});
    # Authentic styles details/summary as full-width section headers.
    # Keep the value inline and the opened help outside the table layout.
    my $mode = html_escape($text{disk_mode});
    return qq{<span title="$help"><span aria-hidden="true" style="color:$color">&#9679;</span> }.
        html_escape($label).$code.
        qq{ <button type="button" class="bsd-access-info" popovertarget="bsd-access-help" }.
        qq{aria-label="$mode" aria-describedby="bsd-access-help">&#9432;</button></span>}.
        qq{<span id="bsd-access-help" popover="auto">$help</span>};
}

# daN alone identifies a direct access device, not its transport. Match
# the exact peripheral and its own CAM bus, even with multiple USB drives.
sub usb_media_type {
    my ($device,$g) = @_;
    my $name = disk_name($device);
    return unless $name =~ /\Ada\d+\z/;
    my $flash = ($g->{descr} // '') =~ /\b(?:DataTraveler\w*|USB\s+Flash\s+(?:Disk|Drive)|Cruzer\w*|JetFlash\w*|FlashDisk|Pen\s*Drive)\b/i;
    return $text{disk_usb_flash} if $flash && !($g->{rotationrate} // 0);
    return unless has_command('camcontrol');
    local $ENV{LC_ALL} = 'C';
    my $out = disk_read('camcontrol devlist -v 2>/dev/null');
    return if $? || !defined $out;
    my %usb;
    for (split /\n/, $out) {
        $usb{$1} = 1 if /^\s*(scbus\d+)\s+on\s+(?:umass-sim|uas)\d+\b/;
        next unless /\bat (scbus\d+) target \d+ lun \d+\s+\(([^()]*)\)\s*$/;
        my ($bus,$devices) = ($1,$2);
        return $text{disk_usb} if $usb{$bus} && grep { $_ eq $name } split /\s*,\s*/, $devices;
    }
    return;
}

# Read the capability only for the disk being viewed. A missing response
# (common with USB bridges) gives no evidence for or against support.
sub geom_detail_rows {
    my ($device,$g) = @_;
    my $trim = $g->{candelete};
    my $rate = $g->{rotationrate};
    if (!defined($trim) && has_command('diskinfo')) {
        local $ENV{LC_ALL} = 'C';
        my $out = disk_read('diskinfo -v '.quote_path(disk_name($device)).' 2>/dev/null');
        if (!$? && defined $out) {
            $trim = lc($1) eq 'yes' ? 1 : 0
                if $out =~ /^\h*(Yes|No)\h+#\h*TRIM\/UNMAP support\h*$/im;
            $rate //= $1 if $out =~ /^\h*(\d+)\h+#\h*Rotation rate in RPM\h*$/im;
        }
    }
    my $media = !defined($rate) ? $text{disk_unknown}
              : $rate == 0 ? $text{disk_nonrotating} : "$rate $text{disk_rpm}";
    my $usb = usb_media_type($device,$g);
    if ($usb) {
        $media = defined($rate) && ($rate > 0 || $usb eq $text{disk_usb})
            ? "$text{disk_usb} ($media)" : $usb;
    }
    my $support = !defined($trim) ? $text{disk_unknown}
                : $trim ? $text{disk_supported} : $text{disk_unsupported};
    my $value = sub {
        my ($key) = @_;
        return html_escape(length($g->{$key} // '') ? $g->{$key} : $text{disk_unknown});
    };
    my $bytes = sub {
        my ($n) = @_;
        return defined($n) ? "$n $text{disk_bytes}" : $text{disk_unknown};
    };
    my $stripe = $g->{stripesize} || $g->{stripeoffset};
    # Authentic distributes the first half of the fields to the left column.
    return ui_table_row($text{disk_mediasize}, $value->('mediasize'))
         . ui_table_row($text{disk_sectorsize}, $bytes->($g->{sectorsize}))
         . ui_table_row($text{disk_mode}, geom_access_mode($g->{mode}))
         . ui_table_row($text{disk_rotationrate}, html_escape($media))
         . ($stripe ? ui_table_row($text{disk_stripesize}, $bytes->($g->{stripesize})) : '')
         . ui_table_row($text{disk_ident}, $value->('ident'))
         . ui_table_row($text{disk_lunid}, $value->('lunid'))
         . ui_table_row($text{disk_descr}, $value->('descr'))
         . ui_table_row($text{disk_trim}, html_escape($support))
         . ($stripe ? ui_table_row($text{disk_stripeoffset}, $bytes->($g->{stripeoffset})) : '');
}

sub get_detailed_disk_info {
    my ($device) = @_;
    my $info = {};
    ( my $dev_name = $device ) =~ s/^\/dev\///;
    my $out = disk_read(
        "geom disk list " . quote_path($dev_name) . " 2>/dev/null" );
    return undef if ($?);
    foreach my $line ( split( /\n/, $out ) ) {
        if ( $line =~ /^Geom name:\s+(\S+)/ ) {
            $info->{'geom_name'} = $1;
        }
        elsif ( $line =~ /^\s+Mediasize:\s+(\d+)\s+\(([^)]+)\)/ ) {
            $info->{'mediasize_bytes'} = $1;
            $info->{'mediasize'}       = $2;
        }
        elsif ( $line =~ /^\s+Sectorsize:\s+(\d+)/ ) {
            $info->{'sectorsize'} = $1;
        }
        elsif ( $line =~ /^\s+Stripesize:\s+(\d+)/ ) {
            $info->{'stripesize'} = $1;
        }
        elsif ( $line =~ /^\s+Stripeoffset:\s+(\d+)/ ) {
            $info->{'stripeoffset'} = $1;
        }
        elsif ( $line =~ /^\s+Mode:\s+(.*)/ ) {
            $info->{'mode'} = $1;
        }
        elsif ( $line =~ /^\s+rotationrate:\s+(\d+)\s*$/i ) {
            $info->{'rotationrate'} = $1;
        }
        elsif ( $line =~ /^\s+candelete:\s+(0|1|yes|no|true|false)\s*$/i ) {
            $info->{candelete} = $1 =~ /^(?:1|yes|true)$/i ? 1 : 0;
        }
        elsif ( $line =~ /^\s+ident:\s+(.*)/ ) {
            $info->{'ident'} = $1;
        }
        elsif ( $line =~ /^\s+lunid:\s+(.*)/ ) {
            $info->{'lunid'} = $1;
        }
        elsif ( $line =~ /^\s+descr:\s+(.*)/ ) {
            $info->{'descr'} = $1;
        }
    }
    return $info;
}

sub initialize_slice {
    my ( $disk, $slice, $read_error ) = @_;

    return $text{'npart_escheme'} unless can_initialize_slice( $disk, $slice );
    if ( is_using_gpart() ) {
        return undef if ( $slice->{'scheme'} || '' ) eq 'BSD';
        my $guard = partition_write_error($disk, $slice);
        return $guard if $guard;
        my $prov = slice_name($slice);
        my $cmd = "gpart create -s BSD " . quote_path($prov) . " 2>&1";
        my $out = backquote_command($cmd);
        if ( $? != 0 ) {
            return "$text{fdisk_label_write} $out";
        }
        $slice->{'scheme'} = 'BSD';
        return undef;
    }

    # Legacy disklabel (no gpart): create a default BSD label on the slice
    # device (e.g. /dev/da0s1) if missing.
    my $dev = $slice->{'device'};
    return $text{disk_edevice} unless $dev;

    if ( !defined $read_error ) {
        ( undef, $read_error ) = _disklabel_read($dev);
        return undef unless $read_error;
    }
    # An I/O or permission failure must never trigger a default label write.
    return $read_error unless $read_error =~ /:\s*no valid label found\s*\z/i;

    my $werr = _disklabel_write_default($dev);
    return "$text{fdisk_label_write} $werr" if $werr;
    return undef;
}

# ---------------------------------------------------------------------
# partition_select(name, value)
# Provide a selector for partitions/slices for external modules (e.g., mount)
# Returns an HTML <select> element populated with available devices.
sub partition_select {
    my ( $name, $value ) = @_;
    my @opts;
    my @disks = list_disks_partitions();
    foreach my $d (@disks) {
        foreach my $s ( @{ $d->{'slices'} || [] } ) {
            my $stype   = get_type_description( $s->{'type'} ) || $s->{'type'};
            my $ssize_b = $s->{'size'};
            my $ssize   = defined $ssize_b ? nice_size($ssize_b) : undef;
            my $slabel  = $s->{'device'}
              . ( defined $ssize ? " ($stype, $ssize)" : " ($stype)" );
            push @opts, [ $s->{'device'}, $slabel ];
            foreach my $p ( @{ $s->{'parts'} || [] } ) {
                my $ptype =
                  get_type_description( $p->{'type'} ) || $p->{'type'};
                my $psz_b = $p->{'size'};
                my $psz   = defined $psz_b ? nice_size($psz_b) : undef;
                my $plabel = $p->{'device'}
                  . ( defined $psz ? " ($ptype, $psz)" : " ($ptype)" );
                push @opts, [ $p->{'device'}, $plabel ];
            }
        }
    }

    # Sort options by device name for consistency
    @opts = sort { $a->[0] cmp $b->[0] } @opts;
    $value ||= ( $opts[0] ? $opts[0]->[0] : undef );
    return ui_select( $name, $value, \@opts, 1, 0, 0, 0 );
}

# Return a short human-readable description for a given device
# Example: "FreeBSD ZFS, 39G"
sub partition_description {
    my ($device) = @_;
    return undef unless $device;
    my ( $ptype, $bytes );
    my @disks = list_disks_partitions();
    foreach my $d (@disks) {
        foreach my $s ( @{ $d->{'slices'} || [] } ) {
            if ( $s->{'device'} && $s->{'device'} eq $device ) {
                $ptype  = get_type_description( $s->{'type'} ) || $s->{'type'};
                $bytes = $s->{'size'};
                last;
            }
            foreach my $p ( @{ $s->{'parts'} || [] } ) {
                if ( $p->{'device'} && $p->{'device'} eq $device ) {
                    $ptype =
                      get_type_description( $p->{'type'} ) || $p->{'type'};
                    $bytes = $p->{'size'};
                    last;
                }
            }
        }
    }
    return undef unless defined $ptype;
    my $sz    = defined $bytes ? nice_size($bytes) : '-';
    return "$ptype, $sz";
}

1;
