#!/usr/local/bin/perl
# Format a single gpart data partition after reviewing the exact target.
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
require './bsdfdisk-lib.pl';
our (%in,%text,$bsdfdisk_reads);
read_disk_inputs();
local $ENV{LC_ALL} = 'C';
local $bsdfdisk_reads;
error_setup($text{data_format});
require_disk_access('partitions');
my $device = $in{device} // '';
my $index = $in{slice} // '';
my $stage = $in{stage} // '';
($ENV{REQUEST_METHOD} // '') eq 'POST' && is_using_gpart()
    && $stage =~ /\A(?:apply)?\z/ && !exists $in{part}
    && $device =~ m{\A/dev/(?:ada|ad|da|amrd|nvd|vtbd|nda)[0-9]+\z}
    && $index =~ /\A[1-9][0-9]*\z/ or disk_error($text{data_invalid});
my $apply = $stage eq 'apply';
my $path;
if ($apply) {
    begin_disk_write();
}

my $check = sub {
    my ($disk) = grep { $_->{device} eq $device } list_disks_partitions();
    disk_error($text{disk_egone}) unless $disk;
    my $gpt = ($disk->{scheme} // '') eq 'GPT';
    disk_error($text{data_invalid}) unless $gpt || (($disk->{scheme} // '') eq 'MBR' && $index <= 4);
    $path = $device.($gpt ? 'p' : 's').$index;
    my ($slice) = grep { $_->{number} eq $index && $_->{device} eq $path } @{$disk->{slices}};
    disk_error($text{data_invalid}) unless $slice
        && !$slice->{scheme} && !@{$slice->{parts} || []} && !$disk->{estimated_sector};
    my ($fmt) = grep { $_->{name} eq ($in{format} // '') } slice_formats($disk,$slice);
    disk_error($text{data_invalid}) unless $fmt;
    my $guard = partition_write_error($disk,$slice);
    disk_error($guard) if $guard;
    my $fs = filesystem_signature($path);
    my @reasons = data_format_reasons($slice,$fmt,$fs);
    disk_error(join(' ',@reasons)) if @reasons;
    if ($apply) {
        my $ack = $fs eq '' ? 'first_format' : 'ack';
        disk_error($fs eq '' ? $text{format_first_error} : $text{table_confirm_error})
            unless ($in{$ack} // '') eq '1' && format_target_confirmed(\%in,$path,$fs);
    }
    if (has_command('zdb')) {
        my $label = zfs_disk_label($path);
        disk_error($text{data_protected}) unless $label && $label->{empty};
    }
    my $args = ($fmt->{args} ? "$fmt->{args} " : '').quote_path($path);
    my $tool = formatter_command($fmt->{tool}) or disk_error($text{data_invalid});
    my $cmd = "$tool $args";
    if ($fmt->{tool} eq 'newfs_msdos') {
        # -N calculates the FAT geometry without writing to the device.
        my $test = backquote_command("newfs_msdos -N $args 2>&1");
        disk_error($text{data_geometry}.' '.($test // ''))
            if $? || !defined $test || $test !~ /\S/
                || $test =~ /warning:|truncat|too (?:few|many) clusters/i;
    }
    # MBR has no partition UUID. Check the physical disk on every pass.
    my $media = $gpt ? {} : verified_disk_media($disk);
    disk_error($text{table_identity}) unless $media;
    $disk->{format_id} = $media->{ident} || $media->{lunid};
    my $snapshot = sha256_hex(join "\0",partition_identity($slice),$disk->{sectorsize},$media->{identity} // '',
        $slice->{write_label} // '',$fs,$fmt->{name},$cmd);
    return ($disk,$slice,$fmt,$fs,$cmd,$snapshot);
};

my ($disk,$slice,$fmt,$fs,$cmd,$snapshot) = $check->();
my $back = 'edit_slice.cgi?device='.urlize($device).'&slice='.$index;
if (!$apply) {
    ui_print_header(undef,$text{data_format},'', "intro");
    print ui_alert_box(html_escape(text('data_warn',$path,$fmt->{name})),'warning');
    print ui_table_start($text{disk_details},undef,2),
        ui_table_row($text{part_device},html_escape($path)),
        ui_table_row($text{disk_model},html_escape($disk->{model} || '-')),
        ($disk->{format_id} ? ui_table_row($text{disk_ident},html_escape($disk->{format_id})) : ()),
        ui_table_row($text{disk_size},safe_nice_size($slice->{size})),
        ui_table_row($text{disk_scheme},$disk->{scheme}),
        ($disk->{scheme} eq 'GPT' ? ui_table_row($text{gpt_label},html_escape($slice->{write_label} || '-')) : ''),
        ui_table_row($text{disk_type},html_escape(get_type_description($slice->{type}))),
        ui_table_row($text{fs_detected},html_escape(filesystem_name($fs))),
        ui_table_row($text{data_target},html_escape($fmt->{name})),ui_table_end(),
        '<pre>',html_escape($cmd),'</pre>',table_backup_offer($disk);
    print ui_form_start('format.cgi','post'),ui_hidden('device',$device),ui_hidden('slice',$index),
        ui_hidden('format',$fmt->{name}),ui_hidden('stage','apply'),ui_hidden('snapshot',$snapshot),
        '<p>',($fs eq '' ? first_format_confirmation($path)
            : ui_checkbox('ack',1,$text{data_ack},0,'required').'</p><p>'.confirm_device_field($path)),'</p>',
        disk_wait_indicator(text('job_format',$fmt->{name},$path)),
        danger_controls(ui_form_end([[undef,text('data_apply',$fmt->{name})]]));
}
else {
    disk_error($text{write_changed}) unless $snapshot eq ($in{snapshot} // '');
    my $backup = backup_partition_tables($disk);
    disk_error($backup) if $backup;
    my @fresh = $check->();
    disk_error($text{write_changed}) unless $fresh[-1] eq $snapshot;
    ui_print_unbuffered_header(undef,$text{data_format},'', "intro");
    print disk_wait_indicator(text('job_format',$fmt->{name},$path),1);
    additional_log('exec',undef,$cmd);
    my $out = backquote_command("$cmd </dev/null 2>&1");
    my $failed = $? || !defined $out;
    my $after = filesystem_signature($path);
    my $verified = !$failed && ($after // '') eq $fmt->{signature};
    end_disk_write();
    print disk_wait_finished();
    my $action = $failed ? 'format_failed' : $verified ? 'newfs' : 'format_unverified';
    webmin_log($action,'object',$path,{%$slice,filesystem=>$fmt->{name}});
    print '<pre>',html_escape($out),'</pre>' if length($out // '');
    print disk_result(!$failed && $verified, $failed ? text('newfs_failed',$cmd) :
        $verified ? text('data_done',$fmt->{name},$path) : $text{data_unverified});
    print '<p>',html_escape($text{fs_detected}),' &mdash; ',html_escape(filesystem_name($after)),'</p>';
}
ui_print_footer($back,$text{slice_return});
