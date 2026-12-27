#!/usr/local/bin/perl
# Review and apply one partition table operation.
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
require './bsdfdisk-lib.pl';
our (%in,%text,$bsdfdisk_reads);
read_disk_inputs();
local $ENV{LC_ALL} = 'C';
local $bsdfdisk_reads;
error_setup($text{table_title});
my $stage = $in{stage} // '';
my $op = $in{operation} // '';
my $device = $in{device} // '';
my $single = $op eq 'delete_boot';
my $restore = $op eq 'restore';
my $file = $in{file} // '';
my $index = $in{slice} // '';
my ($base) = $device =~ m{\A/dev/((?:ada|ad|da|amrd|nvd|vtbd|nda)[0-9]+)\z};
growth_request_method($stage) && $stage =~ /\A(?:apply)?\z/
    && $op =~ /\A(?:destroy|delete_boot|restore|GPT|MBR)\z/ && $base && is_using_gpart()
    && ($single ? $index =~ /\A[1-9]\d*\z/ : !exists $in{slice})
    && !exists $in{part} or disk_error($text{table_request});
my $destroy = $op eq 'destroy';
my $removal = $single || $destroy;
my $cap = $removal || $restore ? 'destroy_table' : 'partitions';
require_disk_access($cap);
my $apply = $stage eq 'apply';
my $target = $single ? "${device}p$index" : $device;
my $phrase = $single ? "DELETE $target" : $destroy ? "DESTROY $device"
           : $restore ? "RESTORE $device" : $device;
if ($apply) {
    ($in{confirm_device} // '') eq $phrase && ($in{ack} // '') eq '1'
        or disk_error($text{table_confirm_error});
    begin_disk_write($cap);
}
my ($disk) = grep { $_->{device} eq $device } list_disks_partitions()
    or disk_error($text{disk_egone});
my $scheme = $disk->{scheme} // '';
my @slices = @{$disk->{slices}};
my @nested = grep { $_->{scheme} } @slices;
my $plan;
if ($restore) {
    disk_error($text{restore_nested}) if @nested;
    $plan = table_restore_plan($disk,$file) or disk_error($text{restore_invalid});
    $removal = 1 if $scheme;
}
disk_error($text{table_changed}) if $disk->{corrupt} || ($removal
    ? ($scheme !~ /\A(?:GPT|MBR)\z/ || $disk->{no_table})
    : (!$disk->{no_table} || $scheme || @slices));
my ($selected) = grep { $_->{device} eq $target && $_->{number} eq $index } @slices;
disk_error($text{write_boot}) if $single && (!$selected || !boot_delete_candidate($disk,$selected));
my $boot = $removal && grep { boot_partition_type($_->{type}) || $_->{active} } @slices;

my $media = sub { verified_disk_media($disk) };
my $read = sub {
    my ($cmd) = @_;
    my $out = backquote_command("$cmd 2>/dev/null");
    disk_error(text('table_probe',$cmd)) if $? || !defined $out;
    return $out;
};
my $check = sub {
    my $g = $media->() or disk_error($text{table_identity});
    disk_error($text{table_busy}) unless ($g->{mode} // '') eq 'r0w0e0'
        || ($single && ($g->{mode} // '') =~ /\Ar\d+w\d+e\d+\z/ && !$disk->{used});
    my $tables = _gpart_tables() or disk_error($text{table_changed});
    my @state = ($op,$target,$g->{identity});
    my @child_state;
    if ($restore) {
        my $fresh = table_restore_plan($disk,$file) or disk_error($text{restore_invalid});
        disk_error($text{backup_changed}) unless $fresh->{digest} eq $plan->{digest};
        push @state,$file,$plan->{digest};
    }
    my %uuids;
    if ($removal) {
        ($tables->{$base} // '') =~ /^=>\h*\d+\h+\d+\h+\Q$base\E\h+\Q$scheme\E\b/
            or disk_error($text{table_changed});
        if (!$single) {
            my %children = map { disk_name($_->{device}) => 1 } grep { $_->{scheme} } @slices;
            for my $name (keys %$tables) {
                next unless $name =~ /\A\Q$base\E[sp]\d+/;
                disk_error($text{table_changed}) unless delete $children{$name};
            }
            disk_error($text{table_changed}) if keys %children;
        }
        # Include every provider in the review, including nested BSD labels.
        for my $table ($disk, grep { !$single && $_->{scheme} } @slices) {
            my $parent = disk_name($table->{device});
            $parent =~ /\A\Q$base\E(?:[sp][1-9]\d*)?\z/ && !$table->{corrupt}
                && ($table == $disk || $table->{scheme} eq 'BSD')
                or disk_error($text{table_changed});
            my $list = $read->('gpart list '.quote_path($parent));
            my ($head,$consumer) = split /^Consumers:/m, $list;
            $consumer && $consumer =~ /^1\.\h+Name:\h*\Q$parent\E\h*$/m
                && $head =~ /^Geom name:\h*\Q$parent\E\h*$/m
                && $head =~ /^scheme:\h*\Q$table->{scheme}\E\h*$/m
                && $head =~ /^state:\h*OK\h*$/m && $head =~ /^modified:\h*false\h*$/m
                or disk_error($text{table_changed});
            my @parts = $table == $disk ? @slices : @{$table->{parts}};
            my %expected = map { disk_name($_->{device}) => $_ } @parts;
            my (undef,@providers) = split /^\h*\d+\.\h+Name:\h+/m, $head;
            for my $row (@providers) {
                my ($name) = $row =~ /\A(\S+)/;
                my $p = delete $expected{$name} or disk_error($text{table_changed});
                my $end = $p->{startblock} + $p->{blocks} - 1;
                $row =~ /^\h+start:\h*\Q$p->{startblock}\E\h*$/m
                    && $row =~ /^\h+end:\h*\Q$end\E\h*$/m
                    && $row =~ /^\h+type:\h*\Q$p->{type}\E\h*$/m
                    or disk_error($text{table_changed});
                if ($boot && $scheme eq 'GPT' && $table == $disk) {
                    my ($raw) = $row =~ /^\h+rawuuid:\h*(\S+)\h*$/mi;
                    my $id = boot_partition_guid($raw);
                    disk_error($text{table_changed}) unless $id && !$uuids{$id}++;
                }
                next if $single && $p != $selected;
                if ($single) {
                    disk_error($text{write_boot}) if $row =~ /^\h+attrib:.*\b(?:active|bootme|bootonce|bootfailed)\b/mi;
                    disk_error($text{table_changed}) unless $row =~ /^\h+index:\h*\Q$index\E\h*$/m
                        && !exists $tables->{$name};
                }
                my @use = fdisk::device_status($p->{device});
                disk_error($text{table_busy}) if $p->{used} || $use[2]
                    || $row !~ /^\h+Mode:\h*r0w0e0\h*$/m;
            }
            disk_error($text{table_changed}) if keys %expected;
            if ($table == $disk) { push @state,$head }
            else { push @child_state,$head }
        }
    }
    else {
        disk_error($text{table_changed}) if exists $tables->{$base};
        # A disk without a partition table may still hold a whole-disk filesystem.
        my $fs = backquote_command('fstyp -u '.quote_path($device).' 2>&1');
        disk_error($text{table_signature}) unless $? == 256 && defined $fs
            && $fs =~ /\A(?:fstyp: )?\Q$device\E: filesystem not recognized\s*\z/;
    }
    my $mounted = $read->('mount -p');
    my $swap = $read->('swapinfo -k');
    disk_error($text{table_busy}) unless $mounted =~ /^\S+\s+\/\s+/m && $swap =~ /^Device\s+/m;
    my $pools = has_command('zpool') ? $read->('zpool status -P') : '';
    my $aliases = $read->('glabel status -s');
    my $scope = disk_name($target);
    my @paths = ($scope);
    my %resolved;
    for (split /\n/, $aliases) {
        next unless /\S/;
        my ($alias,$status,$provider) = split ' ';
        disk_error($text{table_busy}) unless defined $provider;
        s{^/dev/}{} for $alias,$provider;
        $resolved{$alias} = exists $resolved{$alias} && $resolved{$alias} ne $provider ? '' : $provider;
        push @paths,$alias if $provider =~ /\A\Q$scope\E(?:[ps]\d+[a-h]?)?(?:\.eli)?\z/;
    }
    my $uses = join "\n", $mounted, $swap, $pools;
    disk_error($text{table_busy}) if $single && $uses =~ m{^\h*(?:/dev/)?\Q$base\E(?:\.|\s|$)}m;
    for my $path (@paths) {
        disk_error($text{table_busy}) if $uses =~ m{^\h*(?:/dev/)?\Q$path\E(?:[ps]\d+[a-h]?)?(?:\.|\s|$)}m;
    }
    if ($boot) {
        disk_error($text{boot_firmware}) unless has_command('efibootmgr');
        my $current = current_boot_guid($read->('efibootmgr -v')) or disk_error($text{boot_firmware});
        disk_error($text{boot_current}) if $uuids{$current};
        my $evidence = separate_boot_disk($base,$mounted,$pools,\%resolved) or disk_error($text{boot_unknown});
        push @state,$current,$evidence;
    }
    return ($g,sha256_hex(join "\0",@state,@child_state),sha256_hex(join "\0",@state));
};

my ($geom,$snapshot,$outer_snapshot) = $check->();
my $restore_cmd = sub {
    my ($t) = @_;
    return 'gpart restore '.($t->{parent} || !$scheme ? '' : '-F ').
        ($t->{scheme} eq 'GPT' ? '-l ' : '').quote_path($t->{name});
};
my $cmd = ($single ? "gpart delete -i $index " :
    $destroy ? 'gpart destroy '.(@slices ? '-F ' : '') : "gpart create -s $op ")
    . quote_path($base);
if ($restore) {
    $cmd = join "\n",map { $restore_cmd->($_).' < '.$_->{name}.'.gpart' } @{$plan->{tables}};
}
elsif ($destroy && @nested) {
    $cmd = join "\n",(map { 'gpart destroy '.(@{$_->{parts}} ? '-F ' : '').quote_path(disk_name($_->{device})) } @nested),$cmd;
}
if ($apply) {
    ($in{snapshot} // '') eq $snapshot or disk_error($text{table_changed});
    if ($removal) {
        my $err = backup_partition_tables($disk);
        disk_error($err) if $err;
    }
    my (undef,$fresh) = $check->();
    $fresh eq $snapshot or disk_error($text{table_changed});
    if ($restore) {
        for my $t (@{$plan->{tables}}) {
            my $media_now = $media->();
            disk_error($text{restore_stop}) unless $media_now && $media_now->{identity} eq $geom->{identity}
                && $media_now->{mode} eq 'r0w0e0';
            my $existing;
            if (my $p = $t->{parent}) {
                # GEOM may already have tasted an old disklabel at this offset.
                # Never force a nested restore over a different live table.
                my $maps = _gpart_tables() or disk_error($text{restore_stop});
                $existing = exists $maps->{$t->{name}};
                my $live = checked_provider({parent=>$base,target=>{%$p,device=>'/dev/'.$t->{name}},
                    index=>$p->{number},scheme=>$plan->{tables}[0]{scheme},sectorsize=>$disk->{sectorsize}},$p->{blocks});
                disk_error($text{restore_stop}) unless $live && ($live->{mode} // '') eq 'r0w0e0';
            }
            unless ($existing) {
                my $output;
                my $status = execute_command($restore_cmd->($t),\$t->{raw},\$output,\$output);
                disk_error($text{restore_stop}.' '.($output // '')) if !defined $status || $status;
            }
            my $saved = backquote_command('gpart backup '.quote_path($t->{name}).' 2>/dev/null');
            my $actual = !$? && $saved && parse_saved_table($saved,$t->{limit},$disk->{sectorsize});
            disk_error($text{restore_stop}) unless $actual && $actual->{layout} eq $t->{layout};
        }
    }
    else {
        if ($destroy && @nested) {
            for my $child (@nested) {
                my $err = clear_bsd_table($disk,$child);
                disk_error($text{nested_partial}.' '.$err) if defined $err;
                $child->{scheme}=undef;
                $child->{parts}=[];
                my (undef,undef,$outer) = $check->();
                disk_error($text{nested_partial}) unless $outer eq $outer_snapshot;
            }
            $cmd = 'gpart destroy -F '.quote_path($base);
        }
        my $err = disk_write_command($cmd);
        disk_error((@nested && $destroy ? "$text{nested_partial} " : '').$err) if defined $err;
    }
    my $after = $media->();
    my $tables = _gpart_tables();
    my $verified = $after && $after->{identity} eq $geom->{identity} && $tables
        && ($restore ? ($tables->{$base} // '') =~ /^=>\h*\d+\h+\d+\h+\Q$base\E\h+\Q$plan->{tables}[0]{scheme}\E\b/
                         && $tables->{$base} !~ /\[CORRUPT\]/
            : $single ? boot_deletion_verified($disk,$selected,$tables->{$base})
            : $destroy ? !exists $tables->{$base}
            : ($tables->{$base} // '') =~ /^=>\h*\d+\h+\d+\h+\Q$base\E\h+\Q$op\E\b/
              && $tables->{$base} !~ /\[CORRUPT\]/);
    if ($verified && $restore) {
        my %wanted = map { $_->{name} => 1 } grep { $_->{parent} } @{$plan->{tables}};
        for my $name (grep { /^\Q$base\E[sp]\d+/ } keys %$tables) {
            # A stale label may have reappeared at a reused offset.
            $verified = 0 unless delete $wanted{$name} && $tables->{$name} !~ /\[CORRUPT\]/;
        }
        $verified = 0 if keys %wanted;
    }
    end_disk_write();
    webmin_log($restore ? 'table_restore' : $single ? 'delete' : $destroy ? 'table_destroy' : 'table_create',
        $single ? 'slice' : 'disk',$target,
        {scheme=>$restore ? $plan->{tables}[0]{scheme} : $removal ? $scheme : $op,verified=>$verified ? 1 : 0});
    disk_error($text{table_verify}) unless $verified;
}

my $title = $restore ? $text{backup_restore} : $single ? $text{boot_delete} : $destroy ? $text{table_destroy} : text('table_create',$op);
ui_print_header(undef,$title,'', "intro");
if ($apply) {
    print disk_result(1,text($restore ? 'restore_done' : $single ? 'boot_deleted' :
        $destroy ? 'table_destroyed' : 'table_created',$target));
} else {
    print '<p role="alert"><strong>',html_escape($restore ? $text{restore_warn} : $single ? text('boot_warn',$target) :
        $destroy ? $text{table_warn} : $text{table_init_warn}),'</strong></p>';
    print ui_table_start($text{disk_details},undef,2);
    print ui_table_row($text{disk_device},html_escape($device));
    print ui_table_row($text{disk_model},html_escape($geom->{descr} || $disk->{model} || '-'));
    print ui_table_row($text{disk_ident},html_escape($geom->{ident} || $geom->{lunid}));
    print ui_table_row($text{disk_size},safe_nice_size($disk->{size}));
    print ui_table_row($text{disk_scheme},$scheme || $text{table_none});
    for my $p (@slices) {
        next if $single && $p != $selected;
        print ui_table_row(html_escape($p->{device}),html_escape($p->{type}).' '.
            safe_nice_size($p->{blocks}*$disk->{sectorsize}));
        for my $child (@{$p->{parts} || []}) {
            print ui_table_row(html_escape($child->{device}),html_escape($child->{type}).' '.
                safe_nice_size($child->{blocks}*$disk->{sectorsize}));
        }
    }
    print ui_table_end(),'<pre>',html_escape($cmd),'</pre>';
    if ($restore) {
        print '<b>',html_escape($file),'</b>';
        print '<p role="alert">',html_escape($text{restore_legacy}),'</p>' if $plan->{legacy};
        print '<pre>',html_escape($_->{raw}),'</pre>' for @{$plan->{tables}};
    }
    print '<p role="alert">',html_escape($text{nested_remove}),'</p>' if $destroy && @nested;
    print table_backup_offer($disk) if $removal;
    print ui_form_start('disk_table.cgi','post'),ui_hidden('device',$device),
        ui_hidden('operation',$op),ui_hidden('stage','apply'),ui_hidden('snapshot',$snapshot);
    print ui_hidden('slice',$index) if $single;
    print ui_hidden('file',$file) if $restore;
    print '<p>',ui_checkbox('ack',1,$single ? $text{boot_ack} : $text{table_ack},0),'</p>';
    print '<label>',html_escape(text('table_type',$phrase)),' ',
        ui_textbox('confirm_device','',34,0,undef,'required autocomplete="off"'),'</label> ';
    print danger_controls('<button type="submit" class="btn btn-danger">'),html_escape($title),'</button>',ui_form_end();
}
ui_print_footer('edit_disk.cgi?device='.urlize($device),$text{disk_return});
