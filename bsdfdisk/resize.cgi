#!/usr/local/bin/perl
use strict;
use warnings;
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_config_directory, $bsdfdisk_reads );
read_disk_inputs();
local $bsdfdisk_reads;
local $ENV{'LC_ALL'} = 'C';
error_setup($text{'grow_err'});

my $stage = $in{'stage'} // '';
growth_request_method($stage)
  && $stage =~ /\A(?:preview|apply)?\z/
  && ($stage ne 'apply' || $in{'confirm'})
  or disk_error($text{'grow_request'});

# Serialize confirmations before reading the layout. A stale absolute size
# could otherwise shrink a partition that another request just enlarged.
my $lock = "$module_config_directory/resize";
if ($stage eq 'apply') {
    require_disk_access('partitions');
    lock_file($lock) or disk_error($text{'grow_unavailable'});
}
my ($disk, $slice, $part) = growth_request_objects(\%in);
my $zfs_type = !$part && $slice->{type} eq 'freebsd-zfs';
my $empty = $zfs_type ? zfs_pool_candidate($disk,$slice,1) : undef;
my $zfs = $zfs_type && !$empty;
my $pool;
if ($zfs) {
    my $base = growth_partition($disk,$slice) or disk_error($text{'grow_unavailable'});
    $pool = zfs_partition_pool($disk,$slice,$base) or disk_error($base->{resize_error} || $text{'expand_pool'});
}
my $plan = growth_target($disk, $slice, $part, $pool, $empty) or disk_error($text{'grow_unavailable'});
my $target = $plan->{'target'};
my $dev = $target->{'device'};
my $old = $target->{'blocks'};
my $start = $target->{'startblock'};
my $max = $plan->{'max'};
my $ss = $plan->{'sectorsize'};
my @status = fdisk::device_status($dev);
disk_error($text{'grow_unavailable'}) if !$zfs && (($part && @status) || $status[2]
  || is_boot_partition($target, $disk->{'mounts'}) || get_all_zfs_info()->{$dev});

my %allowed = ( 'freebsd-ufs' => qr/ufs/, 'linux-data' => qr/ext2fs/,
                'ms-basic-data' => qr/ntfs|msdosfs|exfat/ );
my $pattern = $allowed{$target->{'type'}};
my $fs = $zfs ? 'zfs' : filesystem_signature($dev);
# A new GPT partition can be enlarged before newfs or pool creation. Never treat a
# failed probe, a different signature or a ZFS member as unformatted.
my $unrecognized = !$part && ($target->{type} eq 'freebsd-ufs' || $empty)
    && defined($fs) && $fs eq '';
disk_error($text{'grow_fs'}) unless $zfs || $unrecognized
    || ($pattern && defined($fs) && $fs =~ /\A$pattern\z/);
# Only UFS and ZFS have a follow-up expansion action in this module.
my $partition_only = !$zfs && !$unrecognized && $fs ne 'ufs';
my $fs_name = $partition_only ? filesystem_name($fs) : $fs;
my $provider = growth_provider($plan, $old) or disk_error($text{'grow_unavailable'});
my $uuid = $provider->{'rawuuid'} // '';
my $snapshot = join ':', $dev, $plan->{'scheme'}, $plan->{'index'}, $uuid, $fs,
    $slice->{'startblock'}, $slice->{'blocks'}, $start, $old, $max, $ss;
my $new = $in{'new_blocks'} // '';
my $autoexpand = sub {
    my $out = backquote_command('zpool get -H -o value autoexpand '.quote_path($_[0]).' 2>/dev/null');
    return !$? && defined($out) && $out =~ /\A(on|off)\s*\z/ ? $1 : '-';
};
my $pool_key = sub { join '|', @{$_[0]}{qw(name id member_guid path size extra bootfs rootfs boot_mounts autoexpand)} };
$pool->{autoexpand} = $autoexpand->($pool->{name}) if $zfs;
$snapshot .= ':' . $pool_key->($pool) if $zfs;
$snapshot .= ':empty-zfs' if $empty;
if ($stage eq 'preview') {
    my $mode = $in{'mode'} // 'total';
    if ($mode eq 'max') {
        $new = $max;
    }
    else {
        $mode =~ /\A(?:total|add)\z/ or disk_error($text{'size_invalid'});
        $new = size_in_blocks($new, $in{'unit'} // 'blocks', $ss)
          or disk_error(text('grow_range', $old + 1, $max));
        $new += $old if $mode eq 'add';
    }
}
if ($stage) {
    $new =~ /\A[1-9][0-9]{0,18}\z/ && $new > $old && $new <= $max
      or disk_error(text('grow_range', $old + 1, $max));
    my $expected = $stage eq 'apply' ? "$snapshot:$new" : $snapshot;
    ($in{'snapshot'} // '') eq $expected or disk_error($text{'grow_changed'});
}

my ($pool_after, $signature_matches);
if ($stage eq 'apply') {
    ($in{ack} // '') eq '1' && ($unrecognized || ($in{confirm_device} // '') eq $dev)
        or disk_error($unrecognized ? $text{grow_request} : $text{table_confirm_error});
    my $backup = backup_partition_tables($disk);
    disk_error($backup) if $backup;
    if ($zfs) {
        my $fresh = zfs_partition_pool($disk,$slice,$plan);
        $fresh->{autoexpand} = $autoexpand->($fresh->{name}) if $fresh;
        disk_error($text{'grow_changed'}) unless $fresh && $pool_key->($fresh) eq $pool_key->($pool)
            && (live_member_guid($fresh) // '') eq $fresh->{member_guid};
    }
    elsif ($empty) {
        my $fresh = zfs_pool_candidate($disk,$slice,1);
        disk_error($text{grow_changed}) unless $fresh && $fresh->{snapshot} eq $empty->{snapshot};
    }
    else {
        my $fresh = filesystem_signature($dev);
        disk_error($text{'grow_changed'}) unless defined $fresh && $fresh eq $fs;
    }
    my $current = growth_provider($plan, $old);
    disk_error($text{'grow_changed'}) unless $current && ($current->{'rawuuid'} // '') eq $uuid;
    my $cmd = "gpart resize -i $plan->{'index'} -s $new " . quote_path($plan->{'parent'});
    my $out = backquote_command("$cmd 2>&1");
    my $failed = $? || !defined $out;
    my $result = $failed ? undef : growth_provider($plan, $new);
    my $verified = $result && ($result->{'rawuuid'} // '') eq $uuid;
    if ($verified && $zfs) {
        my $now = zfs_growth_info($dev, $new * $ss, $uuid);
        $pool_after = $now if $now && !$now->{group} && $now->{id} eq $pool->{id}
            && $now->{name} eq $pool->{name} && $now->{path} eq $pool->{path}
            && $now->{size} >= $pool->{size};
    }
    if ($verified && $partition_only) {
        local $bsdfdisk_reads;
        $signature_matches = (filesystem_signature($dev) // '') eq $fs;
    }
    unlock_file($lock);
    disk_error(text('grow_failed', $out // '')) if $failed;
    webmin_log('grow', $part ? 'part' : 'slice', $dev,
        { old_blocks => $old, new_blocks => $new, verified => $verified ? 1 : 0 });
    disk_error($text{'grow_verify'}) unless $verified;
}

my $size = sub { text('grow_blocks', $_[0], nice_size($_[0] * $ss)) };
my $warn = $empty ? $text{pool_grow_empty} : $zfs ? $text{'pool_resize_hint'}
    : $partition_only ? $text{grow_data_warn} : $text{'grow_warn'};
$warn .= ' '.html_escape(text('pool_boot_warn',@$pool{qw(bootfs rootfs)}))
    if $zfs && $pool->{bootfs} ne '-';
my @hidden = ( [ 'device', $disk->{'device'} ], [ 'slice', $slice->{'number'} ] );
push @hidden, [ 'part', $part->{'letter'} ] if $part;
ui_print_header(undef, $text{'grow_title'}, '', "intro");
if ($partition_only) {
    no warnings 'once';
    local $main::theme_forbid_nice_size = 1;
    my $applied = $stage eq 'apply';
    my $unknown = $applied && !$signature_matches;
    print disk_result(1,$text{grow_done}) if $applied && !$unknown;
    my $notice = $unknown ? text('grow_data_unknown', $fs_name, $dev)
        : $applied ? text('grow_data_after', $fs_name, nice_size(($new - $old) * $ss))
        : text('grow_data_before', $fs_name);
    if ($unknown) {
        print disk_result(0,$notice);
    } else {
        print '<div role="alert" style="border-inline-start:4px solid #ce8200;padding:.65em 1em;margin:.75em 0">',
            '<strong>', html_escape($notice), '</strong><br>', html_escape($text{grow_data_files}), '</div>';
    }
    $fs_name = '' if $unknown;
}
elsif ($stage eq 'apply' && !$zfs) {
    print disk_result(1,$unrecognized ? $text{grow_done_raw} : $text{grow_done});
    print '<p>',html_escape($text{pool_grow_done}),'</p>' if $empty;
}
if (!$stage) {
    print ui_form_start('resize.cgi', 'post');
    print ui_hidden(@$_) foreach @hidden;
    print ui_hidden('stage', 'preview'), ui_hidden('snapshot', $snapshot);
}
print ui_table_start($text{'grow_title'}, undef, 2);
print ui_table_row($text{'part_device'}, html_escape($dev).($fs_name ? ' ('.html_escape($fs_name).')' : ''));
print ui_table_row($text{'expand_name_zfs'},html_escape("$pool->{name} ($pool->{id})")) if $zfs;
print ui_table_row('ZFS autoexpand', $pool->{autoexpand} eq '-' ? $text{status_unknown}
    : $pool->{autoexpand}) if $zfs;
print ui_table_row($text{'part_start'}, $start);
print ui_table_row($text{'grow_old'}, $size->($old));
print ui_table_row($text{'grow_old_end'}, $start + $old - 1);
if (!$stage) {
    print ui_table_row($text{'grow_max'}, $size->($max));
    print ui_table_row($text{'size_mode'}, ui_select('mode','total',
        [['total',$text{'size_total'}],['add',$text{'size_add'}],['max',$text{'size_max'}]]));
    print ui_table_row(text('grow_input', $ss), ui_textbox('new_blocks', $max, 20)
        . ' ' . ui_select('unit','blocks',[size_units()]));
}
else {
    print ui_table_row($text{'grow_new'}, $size->($new));
    print ui_table_row($text{grow_delta}, '<strong>'.$size->($new - $old).'</strong>');
    print ui_table_row($text{'grow_new_end'}, $start + $new - 1);
    print ui_table_row($text{'grow_after'}, $size->($max - $new));
    foreach my $row (['size_before',$old], ['size_after',$new]) {
        my $pct = sprintf('%.6f', 100 * $row->[1] / $max);
        print ui_table_row($text{$row->[0]},
          "<div style='background:#258251;height:1.2em'><div style='height:100%;width:$pct%;background:#2772bb'></div></div>");
    }
    print ui_table_row($text{'size_key'}, $text{'size_scale'});
}
print ui_table_end();
print '<p>',html_escape($text{ufs_unrecognized}),'</p>' if $unrecognized && !$empty && $stage ne 'apply';
if (!$stage) {
    print ui_alert_box($warn, 'warning');
    print ui_form_end([ [ undef, $text{'grow_preview'} ] ]);
}
elsif ($stage eq 'preview') {
    print ui_alert_box($warn, 'warning');
    print table_backup_offer($disk) if $zfs;
    push @hidden, [ 'stage', 'apply' ], [ 'new_blocks', $new ], [ 'snapshot', "$snapshot:$new" ];
    my $ack = $partition_only ? text('grow_data_ack', $fs_name)
        : $zfs ? text($pool->{autoexpand} eq 'off' ? 'pool_manual_ack' : 'pool_grow_ack',$pool->{name})
        : $unrecognized ? text('grow_empty_ack',$dev) : $text{grow_ufs_ack};
    my $fields = ui_checkbox('ack', 1, html_escape($ack), 0, 'required');
    $fields .= '<p>' . confirm_device_field($dev) . '</p>' unless $unrecognized;
    print danger_controls(ui_confirmation_form('resize.cgi', text('grow_question', html_escape($dev)),
        \@hidden, [ [ 'confirm', $text{'grow_apply'} ] ], $fields));
}
else {
    if ($zfs) {
        print disk_result(1,$text{pool_resized});
        print $pool_after ? zfs_capacity_notice($pool_after,$pool)
                          : disk_result(0,$text{pool_capacity_unknown});
        print expansion_button('zfs', join('',map { ui_hidden(@$_) } @hidden))
            if $pool_after && ($pool_after->{extra} || $pool_after->{size} == $pool->{size});
    }
    if ($fs eq 'ufs') {
        my $info = has_command('dumpfs') ? ufs_growth_info($dev, $new * $ss) : undef;
        if (!$info) {
            print '<p role="alert">',html_escape($text{ufs_size_unknown}),'</p>';
        }
        elsif ($info->{extra}) {
            print expansion_button('ufs', \@hidden);
        }
    }
}
my $args = 'device=' . urlize($disk->{'device'}) . '&slice=' . $slice->{'number'};
if ($part) {
    ui_print_footer("edit_part.cgi?$args&part=$part->{'letter'}", $text{'part_return'});
}
else {
    ui_print_footer("edit_slice.cgi?$args", $text{'slice_return'});
}
