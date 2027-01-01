#!/usr/local/bin/perl
# Import an identified pool or create a new single-partition pool.
use strict;
use warnings;
require './bsdfdisk-lib.pl';
our (%in,%text,$bsdfdisk_reads);
read_disk_inputs();
local $ENV{'LC_ALL'} = 'C';
local $bsdfdisk_reads;
error_setup($text{'pool_error'});
my $stage = $in{stage} // '';
my $op = $in{operation} // '';
growth_request_method($stage) && !exists $in{part}
  && $op =~ /\A(?:create|import|replace_exfat)\z/ && $stage =~ /\A(?:preview|apply)?\z/
  or disk_error($text{'pool_request'});
my $apply = $stage eq 'apply';
begin_disk_write() if $apply;
my ($disk,$slice) = growth_request_objects(\%in);
my $dev = $slice->{device};
my $q = quote_path($dev);
my $import = $op eq 'import';
my $replace = $op eq 'replace_exfat';
my $title = $import ? $text{'pool_import'} : $text{'pool_create'};
my $check = sub {
    my $guard = partition_write_error($disk,$slice);
    disk_error($guard) if $guard;
    my $info = zfs_pool_candidate($disk,$slice);
    disk_error($text{'pool_changed'}) unless $info && $info->{action} eq $op
      && $info->{uuid} eq $slice->{write_uuid} && (!$replace || $info->{boot_digest});
    return $info;
};
my $info = $check->();
my $name = $import ? $info->{name} : ($in{poolname} // '');
my $snap = $info->{snapshot};
my $force = $import && $info->{force};
my ($cmd,$dry);
if ($stage) {
    if (!$import) {
        $name =~ /\A[A-Za-z][A-Za-z0-9_.-]{0,62}\z/
          && $name !~ /\A(?:mirror|raidz|draid|spare|log|cache|special|dedup|c[0-9])/i
          or disk_error($text{'pool_badname'});
    }
    my $expected = $apply ? "$snap|$name" : $snap;
    ($in{snapshot} // '') eq $expected or disk_error($text{'pool_changed'});
    my $names = backquote_command('zpool list -H -o name 2>/dev/null');
    disk_error($text{'pool_badname'}) if $? || !defined $names || $names =~ /^\Q$name\E$/m;
    if ($import) {
        $cmd = 'zpool import -N ' . ($force ? '-f ' : '') . "-d $q $info->{id}";
    }
    else {
        my $args = '-m none -o ashift=12 ' . quote_path($name) . " $q";
        $dry = backquote_command("zpool create -n $args 2>&1");
        disk_error($dry || $text{'pool_error'}) if $? || !defined $dry;
        $cmd = "zpool create $args";
    }
}
my $done;
if ($apply) {
    ($in{confirm} // '') eq '1'
      && ($import || $replace ? ($in{confirm_device} // '') eq $dev : $info->{empty})
      && (!$force || ($in{exclusive} // '') eq '1')
      or disk_error($import || $replace ? $text{pool_confirm_error} : $text{format_first_error});
    my $err = backup_partition_tables($disk);
    disk_error($err) if $err;
    $check->()->{snapshot} eq $snap or disk_error($text{'pool_changed'});
    my $out = backquote_command("$cmd 2>&1");
    my $failed = $? || !defined $out;
    if (!$failed) {
        my $provider = gpt_label_provider($disk,$slice);
        my $label = zfs_disk_label($dev);
        my $list = backquote_command('zpool list -Hp -o name,guid,health ' .
            quote_path($name) . ' 2>/dev/null');
        $done = !$? && $provider && $provider->{rawuuid} eq $info->{uuid}
          && $label && !$label->{empty} && (!$import || $label->{id} eq $info->{id})
          && $list =~ /\A\Q$name\E\t\Q$label->{id}\E\tONLINE\s*\z/;
    }
    end_disk_write();
    disk_error($out || $text{'pool_error'}) if $failed;
    webmin_log("pool_$op",'slice',$dev,{name=>$name,verified=>$done ? 1 : 0,force=>$force ? 1 : 0});
    disk_error($text{'pool_verify'}) unless $done;
}

ui_print_header(undef,$title,'', "intro");
my $footer = 'edit_slice.cgi?device='.urlize($disk->{device}).'&slice='.$slice->{number};
print ui_table_start($title,undef,2);
print ui_table_row($text{'part_device'},html_escape($dev));
print ui_table_row($text{'part_size'},safe_nice_size($slice->{blocks}*$disk->{sectorsize}));
print ui_table_row($text{fs_detected},html_escape(exfat_layout_message($info->{layout})))
    if $replace && !$done;
print ui_table_row($text{'expand_name_zfs'},html_escape($name)) if length $name;
print ui_table_row('GUID',html_escape($info->{id})) if $import;
print ui_table_row($text{'pool_host'},html_escape($info->{host})) if $import;
print ui_table_end();
if ($done) {
    print disk_result(1,$import ? $text{pool_imported} : $text{pool_created});
}
else {
    print $import ? ui_alert_box($text{pool_import_warn},'warning')
                  : $replace ? ui_alert_box(html_escape(pool_replace_warning($dev)),'warning')
                  : ui_alert_box($text{pool_create_hint},'info');
    print ui_alert_box($text{'pool_exclusive'},'warning') if $force;
    print '<pre>',html_escape($dry),'</pre>' if $dry;
    print '<pre>',html_escape($cmd),'</pre>' if $cmd;
    print table_backup_offer($disk) if $import || $replace;
    print ui_form_start('pool.cgi','post');
    print ui_hidden('device',$disk->{device}), ui_hidden('slice',$slice->{number}),
        ui_hidden('operation',$op), ui_hidden('stage',$stage ? 'apply' : 'preview'),
        ui_hidden('snapshot',$stage ? "$snap|$name" : $snap);
    if (!$stage && !$import) {
        print $text{'expand_name_zfs'},' ',ui_textbox('poolname','',28);
    }
    if ($stage) {
        print ui_hidden('poolname',$name) unless $import;
        print '<p>',ui_checkbox('exclusive',1,$text{'pool_exclusive'},0),'</p>' if $force;
        my $ack = $import ? $text{pool_ack} : html_escape(text($replace ? 'pool_replace_ack' : 'pool_create_ack',$dev) || $text{pool_ack});
        print '<p>',ui_checkbox('confirm',1,$ack,0,'required'),'</p>';
        print confirm_device_field($dev) if $import || $replace;
    }
    my $submit = $replace ? ($text{pool_replace} || $title) : $title;
    my $end = ui_form_end([[undef,$stage ? $submit : $text{'grow_preview'}]]);
    print $stage && ($import || $replace) ? danger_controls($end) : $end;
}
ui_print_footer($footer,$text{'slice_return'});
