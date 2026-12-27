#!/usr/local/bin/perl
use strict;
use warnings;
require './bsdfdisk-lib.pl';
our (%in, %text, %config, $module_name, $bsdfdisk_reads);
local $bsdfdisk_reads = {};
local $ENV{LC_ALL} = 'C';

# Check prerequisites first
my $err = check_fdisk();
if ($err) {
    ui_print_header(undef, $text{'index_title'}, "", "intro", 1, 1, 0);
    print disk_result(0,text('index_problem',$err));
    ui_print_footer("/", $text{'index_return'});
    exit;
}

# Print header with help link
ui_print_header(undef, $text{'index_title'}, "", "intro", 1, 1, 0,
                help_search_link(is_using_gpart() ? "gpart" : "fdisk", "man"));
print ui_alert_box(html_escape($text{fdisk_legacy}), 'info') unless is_using_gpart();

# Keep da2 before da10 without changing device names in links.
my @disks = list_disks_partitions();
@disks = sort {
    my ($an,$ai) = $a->{device} =~ /^(.*?)(\d*)$/;
    my ($bn,$bi) = $b->{device} =~ /^(.*?)(\d*)$/;
    $an cmp $bn || ($ai || 0) <=> ($bi || 0)
} @disks;

if (@disks) {
    my (undef,$members) = build_zfs_devices_cache();
    print disk_overview_style(), '<div style="overflow-x:auto">';
    print ui_columns_start([
        $text{'index_dname'},
        $text{'index_dmodel'},
        $text{'index_dsize'},
        $text{disk_sectorsize},
        $text{index_scheme},
        $text{'index_dparts'},
        $text{disk_unallocated},
        $text{disk_use}
    ]);

    foreach my $d (@disks) {
        my $device      = $d->{'device'} // '';
        my $disk_name   = $device; $disk_name =~ s{^/dev/}{};
        my $bytes = $d->{'size'};
        my $size_display = $bytes ? ($d->{estimated_size} ? '~' : '').safe_nice_size($bytes) : '-';
        my $model       = $d->{'model'} // '-';
        my $url_device  = urlize($device);
        my $slices_cnt  = scalar(@{ $d->{'slices'} || [] });
        my $scheme = html_escape($d->{scheme} || ($d->{no_table} ? $text{table_none} : $text{status_unknown}));
        $scheme .= ' <strong class="text-danger">'.html_escape($text{index_corrupt}).'</strong>'
            if $d->{corrupt};

        print ui_columns_row([
            "<a href='edit_disk.cgi?device=$url_device'>".html_escape($disk_name)."</a>",
            html_escape($model),
            $size_display,
            $d->{estimated_sector} || !$d->{sectorsize} ? '-' : "$d->{sectorsize} $text{disk_bytes}",
            $scheme,
            $d->{scheme} ? $slices_cnt : '-',
            disk_space_cell($d),
            disk_usage_cell($d,$members),
        ]);
    }
    print ui_columns_end(), '</div><p><small>',html_escape($text{index_space_hint}),'</small></p>';
}
else {
    print "<b>$text{'index_none'}</b><p>\n";
}

print "<a href='backups.cgi'>$text{'backup_title'}</a>";
ui_print_footer("/", $text{'index_return'});
