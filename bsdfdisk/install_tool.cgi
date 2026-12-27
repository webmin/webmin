#!/usr/local/bin/perl
# Review and install a missing formatter. This endpoint never formats a disk.
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
require './bsdfdisk-lib.pl';
our (%in,%text,$module_config_directory);
read_disk_inputs();
error_setup($text{pkg_title});
require_disk_access('install_tools');
local $ENV{LC_ALL} = 'C';
local $ENV{PATH} = '/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin';
my $device = $in{device} // '';
my $index = $in{slice} // '';
my $stage = $in{stage} // '';
($ENV{REQUEST_METHOD} // '') eq 'POST' && is_using_gpart()
    && $stage =~ /\A(?:apply)?\z/ && !exists $in{part}
    && $device =~ m{\A/dev/(?:ada|ad|da|amrd|nvd|vtbd|nda)[0-9]+\z}
    && $index =~ /\A[1-9][0-9]*\z/ or disk_error($text{data_invalid});
my $apply = $stage eq 'apply';
my $client = '/usr/local/sbin/pkg';  # Avoid the FreeBSD bootstrap stub.
has_command($client) or disk_error($text{pkg_missing});
my $lock = "$module_config_directory/install_tool";
if ($apply) {
    ($in{ack} // '') eq '1' or disk_error($text{pkg_confirm});
    lock_file($lock) or disk_error($text{pkg_busy});
}
my ($disk) = grep { $_->{device} eq $device } list_disks_partitions();
disk_error($text{disk_egone}) unless $disk && ($disk->{scheme} // '') =~ /\A(?:GPT|MBR)\z/;
my $path = $device.($disk->{scheme} eq 'GPT' ? 'p' : 's').$index;
my ($slice) = grep { $_->{number} eq $index && $_->{device} eq $path } @{$disk->{slices}};
disk_error($text{slice_egone}) unless $slice;
my $lookup = sub {
    return grep { defined $_->{package} && $_->{package} eq ($in{package} // '') }
        slice_formats($disk,$slice);
};
my ($format) = $lookup->();
disk_error($text{data_invalid}) unless $format;
disk_error($text{pkg_present}) if formatter_command($format->{tool});
# Use only the server-side package name. Both runs use the same local catalogue.
my $pkg = $format->{package};
my $plan = backquote_command("$client install -U -n $pkg </dev/null 2>&1");
my $rc = $?;
# Some pkg versions return EXIT_FAILURE after a dry run because no
# interactive approval was given. Accept only a complete install plan.
my $failed = ($rc != 0 && $rc != 256) || !defined $plan
    || $plan !~ /^New packages to be INSTALLED:\h*$/m
    || $plan !~ /^\h+\Q$pkg\E:\h+\S+/m
    || $plan !~ /^Number of packages to be installed:\h+[1-9]\d*\h*$/m
    || $plan =~ /^\h*(?:pkg(?:-static)?:|.*\b(?:error|failed|fatal):)/im;
my $snapshot = sha256_hex(join "\0",$path,$slice->{type},$pkg,($plan // ''));
my $back = 'edit_slice.cgi?device='.urlize($device).'&slice='.$index;
if ($failed) {
    unlock_file($lock) if $apply;
    ui_print_header(undef,$text{pkg_title},'', "intro");
    print disk_result(0,$text{pkg_plan_failed});
    print '<pre>',html_escape($plan),'</pre>' if defined $plan;
}
elsif (!$apply) {
    ui_print_header(undef,$text{pkg_title},'', "intro");
    print '<p>',html_escape(text('pkg_explain',$pkg)),'</p><pre>',html_escape($plan),'</pre>';
    print ui_form_start('install_tool.cgi','post'),ui_hidden('device',$device),
        ui_hidden('slice',$index),ui_hidden('package',$pkg),ui_hidden('stage','apply'),
        ui_hidden('snapshot',$snapshot),'<p>',ui_checkbox('ack',1,$text{pkg_confirm},0),'</p>',
        danger_controls(ui_form_end([[undef,text('pkg_install',$pkg)]]));
}
else {
    if (($in{snapshot} // '') ne $snapshot) {
        unlock_file($lock);
        disk_error($text{pkg_changed});
    }
    ui_print_unbuffered_header(undef,$text{pkg_title},'', "intro");
    my $cmd = "$client install -U -y $pkg";
    additional_log('exec',undef,$cmd);
    my $out = backquote_command("$cmd </dev/null 2>&1");
    my $bad = $? || !defined $out;
    # Discard pre-install misses, including both names of the exFAT tool.
    my $ok;
    {
        no warnings 'once';
        local %main::has_command_cache;
        my ($check) = $lookup->();
        $ok = !$bad && formatter_command($check->{tool});
    }
    unlock_file($lock);
    webmin_log($ok ? 'pkg_install' : 'pkg_failed','object',$pkg);
    my $result = $bad ? 'pkg_failed' : $ok ? 'pkg_done' : 'pkg_unverified';
    print disk_result($ok,text($result,$pkg));
    print '<pre>',html_escape($out),'</pre>' if length($out // '');
}
ui_print_footer($back,$text{slice_return});
