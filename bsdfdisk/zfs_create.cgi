#!/usr/local/bin/perl
# Create a ZFS filesystem (dataset) within the pool owning this device

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
&error_setup( $text{'newfs_zfs_err'} );
begin_disk_write('datasets');

# Validate input parameters to prevent command injection
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/ or disk_error($text{disk_edevice});
$in{'device'} !~ /\.\./                or disk_error($text{disk_edevice});
$in{'slice'}  =~ /^\d+$/               or disk_error($text{slice_egone});
$in{'part'}   =~ /^[a-z]$/ or disk_error($text{part_egone}) if $in{'part'};

&has_command('zfs') or disk_error( $text{'newfs_zfs_nozfs'} );

# Get the disk and slice
my @disks = &list_disks_partitions();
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

# Determine ZFS pool for this device
my $zdev = get_zfs_device_info($object);
$zdev || disk_error( $text{'newfs_zfs_notinpool'} );
my $parent = $zdev->{'pool'};
verify_create_pool($parent,\%in);

# Validate dataset name
my $name = $in{'zfs'};
$name =~ s/^\s+|\s+$//g if defined $name;
valid_dataset_leaf($parent,$name) or disk_error($text{newfs_zfs_badname});
($in{add_inherit} // '0') =~ /\A[01]\z/ or disk_error($text{disk_bad_input});
my $dataset = $parent . "/" . $name;

# Allowed property values
my %allowed = (
    'recordsize' =>
      { map { $_ => 1 } qw(512 1K 2K 4K 8K 16K 32K 64K 128K 256K 512K 1M) },
    'compression' => { map { $_ => 1 } qw(on off lz4 gzip) },
    'atime'       => { map { $_ => 1 } qw(on off) },
    'sync'        => { map { $_ => 1 } qw(standard always disabled) },
    'exec'        => { map { $_ => 1 } qw(on off) },
    'canmount'    => { map { $_ => 1 } qw(on off noauto) },
    'acltype'     => { map { $_ => 1 } qw(nfsv4 posixacl) },
    'aclinherit'  => {
        map { $_ => 1 }
          qw(discard noallow restricted passthrough passthrough-x)
    },
    'aclmode' => { map { $_ => 1 } qw(discard groupmask passthrough) },
    'xattr'   => { map { $_ => 1 } qw(on off sa) },
);

my @props =
  qw(recordsize compression atime sync exec canmount acltype aclinherit aclmode xattr);
my @opts;
foreach my $p (@props) {
    next if ( !defined $in{$p} || $in{$p} eq '' || $in{$p} eq 'default' );
    $allowed{$p} && $allowed{$p}->{ $in{$p} }
      or disk_error( &text( 'newfs_zfs_badopt', $p ) );
    push( @opts, "-o $p=" . &quote_path( $in{$p} ) );
}
if ( defined $in{'mountpoint'} && $in{'mountpoint'} ne '' ) {
    my $mp = $in{mountpoint};
    # A local path must name a directory below / without traversal segments.
    $mp =~ m{\A(?:none|legacy|/(?!/)[^/]+(?:/[^/]+)*)\z}
        && $mp !~ m{/(?:\.|\.\.)(?:/|\z)} && length($mp) < 1024
        or disk_error($text{newfs_zfs_badmount});
    push @opts, '-o mountpoint=' . quote_path($mp);
}

my $url = zfs_form_url($disk, $slice, $part, 'zfs');
my $cmd = "zfs create " . join( " ", @opts ) . " " . &quote_path($dataset);
&additional_log( 'exec', undef, $cmd );
my $err = disk_write_command($cmd);
my $message = $text{'newfs_zfs_err'};
my $skipped;
unless (defined $err) {
    &webmin_log( "zfs-create", "dataset", $dataset, { parent => $parent } );
    if ( $in{'add_inherit'} ) {
        $err = apply_acl_inheritance($dataset, \$skipped);
        $message = $text{'newfs_zfs_acl_failed'};
    }
}
end_disk_write();
if ($skipped) {
    ui_print_header(undef, $text{newfs_zfs_title}, '', "intro");
    print ui_alert_box(html_escape(text('newfs_zfs_acl_skipped', $dataset)), 'info');
    ui_print_footer($url, $text{pool_datasets});
}
else {
    zfs_create_result($url, $text{'newfs_zfs_title'}, $message, $err);
}
