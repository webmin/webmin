#!/usr/local/bin/perl
# Release one verified single-device pool. Deletion is a separate request.
use strict;
use warnings;
require './bsdfdisk-lib.pl';
our (%in,%text,$bsdfdisk_reads);
read_disk_inputs();
local $ENV{LC_ALL} = 'C';
local $bsdfdisk_reads;
error_setup($text{pool_error});
my $stage = $in{stage} // '';
growth_request_method($stage) && !exists $in{part} && ($stage eq '' || $stage eq 'apply')
    or disk_error($text{pool_request});
my $apply = $stage eq 'apply';
begin_disk_write() if $apply;
my ($disk,$slice) = growth_request_objects(\%in);
my $dev = $slice->{device};
my $check = sub {
    my $plan = growth_partition($disk,$slice) or disk_error($text{pool_export_blocked});
    my $info = zfs_export_target($disk,$slice,$plan)
        or disk_error($plan->{resize_error} || $text{pool_export_blocked});
    return ($plan,$info);
};
my ($plan,$info) = $check->();
my $name = $info->{name};
my $cmd = 'zpool export ' . quote_path($name);
if ($apply) {
    ($in{snapshot} // '') eq $info->{snapshot} or disk_error($text{pool_changed});
    ($in{confirm_device} // '') eq $dev && ($in{confirm} // '') eq '1'
        or disk_error($text{pool_confirm_error});
    my $err = backup_partition_tables($disk);
    disk_error($err) if $err;
    my (undef,$fresh) = $check->();
    $fresh->{snapshot} eq $info->{snapshot} && (live_member_guid($fresh) // '') eq $fresh->{member_guid}
        or disk_error($text{pool_changed});
    $err = disk_write_command($cmd);
    disk_error($err) if defined $err;
    my $list = backquote_command('zpool list -Hp -o name,guid 2>/dev/null');
    my $verified = !$? && defined $list && $list =~ /\S/;
    for (split /\n/, $list // '') {
        my ($pool,$id) = /\A(\S+)\h+(\d+)\z/;
        $verified = 0 if !$id || $pool eq $name || $id eq $info->{id};
    }
    my $provider = checked_provider($plan,$slice->{blocks});
    $verified &&= $provider && $provider->{rawuuid} eq $plan->{uuid}
        && ($provider->{mode} // '') eq 'r0w0e0';
    end_disk_write();
    webmin_log('pool_export','slice',$dev,{name=>$name,verified=>$verified ? 1 : 0});
    disk_error($text{pool_export_verify}) unless $verified;
}

ui_print_header(undef,$text{pool_export},'', "intro");
print ui_table_start($text{pool_export},undef,2);
print ui_table_row($text{part_device},html_escape($dev));
print ui_table_row($text{expand_name_zfs},html_escape($name));
print ui_table_row('GUID',html_escape($info->{id}));
print ui_table_end();
if ($apply) {
    my $key = $info->{partial_labels} ? 'pool_export_partial_done' : 'pool_export_done';
    print disk_result(1,text($key,$name,$dev));
}
else {
    print '<p role="alert">',html_escape($text{pool_export_partial}),'</p>'
        if $info->{partial_labels};
    print '<p role="alert">',html_escape(text('pool_export_warn',$name)),'</p>';
    print '<pre>',html_escape($cmd),'</pre>';
    print table_backup_offer($disk);
    print ui_form_start('export_pool.cgi','post');
    print ui_hidden('device',$disk->{device}), ui_hidden('slice',$slice->{number}),
          ui_hidden('stage','apply'), ui_hidden('snapshot',$info->{snapshot});
    print '<p>',ui_checkbox('confirm',1,$text{pool_ack},0),'</p>';
    print html_escape(text('pool_type_device',$dev)),' ',ui_textbox('confirm_device','',24);
    print danger_controls(ui_form_end([[undef,$text{pool_export}]]));
}
ui_print_footer('edit_slice.cgi?device='.urlize($disk->{device}).'&slice='.$slice->{number},
                $text{slice_return});
