#!/usr/local/bin/perl
# Show SMART status for a given device
use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
local $ENV{LC_ALL} = 'C';

# Validate device param
my $device = $in{device} // '';
$device =~ m{\A/dev/[a-z]+[0-9]+\z} && grep { "/dev/$_" eq $device } _disk_devices()
    or disk_error($text{disk_edevice});

# Check smartctl availability
&has_command('smartctl')
  or disk_error( $text{'index_ecmd'}
    ? &text( 'index_ecmd', 'smartctl' )
    : 'smartctl not available' );

my $dev_html = &html_escape($device);

&ui_print_header( $dev_html, $text{'disk_smart'} || 'SMART Status', "", "intro");

print "<div class='panel panel-default'>\n";
print "<div class='panel-heading'><h3 class='panel-title'>"
  . text('disk_smart_for', "<tt>$dev_html</tt>") . "</h3></div>\n";
print "<div class='panel-body'>\n";

sub _smartctl_needs_type {
    my ($out) = @_;
    return ( $out =~ /Please specify device type with the -d option/i
          || $out =~ /Unknown USB bridge/i );
}

sub _smartctl_no_smart {
    my ($out) = @_;
    return ( $out =~ /Read Device Identity failed/i
          || $out =~ /unsupported scsi opcode/i
          || $out =~ /Device does not support SMART/i
          || $out =~ /SMART support is:\s*Unavailable/i
          || $out =~ /mandatory SMART command failed/i );
}

my $cmd      = "smartctl -a " . &quote_path($device) . " 2>&1";
my $out      = &backquote_command($cmd);
my $status   = $?;
my $used_cmd = $cmd;
my $note;

# If smartctl requests a device type or indicates SMART unsupported,
# try common USB bridge options.
if ( _smartctl_needs_type($out) || _smartctl_no_smart($out) ) {
    my @types = (
        'sat,auto',    'sat',        'scsi',       'auto',
        'usbjmicron',  'usbprolific', 'usbcypress', 'usbsunplus',
    );
    my $best_out = $out;
    my $best_cmd = $cmd;
    my $best_status = $status;
    foreach my $t (@types) {
        my $try_cmd = "smartctl -a -d $t " . &quote_path($device) . " 2>&1";
        my $try_out = &backquote_command($try_cmd);
        my $try_status = $?;

        # If it still needs a type, keep trying
        if ( _smartctl_needs_type($try_out) ) {
            $best_out = $try_out;
            $best_cmd = $try_cmd;
            $best_status = $try_status;
            next;
        }

        # If SMART commands fail, try permissive once
        if ( _smartctl_no_smart($try_out) ) {
            my $perm_cmd = "smartctl -a -T permissive -d $t "
              . &quote_path($device) . " 2>&1";
            my $perm_out = &backquote_command($perm_cmd);
            my $perm_status = $?;
            if (   !_smartctl_needs_type($perm_out)
                && !_smartctl_no_smart($perm_out) )
            {
                $out      = $perm_out;
                $used_cmd = $perm_cmd;
                $status = $perm_status;
                last;
            }
            $best_out = $perm_out;
            $best_cmd = $perm_cmd;
            $best_status = $perm_status;
            next;
        }

        # Success
        $out      = $try_out;
        $used_cmd = $try_cmd;
        $status = $try_status;
        last;
    }
    if ( $used_cmd eq $cmd ) {
        $out      = $best_out;
        $used_cmd = $best_cmd;
        $status = $best_status;
        if ( _smartctl_no_smart($out) ) {
            $note = $text{'disk_smart_usb'};
        }
    }
}

if ($note) {
    print "<div class='alert alert-warning'>$note</div>\n";
}
# smartctl also returns non-zero bits for health and error-log findings.
my $unreadable = !length($out // '') || ($status & 127) || (($status >> 8) & 3)
    || _smartctl_no_smart($out) || _smartctl_needs_type($out);
print disk_result(0,$text{disk_smart_error}) if $unreadable;
print smart_summary($out, $unreadable);
print "<pre>" . &html_escape("Command: $used_cmd\n\n$out") . "</pre>\n";
print "</div></div>\n";

&ui_print_footer( "edit_disk.cgi?device=" . &urlize($device),
    $text{'disk_return'} );
