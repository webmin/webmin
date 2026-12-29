#!/usr/local/bin/perl
# Check the filesystem on a partition

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
&error_setup( $text{'fsck_err'} );
my $repair = ($in{repair} // '') eq '1';
begin_disk_write() if $repair;

# Get the disk and slice
my @disks = &list_disks_partitions();
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/
  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'device'} !~ /\.\./  or disk_error( $text{'disk_edevice'} || 'Invalid device' );
$in{'slice'}  =~ /^\d+$/ or disk_error( $text{'slice_egone'} );
$in{'part'}   =~ /^[a-z]$/ or disk_error( $text{'part_egone'} ) if $in{'part'};
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk || disk_error( $text{'disk_egone'} );
my ($slice) = grep { $_->{'number'} eq $in{'slice'} } @{ $disk->{'slices'} };
$slice || disk_error( $text{'slice_egone'} );
my ( $object, $part );

if ( $in{'part'} ne '' ) {
    ($part) = grep { $_->{'letter'} eq $in{'part'} } @{ $slice->{'parts'} };
    $part || disk_error( $text{'part_egone'} );
    $object = $part;
}
else {
    $object = $slice;
}

my $dev = $object->{device};
my $guard = partition_write_error($disk,$slice,$part);
disk_error($guard) if $guard;
disk_error($text{write_busy}) if !$part && $slice->{scheme};
my $type = detect_filesystem_type($dev);
disk_error($text{fsck_unrecognized}) unless $type && $type =~ /\A(?:ufs|msdosfs|ext2fs)\z/;
my $tool = filesystem_checker($type) or disk_error(checker_missing($type));
my $ext = $type eq 'ext2fs';
# A clean flag alone does not establish that an EXT volume was checked.
my $cmd = $tool.($ext ? ' -f' : '').($repair ? ' -y ' : ' -n ').quote_path($dev);
my $identity = partition_identity($slice,$part).":$type";
if ($repair) {
    disk_error($text{write_changed}) unless ($in{identity} // '') eq $identity;
    disk_error($text{device_confirm_error}) unless ($in{confirm_device} // '') eq $dev;
}
ui_print_unbuffered_header(html_escape($object->{desc} // ''),$text{fsck_title},'', "intro");
print text('fsck_checking','<tt>'.html_escape($dev).'</tt>'),"<br>\n";
my $wait = $repair ? $text{job_repair} : $text{job_check};
print disk_wait_indicator($wait,1);
additional_log('exec',undef,$cmd);
my $out = backquote_command("$cmd 2>&1");
my $status = $?;
end_disk_write() if $repair;
print disk_wait_finished(),'<pre>',html_escape($out // ''),'</pre>';
# e2fsck uses a bit mask. Only an uncorrected error (4) alone warrants
# offering repair. An operational failure (8) can also occur alongside 4.
my $code = defined $out && $status >= 0 && !($status & 255) ? $status >> 8 : -1;
if ($code == 0) {
    print disk_result(1,$text{fsck_done});
}
elsif ($ext && $repair && $code >= 1 && $code <= 3) {
    print disk_result(1,($code & 2) ? $text{fsck_reboot} : $text{fsck_fixed});
}
else {
    my $errors = $ext ? $code == 4 : ($code > 0 && $code < 126);
    $errors = 0 if ($out // '') =~ /^execve:/m;
    print disk_result(0,$errors ? $text{fsck_failed} : $text{fsck_incomplete});
    if (!$repair && disk_access('partitions') && $errors) {
        print ui_alert_box($text{fsck_repair_warn},'warning'),table_backup_offer($disk);
        print ui_form_start('fsck.cgi','post'),ui_hidden('device',$disk->{device}),
            ui_hidden('slice',$slice->{number}),ui_hidden('identity',$identity),ui_hidden('repair',1);
        print ui_hidden('part',$part->{letter}) if $part;
        print confirm_device_field($dev),disk_wait_indicator($text{job_repair}),
            danger_controls(ui_form_end([[undef,$text{fsck_fix2}]]));
    }
}
webmin_log('fsck',$part ? 'part' : 'object',$dev,{%$object,repair=>$repair,status=>$status});

if ( $in{'part'} ne '' ) {
    my $url_device = &urlize( $in{'device'} );
    my $url_slice  = &urlize( $in{'slice'} );
    my $url_part   = &urlize( $in{'part'} );
    &ui_print_footer(
        "edit_part.cgi?device=$url_device&slice=$url_slice&part=$url_part",
        $text{'part_return'}
    );
}
else {
    my $url_device = &urlize( $in{'device'} );
    my $url_slice  = &urlize( $in{'slice'} );
    &ui_print_footer(
        "edit_slice.cgi?device=$url_device&slice=$url_slice",
        $text{'slice_return'} );
}
