#!/usr/local/bin/perl
# Create a ZFS volume (zvol) within the pool owning this device

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
&error_setup( $text{'newfs_zvol_err'} );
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

# Validate zvol name and size
my $name = $in{'zvol'};
$name =~ s/^\s+|\s+$//g if defined $name;
valid_dataset_leaf($parent,$name) or disk_error($text{newfs_zvol_badname});
my $size = $in{'size'};
$size =~ s/^\s+|\s+$//g if defined $size;
my $capacity = zvol_bytes($size) or disk_error($text{newfs_zvol_badsize});
my $dataset = $parent . "/" . $name;

# Allowed property values
my %allowed = (
    'volblocksize' => { map { $_ => 1 } qw(512 1K 2K 4K 8K 16K 32K 64K 128K) },
    'compression'  => { map { $_ => 1 } qw(on off lz4 gzip) },
    'sync'         => { map { $_ => 1 } qw(standard always disabled) },
    'logbias'      => { map { $_ => 1 } qw(latency throughput) },
    'primarycache' => { map { $_ => 1 } qw(all metadata none) },
    'secondarycache' => { map { $_ => 1 } qw(all metadata none) },
);

my @props =
  qw(volblocksize compression sync logbias primarycache secondarycache);
my @opts;
foreach my $p (@props) {
    next if ( !defined $in{$p} || $in{$p} eq '' || $in{$p} eq 'default' );
    $allowed{$p} && $allowed{$p}->{ $in{$p} }
      or disk_error( &text( 'newfs_zvol_badopt', $p ) );
    push( @opts, "-o $p=" . &quote_path( $in{$p} ) );
}

my $sparse = $in{'sparse'} // '0';
$sparse =~ /\A[01]\z/ or disk_error($text{disk_bad_input});
my $refres = $in{'refreservation'};
if ( defined $refres ) {
    $refres =~ s/^\s+|\s+$//g;
    if ( $refres ne '' && lc($refres) ne 'none' ) {
        my $reserved = zvol_bytes($refres);
        $sparse && $reserved && $reserved->bcmp($capacity) <= 0
          or disk_error($text{newfs_zvol_badrefres});
        push( @opts, "-o refreservation=" . &quote_path($refres) );
    }
}

my $url = zfs_form_url($disk, $slice, $part, 'zvol');
my $cmd =
    "zfs create "
  . ( $sparse ? "-s " : "" ) . "-V "
  . &quote_path($size) . " "
  . join( " ", @opts ) . " "
  . &quote_path($dataset);
&additional_log( 'exec', undef, $cmd );
my $err = disk_write_command($cmd);
unless (defined $err) {
    &webmin_log( "zfs-create", "zvol", $dataset,
        { parent => $parent, volsize => $size } );
}
end_disk_write();
zfs_create_result($url, $text{'newfs_zvol_title'}, $text{'newfs_zvol_err'}, $err);
