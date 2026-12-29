#!/usr/local/bin/perl
# Show a form to create a filesystem on a partition

use strict;
use warnings;
no warnings 'redefine';
no warnings 'uninitialized';
require './bsdfdisk-lib.pl';
our ( %in, %text, $module_name );
read_disk_inputs();
our $bsdfdisk_reads;
local $bsdfdisk_reads = {};

# Get the disk and slice
# Validate input parameters to prevent command injection
$in{'device'} =~ /^[a-zA-Z0-9_\/.-]+$/ or disk_error($text{disk_edevice});
$in{'device'} !~ /\.\./                or disk_error($text{disk_edevice});
$in{'slice'} =~ /^\d+$/   or disk_error($text{slice_egone})     if $in{'slice'};
$in{'part'}  =~ /^[a-z]$/ or disk_error($text{part_egone}) if $in{'part'};
my @disks = &list_disks_partitions();
my ($disk) = grep { $_->{'device'} eq $in{'device'} } @disks;
$disk || disk_error( $text{'disk_egone'} );
my ($slice) = grep { $_->{'number'} eq $in{'slice'} } @{ $disk->{'slices'} };
$slice || disk_error( $text{'slice_egone'} );
my $object;
my $url_device = &urlize( $in{'device'} );
my $url_slice  = &urlize( $in{'slice'} );
my $url_part   = &urlize( $in{'part'} );

if ( $in{'part'} ne '' ) {
    $in{'part'} =~ /^[a-z]$/ or disk_error($text{part_egone});
    my ($part) = grep { $_->{'letter'} eq $in{'part'} } @{ $slice->{'parts'} };
    $part || disk_error( $text{'part_egone'} );
    $object = $part;
}
else {
    $object = $slice;
}

# If this device is part of a ZFS pool, offer dataset creation instead
my $zdev = get_zfs_device_info($object);
if ($zdev) {
    &ui_print_header( html_escape($object->{'desc'}), $text{'newfs_title'}, "", "intro");

    # Parent pool summary (best effort)
    my $parent   = $zdev->{'pool'};
    my $manage = sub {
        my $name = shift;
        my $url = "dataset.cgi?device=$url_device&slice=$url_slice&dataset=".urlize($name);
        $url .= "&part=$url_part" if $url_part;
        return '<a href="'.html_escape($url).'">'.$text{ds_manage}.'</a>';
    };
    my $parent_q = quote_path($parent);
    my ($parent_mount, $parent_acl) = ('', '');
    my $zlist    = &backquote_command(
        "zfs list -H -o name,used,avail,refer,mountpoint,acltype $parent_q 2>/dev/null"
    );
    if (!$? && $zlist) {
        chomp($zlist);
        my @cols = split( /\t/, $zlist );
        if ( @cols >= 5 && $cols[0] eq $parent ) {
            ($parent_mount, $parent_acl) = @cols[4,5];
            print "<b>$text{'newfs_zfs_parent'}</b>\n";
            print ui_columns_start(
                [
                    $text{'newfs_zfs_fs'},    $text{'newfs_zfs_used'},
                    $text{'newfs_zfs_avail'}, $text{'newfs_zfs_refer'},
                    $text{'newfs_zfs_mount'}
                ]
            );
            print ui_columns_row( [ map { html_escape($_) } @cols[ 0 .. 4 ] ] );
            print ui_columns_end();
            print "<br/>\n";
        }
    }

    # Existing filesystems under this pool
    my $zlist_fs = &backquote_command(
"zfs list -H -r -t filesystem -o name,used,avail,refer,mountpoint $parent_q 2>/dev/null"
    );
    if ($zlist_fs) {
        my @lines = split( /\n/, $zlist_fs );
        if ( @lines && $lines[0] =~ /^\Q$parent\E(\t|$)/ ) {
            shift @lines;
        }
        if (@lines) {
            print "<b>$text{'newfs_zfs_existing'}</b>\n";
            print ui_columns_start(
                [
                    $text{'newfs_zfs_fs'},    $text{'newfs_zfs_used'},
                    $text{'newfs_zfs_avail'}, $text{'newfs_zfs_refer'},
                    $text{'newfs_zfs_mount'}, $text{ds_actions}
                ]
            );
            foreach my $ln (@lines) {
                my @cols = split( /\t/, $ln );
                next unless @cols >= 5;
                print ui_columns_row(
                    [ (map { html_escape($_) } @cols[ 0 .. 4 ]), $manage->($cols[0]) ] );
            }
            print ui_columns_end();
            print "<br/>\n";
        }
    }

    # Existing volumes under this pool
    my $zlist_vol = &backquote_command(
"zfs list -H -r -t volume -o name,used,avail,refer,volsize $parent_q 2>/dev/null"
    );
    if ($zlist_vol) {
        my @lines = split( /\n/, $zlist_vol );
        if ( @lines && $lines[0] =~ /^\Q$parent\E(\t|$)/ ) {
            shift @lines;
        }
        if (@lines) {
            print "<b>$text{'newfs_zvol_existing'}</b>\n";
            print ui_columns_start(
                [
                    $text{'newfs_zvol_vol'},  $text{'newfs_zfs_used'},
                    $text{'newfs_zfs_avail'}, $text{'newfs_zfs_refer'},
                    $text{'newfs_zvol_volsize'}, $text{ds_actions}
                ]
            );
            foreach my $ln (@lines) {
                my @cols = split( /\t/, $ln );
                next unless @cols >= 5;
                print ui_columns_row(
                    [ (map { html_escape($_) } @cols[ 0 .. 4 ]), $manage->($cols[0]) ] );
            }
            print ui_columns_end();
            print "<br/>\n";
        }
    }

    my $can_create = disk_access('datasets');
    my $guid = $can_create ? writable_pool_guid($parent) : undef;
    if (!$guid) {
        print disk_result(0,$can_create ? $text{pool_changed} : $text{disk_denied});
        ui_print_footer($url_part
            ? ("edit_part.cgi?device=$url_device&slice=$url_slice&part=$url_part",$text{part_return})
            : ("edit_slice.cgi?device=$url_device&slice=$url_slice",$text{slice_return}));
        exit;
    }
    my %fs_descriptions = (
        'recordsize' => {
            '128K' => '128K ('.$text{newfs_opt_general_default}.')',
            '1M'   => '1M ('.$text{newfs_opt_media_large_files}.')',
            '4M'   => '4M',
            '16K'  => '16K ('.$text{newfs_opt_database}.')',
            '4K'   => '4K ('.$text{newfs_opt_vm}.')'
        },
        'compression' => {
            'lz4'  => 'lz4 ('.$text{newfs_opt_recommended}.')',
            'off'  => 'off ('.$text{newfs_opt_none}.')',
            'gzip' => 'gzip ('.$text{newfs_opt_high_compression}.')'
        },
        'atime' => {
            'off' => 'off ('.$text{newfs_opt_performance}.')',
            'on'  => 'on ('.$text{newfs_opt_record_access_time}.')'
        },
        'sync' => {
            'disabled' => 'disabled ('.$text{newfs_opt_performance}.')',
            'standard' => 'standard ('.$text{newfs_opt_safety}.')',
            'always'   => 'always ('.$text{newfs_opt_maximum_safety}.')'
        },
        'acltype' => {
            'nfsv4'    => 'nfsv4 ('.$text{newfs_opt_zfs_default}.')',
            'posixacl' => 'posixacl ('.$text{newfs_opt_linux_default}.')'
        },
        'aclinherit' => {
            'passthrough' => 'passthrough ('.$text{newfs_opt_smb_recommended}.')',
            'restricted'  => 'restricted ('.$text{newfs_opt_zfs_default}.')'
        },
        'aclmode' => {
            'passthrough' => 'passthrough ('.$text{newfs_opt_smb_recommended}.')',
            'discard'     => 'discard ('.$text{newfs_opt_zfs_default}.')'
        }
    );
    my @fs_order = (
        'recordsize', 'compression', 'atime',   'sync',
        'exec',       'canmount',    'acltype', 'aclinherit',
        'aclmode',    'xattr'
    );
    my %fs_defaults = (
        'recordsize'  => '128K',
        'compression' => 'lz4',
        'atime'       => 'off',
        'sync'        => 'default',
        'acltype'     => 'nfsv4',
        'aclinherit'  => 'passthrough',
        'aclmode'     => 'passthrough',
        'canmount'    => 'on',
        'exec'        => 'on',
        'xattr'       => 'sa',
    );
    my %fs_opts = (
        'recordsize' =>
          '512, 1K, 2K, 4K, 8K, 16K, 32K, 64K, 128K, 256K, 512K, 1M',
        'compression' => 'on, off, lz4, gzip',
        'atime'       => 'on, off',
        'sync'        => 'standard, always, disabled',
        'exec'        => 'on, off',
        'canmount'    => 'on, off, noauto',
        'acltype'     => 'nfsv4, posixacl',
        'aclinherit'  =>
          'discard, noallow, restricted, passthrough, passthrough-x',
        'aclmode' => 'discard, groupmask, passthrough',
        'xattr'   => 'on, off, sa',
    );
    my %acl_tooltips = (
        'acltype'    => $text{'newfs_zfs_acltype_desc'},
        'aclinherit' => $text{'newfs_zfs_aclinherit_desc'},
        'aclmode'    => $text{'newfs_zfs_aclmode_desc'},
    );

    my $base_url =
        "newfs_form.cgi?device="
      . $url_device
      . "&slice=$url_slice";
    $base_url .= "&part=$url_part" if ( $in{'part'} ne '' );
    my @tabs = (
        [ "zfs",  $text{'newfs_zfs_tab_fs'},  $base_url . "&mode=zfs" ],
        [ "zvol", $text{'newfs_zfs_tab_vol'}, $base_url . "&mode=zvol" ],
    );
    my $tab = ($in{mode} // '') eq 'zvol' ? 'zvol' : 'zfs';
    print &ui_tabs_start( \@tabs, "mode", $tab, 1 );
    print &ui_tabs_start_tab( "mode", "zfs" );

    print &ui_form_start( "zfs_create.cgi", "post", undef,
        "onsubmit='return validateFsForm(this)' data-badname='".html_escape($text{newfs_zfs_badname})."'" );
    print &ui_hidden( "device", $in{'device'} );
    print &ui_hidden( "slice",  $in{'slice'} );
    print &ui_hidden( "part",   $in{'part'} );
    print &ui_hidden( "parent", $parent );
    print ui_hidden('pool_guid',$guid);

    print &ui_table_start( $text{'newfs_zfs_header'}, 'width=100%', 2 );
    print &ui_table_row( $text{'newfs_zfs_name'},
        html_escape($parent) . "/" . &ui_textbox( "zfs", undef, 24 ) );
    my $mount_hint = $parent_mount =~ /\A(?:none|legacy)\z/
        ? text('newfs_zfs_mount_inactive', $parent_mount)
        : $text{'newfs_zfs_mount_blank'};
    print &ui_table_row( $text{'newfs_zfs_mountpoint'},
        &ui_filebox( 'mountpoint', '', 25, undef, undef, 1 )
        . '<br><small>' . html_escape($mount_hint) . '</small>' );
    print &ui_table_end();

    print &ui_table_start( $text{'newfs_zfs_opts'}, "width=100%", undef );
    foreach my $key (@fs_order) {
        my @options;
        push( @options, [ 'default', $text{newfs_opt_default} ] );
        foreach my $opt ( split( ", ", $fs_opts{$key} ) ) {
            my $label = $fs_descriptions{$key}{$opt} || $opt;
            push( @options, [ $opt, $label ] );
        }
        my $default_val = $fs_defaults{$key} || 'default';
        my $help =
          $acl_tooltips{$key}
          ? "<br><small><i>$acl_tooltips{$key}</i></small>"
          : "";
        my $selected = defined( $in{$key} ) ? $in{$key} : $default_val;
        print ui_table_row( $key . ': ',
            ui_select( $key, $selected, \@options, 1, 0, 0 ) . $help );
    }
    my $acltype = $in{acltype} // $fs_defaults{acltype};
    $acltype = $parent_acl if $acltype eq 'default';
    my $parent_has_path = $parent_mount =~ m{\A/} ? 1 : 0;
    my $blocked = !$parent_has_path || $acltype ne 'nfsv4'
        || ($in{canmount} // '') =~ /\A(?:off|noauto)\z/;
    my $flags = ui_checkbox('add_inherit', 1, $text{newfs_zfs_aclflags_desc},
        !$blocked && ($in{add_inherit} // 1), 'aria-describedby="bsd-acl-help"', $blocked);
    print ui_table_row(
        $text{'newfs_zfs_aclflags'},
        $flags . '<br><small id="bsd-acl-help" data-path="' . $parent_has_path
        . '" data-nfsv4="' . ($parent_acl eq 'nfsv4' ? 1 : 0) . '">'
        . html_escape($text{newfs_zfs_aclflags_help}) . '</small>'
    );
    print &ui_table_end();
    print &ui_form_end( [ [ undef, $text{'create'} ] ] );

    print &ui_tabs_end_tab( "mode", "zfs" );

    # ZVOL tab
    print &ui_tabs_start_tab( "mode", "zvol" );
    my %zvol_defaults = (
        'volblocksize'   => '16K',
        'compression'    => 'lz4',
        'sync'           => 'default',
        'logbias'        => 'latency',
        'primarycache'   => 'all',
        'secondarycache' => 'all',
    );
    my %zvol_opts = (
        'volblocksize'   => '512, 1K, 2K, 4K, 8K, 16K, 32K, 64K, 128K',
        'compression'    => 'on, off, lz4, gzip',
        'sync'           => 'standard, always, disabled',
        'logbias'        => 'latency, throughput',
        'primarycache'   => 'all, metadata, none',
        'secondarycache' => 'all, metadata, none',
    );
    my %zvol_desc = (
        'volblocksize' => {
            '512' => '512B',
            '1K'  => '1K',
            '2K'  => '2K',
            '4K'  => '4K ('.$text{newfs_opt_swap}.')',
            '8K'  => '8K ('.$text{newfs_opt_databases}.')',
            '16K' => '16K ('.$text{newfs_opt_vm_default}.')',
            '64K' => '64K ('.$text{newfs_opt_backups}.')',
        },
        'logbias' => {
            'latency'    => 'latency ('.$text{newfs_opt_databases_nfs_sync}.')',
            'throughput' => 'throughput ('.$text{newfs_opt_vm_media_backups}.')',
        },
        'primarycache' => {
            'all'      => 'all ('.$text{newfs_opt_filesystems}.')',
            'metadata' => 'metadata ('.$text{newfs_opt_vm_iscsi}.')',
            'none'     => 'none ('.$text{newfs_opt_swap}.')',
        },
        'secondarycache' => {
            'all'      => 'all ('.$text{newfs_opt_general_filesystems}.')',
            'metadata' => 'metadata ('.$text{newfs_opt_vm_databases}.')',
            'none'     => 'none ('.$text{newfs_opt_media}.')',
        },
    );

    print &ui_form_start( "zvol_create.cgi", "post", undef,
        "onsubmit='return validateZvolForm(this)' data-badname='".html_escape($text{newfs_zvol_badname}).
        "' data-badsize='".html_escape($text{newfs_zvol_badsize}).
        "' data-badreserve='".html_escape($text{newfs_zvol_badrefres})."'" );
    print &ui_hidden( "device", $in{'device'} );
    print &ui_hidden( "slice",  $in{'slice'} );
    print &ui_hidden( "part",   $in{'part'} );
    print &ui_hidden( "parent", $parent );
    print ui_hidden('pool_guid',$guid);
    print &ui_table_start( $text{'newfs_zvol_header'}, 'width=100%', 2 );
    print &ui_table_row( $text{'newfs_zvol_name'},
        html_escape($parent) . "/" . &ui_textbox( "zvol", undef, 24 ) );
    print &ui_table_row(
        $text{'newfs_zvol_size'},
        &ui_textbox(
            'size', undef, 20, undef, undef, "oninput='updateRefres()'"
        )
    );
    print &ui_table_end();

    print &ui_table_start( $text{'newfs_zvol_opts'}, "width=100%", undef );
    foreach my $key (
        qw(volblocksize compression sync logbias primarycache secondarycache))
    {
        my @options;
        push( @options, [ 'default', $text{newfs_opt_default} ] );
        foreach my $opt ( split( ", ", $zvol_opts{$key} ) ) {
            my $label = $zvol_desc{$key}{$opt} || $opt;
            push( @options, [ $opt, $label ] );
        }
        my $default_val = $zvol_defaults{$key} || 'default';
        my $selected    = defined( $in{$key} ) ? $in{$key} : $default_val;
        print ui_table_row( $key . ': ',
            ui_select( $key, $selected, \@options, 1, 0, 0 ) );
    }
    my $sparse_default = defined( $in{'sparse'} ) ? $in{'sparse'} : 1;
    print ui_table_row( $text{'newfs_zvol_sparse'},
            ui_yesno_radio( 'sparse', $sparse_default )
          . " <small>"
          . $text{'newfs_zvol_sparse_desc'}
          . "</small>" );
    print ui_table_row( $text{'newfs_zvol_refreservation'},
        ui_textbox( 'refreservation', 'none', 20 )
          . "<span id='refres_label' data-max='".html_escape($text{newfs_zvol_max}).
            "' data-thick='".html_escape($text{newfs_zvol_thick})."'></span>" );
    print &ui_table_end();
    print &ui_form_end( [ [ undef, $text{'create'} ] ] );
    print &ui_tabs_end_tab( "mode", "zvol" );

    print &ui_tabs_end(1);

    print <<'EOF';
<script type="text/javascript">
(function () {
    var help = document.getElementById('bsd-acl-help');
    var form = help && help.closest('form');
    if (!form) return;
    var fields = form.elements;
    var flags = fields.add_inherit;
    var wanted = flags.checked;
    function updateFlags() {
        var path = fields.mountpoint.value;
        var hasPath = path ? /^\/.+/.test(path) : help.dataset.path === '1';
        var acl = fields.acltype.value;
        var nfsv4 = acl === 'nfsv4' || (acl === 'default' && help.dataset.nfsv4 === '1');
        var auto = /^(on|default)$/.test(fields.canmount.value);
        flags.disabled = !(hasPath && auto && nfsv4);
        flags.checked = !flags.disabled && wanted;
    }
    flags.addEventListener('change', function () { wanted = flags.checked; });
    fields.mountpoint.addEventListener('input', updateFlags);
    form.addEventListener('change', updateFlags);
    updateFlags();
})();
function diskFormError(form, message) {
	var box = form.querySelector('.bsd-form-error');
	if (!box) {
		box = document.createElement('div');
		box.className = 'bsd-form-error ui_alert_box alert alert-danger';
		box.setAttribute('role', 'alert');
		box.tabIndex = -1;
		form.insertBefore(box, form.firstChild);
	}
	box.textContent = message;
	box.focus();
	return false;
}
function validateFsForm(form) {
	var name = (form.elements.zfs || form.elements.zvol).value;
	if (!/^[a-zA-Z0-9_][a-zA-Z0-9_.:-]*$/.test(name) || name.indexOf("..") !== -1) {
		return diskFormError(form, form.dataset.badname);
	}
	return true;
}
function validateZvolForm(form) {
	if (!validateFsForm(form)) return false;
	var size = form.size.value;
	var regex = /^\d+(\.\d+)?[KMGTP]?$/i;
	if (!size || !regex.test(size) || parseFloat(size) <= 0) {
		return diskFormError(form, form.dataset.badsize);
	}
	var ref = form.refreservation.value;
	if (!form.refreservation.disabled && ref && ref.toLowerCase() !== "none") {
		if (!regex.test(ref) || parseFloat(ref) <= 0) {
			return diskFormError(form, form.dataset.badreserve);
		}
		// Compare sizes when possible
		function toBytes(v) {
			var m = v.match(/^(\d+(?:\.\d+)?)([KMGTP]?)$/i);
			if (!m) return null;
			var n = parseFloat(m[1]);
			var u = (m[2] || "").toUpperCase();
			var mult = 1;
			if (u === "K") mult = 1024;
			else if (u === "M") mult = 1024*1024;
			else if (u === "G") mult = 1024*1024*1024;
			else if (u === "T") mult = 1024*1024*1024*1024;
			else if (u === "P") mult = 1024*1024*1024*1024*1024;
			return n * mult;
		}
		var sizeB = toBytes(size);
		var refB = toBytes(ref);
		if (sizeB && refB && refB > sizeB) {
			return diskFormError(form, form.dataset.badreserve);
		}
	}
	return true;
}
function updateRefres() {
	var sparseList = document.getElementsByName("sparse");
	var refres = document.getElementsByName("refreservation")[0];
	var size = document.getElementsByName("size")[0];
	var label = document.getElementById("refres_label");
	if (!sparseList || sparseList.length === 0 || !refres || !size || !label) return;
	var sparseOn = false;
	for (var i = 0; i < sparseList.length; i++) {
		if (sparseList[i].checked && sparseList[i].value === "1") {
			sparseOn = true;
		}
	}
	if (sparseOn) {
		refres.disabled = false;
		label.textContent = size.value ? " (" + label.dataset.max + " " + size.value + ")" : "";
	} else {
		refres.disabled = true;
		label.textContent = " (" + label.dataset.thick + ")";
	}
}
function bindSparseRadios() {
	var sparseList = document.getElementsByName("sparse");
	if (!sparseList) return;
	for (var i = 0; i < sparseList.length; i++) {
		sparseList[i].onclick = updateRefres;
	}
}
window.onload = function() { updateRefres(); bindSparseRadios(); };
</script>
EOF

    if ( $in{'part'} ne '' ) {
        &ui_print_footer(
            "edit_part.cgi?device=$url_device&slice=$url_slice&part=$url_part",
            $text{'part_return'}
        );
    }
    else {
        &ui_print_footer(
            "edit_slice.cgi?device=$url_device&slice=$url_slice",
            $text{'slice_return'} );
    }
    exit;
}

# Default: UFS newfs form
require_disk_access('partitions');
my $type_error = ufs_target_error($disk, $object);
disk_error($type_error) if $type_error;
my $inner = $in{'part'} ne '' ? $object : undef;
my $guard = partition_write_error($disk, $slice, $inner);
disk_error($guard) if $guard;
disk_error($text{'write_busy'}) if !$inner && $slice->{'scheme'};
my $fs = filesystem_signature($object->{device});
disk_error($text{ufs_probe_error}) unless defined $fs;
my $title = $fs eq 'ufs' ? $text{ufs_reformat} : $text{part_newfs};
&ui_print_header( html_escape($object->{'desc'}), $title, "", "intro");
print ui_alert_box($text{'backup_destructive'}, 'warning'), table_backup_offer($disk);

print &ui_form_start( "newfs.cgi", "post" );
print &ui_hidden( "device", $in{'device'} );
print &ui_hidden( "slice",  $in{'slice'} );
print &ui_hidden( "part",   $in{'part'} ) if $inner;
print ui_hidden('identity', partition_identity($slice, $inner));
print &ui_table_start( $text{'newfs_header'}, undef, 2 );

print &ui_table_row( $text{'part_device'}, "<tt>$object->{'device'}</tt>" );

print &ui_table_row( $text{'newfs_free'},
    &ui_opt_textbox( "free", undef, 4, $text{'newfs_deffree'} ) . "%" );

print &ui_table_row( $text{'newfs_trim'}, &ui_yesno_radio( "trim", 0 ) );

print &ui_table_row( $text{'newfs_label'}, label_input('UFS') );

print &ui_table_end();
print '<p>',($fs eq '' && is_using_gpart() ? first_format_confirmation($object->{device})
    : confirm_device_field($object->{device})),'</p>';
print disk_wait_indicator(text('job_format','UFS',$object->{device}));
print danger_controls(ui_form_end([[undef,$title]]));

if ( $in{'part'} ne '' ) {
    &ui_print_footer(
        "edit_part.cgi?device=$url_device&slice=$url_slice&part=$url_part",
        $text{'part_return'}
    );
}
else {
    &ui_print_footer(
        "edit_slice.cgi?device=$url_device&slice=$url_slice",
        $text{'slice_return'} );
}
