#!/usr/local/bin/perl
use strict;
use warnings;
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_config_directory );
read_disk_inputs();
error_setup($text{'expand_err'});
local $ENV{'LC_ALL'} = 'C';

my $stage = $in{'stage'} // '';
growth_request_method($stage)
  && ($stage eq '' || ($stage eq 'apply' && $in{'confirm'} && $in{'snapshot'}))
  or disk_error($text{'grow_request'});
my $lock = "$module_config_directory/resize";
if ($stage eq 'apply') {
    require_disk_access('partitions');
    lock_file($lock) or disk_error($text{'expand_busy'});
}
my ($disk, $slice, $part) = growth_request_objects(\%in);
my $plan = growth_partition($disk, $slice, $part) or disk_error($text{'expand_busy'});
my $target = $plan->{'target'};
my $dev = $target->{'device'};
my $capacity = $target->{'blocks'} * $plan->{'sectorsize'};
my $zfs = $target->{'type'} eq 'freebsd-zfs';
my $kind = $zfs ? 'zfs' : 'ufs';
if ($zfs) {
    !$part && has_command('zpool') or disk_error($text{'expand_pool'});
}
else {
    $target->{'type'} eq 'freebsd-ufs' && has_command('dumpfs') && has_command('growfs')
      or disk_error($text{'expand_ufs'});
    my @status = fdisk::device_status($dev);
    disk_error($text{'expand_busy'}) if $target->{'used'} || $status[2]
      || is_boot_partition($target, $disk->{'mounts'}) || get_all_zfs_info()->{$dev};
    my $fs = filesystem_signature($dev);
    disk_error($text{ufs_probe_error}) unless defined $fs;
    disk_error($text{ufs_unrecognized}) if $fs eq '';
    disk_error($text{fs_mismatch}) unless $fs eq 'ufs';
}

my $provider = growth_provider($plan, $target->{'blocks'}) or disk_error($text{'expand_busy'});
my $uuid = $provider->{'rawuuid'} // '';
my $probe = $zfs ? \&zfs_growth_info : \&ufs_growth_info;
my $info = $probe->($dev, $capacity, $uuid) or disk_error($zfs ? $text{'expand_pool'} : $text{'expand_ufs'});
my $retry = $zfs && zfs_expansion_retry($disk,$slice,$plan,$info);
my $snapshot = join ':', $dev, $kind, $uuid, $slice->{'startblock'}, $slice->{'blocks'},
    $target->{'startblock'}, $capacity, $plan->{'sectorsize'}, @$info{qw(name id size extra)};
$snapshot .= join(':', '', @$info{qw(path group members)}) if $zfs;
$snapshot .= ":retry:$retry" if $retry;
my $member_guid;
if ($zfs && ($info->{extra} || $retry)) {
    $member_guid = live_member_guid($info) or disk_error($text{expand_changed});
    disk_error($text{expand_changed}) if $retry && $member_guid ne $info->{member_guid};
    $snapshot .= ":member:$member_guid";
}
if ($stage eq 'apply') {
    ($info->{'extra'} || $retry) && $in{'snapshot'} eq $snapshot or disk_error($text{'expand_changed'});
    ($in{ack} // '') eq '1' && ($in{confirm_device} // '') eq $dev
        or disk_error($text{table_confirm_error});
}
if (!$zfs && $info->{'extra'}) {
    my $test = backquote_command('growfs -N ' . quote_path($dev) . ' 2>&1');
    disk_error(text('expand_test', $test // '')) if $? || !defined $test;
}

my $result;
if ($stage eq 'apply') {
    # Recheck the provider and pool after the backup or growfs dry run.
    if ($zfs) {
        my $err = backup_partition_tables($disk);
        disk_error($err) if $err;
        my $current = online_zfs_target($plan);
        my $before = growth_provider($plan,$target->{blocks});
        my @keys = qw(name id size extra path group members);
        disk_error($text{'expand_changed'}) unless $current && $before
          && ($before->{rawuuid} // '') eq $uuid
          && join('|', @$current{@keys}) eq join('|', @$info{@keys});
        disk_error($text{'expand_changed'}) if $retry
            && (zfs_expansion_retry($disk,$slice,$plan,$current) // '') ne $retry;
        disk_error($text{expand_changed}) unless (live_member_guid($current) // '') eq $member_guid;
    }
    else {
        my $current = $probe->($dev, $capacity);
        my $before = growth_provider($plan, $target->{'blocks'});
        disk_error($text{'expand_changed'}) unless $before && ($before->{'rawuuid'} // '') eq $uuid
          && $current && $current->{'id'} eq $info->{'id'}
          && $current->{'size'} == $info->{'size'} && $current->{'extra'} == $info->{'extra'};
    }
    # Answer only the normal prompt. The -y option would bypass growfs's
    # own check for active UFS snapshots on some FreeBSD releases.
    my $cmd = $zfs
      ? 'zpool online -e ' . quote_path($info->{'name'}) . ' ' . quote_path($info->{'path'})
      : "printf 'yes\\n' | growfs " . quote_path($dev);
    my $out = backquote_command("$cmd 2>&1");
    my $failed = $? || !defined $out;
    if (!$failed) {
        my $after = growth_provider($plan, $target->{'blocks'});
        $result = $probe->($dev, $capacity, $uuid)
          if $after && ($after->{'rawuuid'} // '') eq $uuid;
    }
    unlock_file($lock);
    disk_error(text('expand_failed', $out // '')) if $failed;
    my $verified = $result && $result->{'id'} eq $info->{'id'}
      && $result->{'name'} eq $info->{'name'}
      && (!$zfs || ($result->{'path'} eq $info->{'path'} && $result->{'group'} eq $info->{'group'}
                   && $result->{'members'} eq $info->{'members'}))
      && ($result->{'size'} > $info->{'size'} || ($info->{'group'}
          && $result->{'size'} == $info->{'size'} && $result->{'extra'} < $info->{'extra'}));
    webmin_log("expand_$kind", $part ? 'part' : 'slice', $dev,
        { name => $info->{'name'}, old_bytes => $info->{'size'},
          new_bytes => $verified ? $result->{'size'} : undef, verified => $verified ? 1 : 0 });
    disk_error($text{$retry ? 'expand_retry_failed' : 'expand_verify'}) unless $verified;
}

my $size = sub { text('expand_bytes', safe_nice_size($_[0]), $_[0]) };
ui_print_header(undef, $text{"expand_title_$kind"}, '', "intro");
print zfs_capacity_notice($result || $info, $result ? $info : undef) if $zfs;
print ui_table_start($text{"expand_title_$kind"}, undef, 2);
print ui_table_row($text{'part_device'}, html_escape($dev));
print ui_table_row($text{'part_size'}, $size->($capacity));
print ui_table_row($text{"expand_name_$kind"}, html_escape($info->{'name'}));
print ui_table_row($text{'expand_path'},html_escape($info->{'path'})) if $zfs;
print ui_table_row($text{'expand_group'},html_escape($info->{'group'})) if $info->{'group'};
print ui_table_row($text{'expand_old'}, $size->($info->{'size'}));
if ($result) {
    print ui_table_row($text{'expand_new'}, $size->($result->{'size'}));
}
elsif ($retry) {
    print ui_table_row($text{expand_asize}, $size->($info->{asize}));
}
else {
    print ui_table_row($text{$info->{'group'} ? 'expand_leaf' : 'expand_extra'}, $size->($info->{'extra'}));
}
print ui_table_end();
if ($result) {
    print disk_result(1, $result->{size} > $info->{size} ? $text{expand_done} : $text{expand_wait});
}
elsif (!$info->{'extra'} && !$retry) {
    print ui_alert_box($text{'expand_full'}, 'info') unless $zfs;
}
else {
    if ($retry) {
        print '<p role="alert">',html_escape($text{expand_retry}),'</p>';
        print '<pre>',html_escape("zpool online -e $info->{name} $info->{path}"),'</pre>';
    }
    print ui_alert_box($text{'expand_members'}, 'warning') if $info->{'group'};
    print table_backup_offer($disk) if $zfs;
    my @hidden = ( [ 'device', $disk->{'device'} ], [ 'slice', $slice->{'number'} ],
                   [ 'stage', 'apply' ], [ 'snapshot', $snapshot ] );
    push @hidden, [ 'part', $part->{'letter'} ] if $part;
    print danger_controls(ui_confirmation_form('expand.cgi',
        text("expand_question_$kind", html_escape($dev), html_escape($info->{'name'})),
        \@hidden, [ [ 'confirm', $text{"expand_apply_$kind"} ] ],
        ui_checkbox('ack',1,$text{"expand_ack_$kind"},0,'required')
            . '<p>' . confirm_device_field($dev) . '</p>', $text{"expand_warn_$kind"}));
}
my $args = 'device=' . urlize($disk->{'device'}) . '&slice=' . $slice->{'number'};
if ($part) {
    ui_print_footer("edit_part.cgi?$args&part=$part->{'letter'}", $text{'part_return'});
}
else {
    ui_print_footer("edit_slice.cgi?$args", $text{'slice_return'});
}
