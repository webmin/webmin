#!/usr/local/bin/perl
use strict;
use warnings;
require './bsdfdisk-lib.pl';
our (%in,%text,$bsdfdisk_reads);
read_disk_inputs();
local $ENV{LC_ALL}='C';
local $bsdfdisk_reads;
error_setup($text{ds_manage});
my $stage=$in{stage} // '';
my $apply=$stage eq 'apply';
growth_request_method($stage) && $stage =~ /\A(?:preview|apply)?\z/ or disk_error($text{ds_invalid});
my $editable = disk_access('datasets');
require_disk_access('datasets') if $stage;
begin_disk_write('datasets') if $apply;
my ($disk,$slice,$part)=growth_request_objects(\%in);
my $member=get_zfs_device_info($part || $slice) or disk_error($text{ds_invalid});
my $pool=$member->{pool};
my $ds=$in{dataset} // '';
$pool =~ /\A[A-Za-z][\w.:-]*\z/ && $ds =~ m{\A\Q$pool\E(?:/[A-Za-z0-9_][A-Za-z0-9_.:-]*)+\z}
    or disk_error($text{ds_invalid});
my $q=quote_path($ds);
my $p=quote_path($pool);
my $read=sub {
    my ($query,$optional)=@_;
    my $result=backquote_command("$query 2>/dev/null");
    if ($? || !defined $result || !length $result) {
        return '' if $optional;
        disk_error($text{ds_invalid});
    }
    chomp $result;
    return $result;
};
my $properties=$read->("zpool list -Hp -o name,guid,health,readonly,bootfs $p");
my ($poolid,$boot)=$properties =~ /\A\Q$pool\E\h+(\d+)\h+ONLINE\h+off\h+(\S+)\z/;
disk_error($text{ds_invalid}) unless $poolid && ($boot eq '-' || $boot =~ m{^\Q$pool\E(?:/|$)})
    && $boot !~ m{^\Q$ds\E(?:/|$)};
my $fields='name,guid,type,mounted,compression,volsize,volblocksize';
my $state=$read->("zfs list -Hp -o $fields $q");
my ($name,$guid,$kind,$mounted,$compression,$size,$block)=split /\t/,$state;
disk_error($text{ds_invalid}) unless $name eq $ds && $guid =~ /^\d+$/ && $kind =~ /^(filesystem|volume)$/ && defined $block;
my $vol=$kind eq 'volume';
my ($parent) = $ds =~ m{^(.+)/};
my ($effective,$source) = split /\t/,$read->("zfs get -H -o value,source compression $q",1),2;
my $known = defined $source && $effective eq $compression;
disk_error($text{ds_invalid}) if $stage && !$known;
my $local = $known && ($source eq 'local' || $source eq 'received');
my $origin = !$known ? $text{status_unknown}
    : $source =~ /^inherited from (.+)$/ ? text('ds_from',$1)
    : $source =~ /^(local|received|default)$/ ? $text{"ds_$source"} : $source;
my $identity=join '|',$poolid,$boot,split(/\t/,$state),($source // '');
my $action=$in{ds_op} // '';
my $value=$apply ? ($in{value} // '') : ($in{"ds_$action"} // '');
my @methods=qw(lz4 zstd gzip on off);
my ($cmd,$after,$dry,$mount);
my $change_path=$action eq 'rename' || $action eq 'destroy';
my ($blocked,@dependencies);
if (!$stage || $change_path) {
    my $tree=$read->("zfs list -Hr -t all -o name,type $q",1);
    my @rows = split /\n/,$tree;
    $blocked=$text{ds_busy} unless grep { $_ eq "$ds\t$kind" } @rows;
    for my $row (@rows) {
        next if $row eq "$ds\t$kind";
        my ($item,$type) = split /\t/,$row;
        if ($item =~ m{^\Q$ds\E[/@#]} && ($type // '') =~ /\A(?:volume|filesystem|snapshot|bookmark)\z/) {
            push @dependencies,[$item,$type];
        }
        else { $blocked=$text{ds_busy} }
    }
    $blocked ||= $text{ds_children} if @dependencies;
    if ($vol) {
        my @status=fdisk::device_status("/dev/zvol/$ds");
        $blocked=$text{ds_busy} if $status[2] || $mounted ne '-';
    }
    elsif ($mounted eq 'yes') {
        my @rows=map { [split ' '] } split /\n/,$read->('mount -p',1);
        my @own=grep { @$_ >= 3 && $_->[0] eq $ds && $_->[2] eq 'zfs' } @rows;
        $mount=$own[0][1] if @own == 1;
        # Refuse system mounts, aliases and submounts that would be hidden
        # by a move. Leave the actual non-forced unmount to OpenZFS.
        if (!$mount || $mount !~ m{\A/[A-Za-z0-9_./:+-]+\z}
            || $mount =~ m{\A/(?:boot|dev|etc|bin|sbin|lib|libexec|root|proc|rescue)(?:/|\z)}
            || $mount =~ m{\A/(?:usr|var|tmp|home)(?:/|\z)}
            || grep { @$_ < 3 || ($_->[1] eq $mount && $_->[0] ne $ds)
                    || index($_->[1],"$mount/")==0 } @rows) {
            $blocked=$text{ds_busy};
        }
    }
    elsif ($mounted ne 'no') { $blocked=$text{ds_busy} }
}
if ($stage) {
    if ($change_path) {
        disk_error($blocked) if $blocked;
        if ($action eq 'rename') {
            $value =~ /\A[A-Za-z0-9_][A-Za-z0-9_.:-]{0,127}\z/ or disk_error($text{ds_invalid});
            ($after=$ds) =~ s{[^/]+$}{$value};
            disk_error($text{ds_invalid}) if $after eq $ds;
            $cmd="zfs rename $q ".quote_path($after);
        }
        else {
            disk_error($text{ds_invalid}) if length $value;
            $cmd="zfs destroy $q";
            $dry=$read->("zfs destroy -nv $q");
        }
    }
    elsif ($action eq 'compression' && grep { $_ eq $value } @methods) {
        disk_error($apply ? $text{ds_invalid} : $text{ds_same}) if $value eq $compression && $source eq 'local';
        $cmd="zfs set compression=$value $q";
    }
    elsif ($action eq 'inherit' && $local && !length $value) {
        my $next=$read->('zfs get -H -o value compression '.quote_path($parent));
        $after = $next;
        $cmd="zfs inherit compression $q";
    }
    elsif ($vol && $action eq 'volsize') {
        my $bytes=size_in_blocks($value,'MiB',1);
        $bytes && $block =~ /^[1-9]\d*$/ && $size =~ /^\d+$/ && $bytes > $size && $bytes % $block == 0
            or disk_error($text{ds_invalid});
        $cmd="zfs set volsize=$bytes $q";
    }
    else { disk_error($text{ds_invalid}) }
    my $confirmed=join '|',$identity,($action eq 'inherit' ? ($after) : ()),($mount // ''),$cmd;
    ($in{identity} // '') eq ($apply ? $confirmed : $identity) or disk_error($text{ds_invalid});
    $identity=$confirmed;
}
my $url=zfs_form_url($disk,$slice,$part,$vol ? 'zvol' : 'zfs');
my $manage_url = sub {
    my ($target) = @_;
    return $url if $target eq $pool;
    return 'dataset.cgi?device='.urlize($disk->{device}).'&slice='.urlize($slice->{number})
        .($part ? '&part='.urlize($part->{letter}) : '').'&dataset='.urlize($target);
};
if ($apply) {
    ($in{confirm} // '') eq $ds or disk_error($text{ds_invalid});
    disk_error($text{ds_mount_confirm}) if $mount && ($in{allow_unmount} // '') ne '1';
    my $err=disk_write_command($cmd);
    end_disk_write();
    disk_error($err) if $err;
    webmin_log("dataset_$action",$kind,$ds,{value=>$value});
}
ui_print_header(undef,$text{ds_manage},'', "intro");
unless ($apply) {
    print ui_table_start($text{$vol ? 'ds_volume' : 'ds_filesystem'},undef,2);
    print ui_table_row($text{ds_parent},'<a href="'.html_escape($manage_url->($parent)).'">'.html_escape($parent).'</a>');
    print ui_table_row($text{ds_name},zfs_detail_name($ds,1));
    print ui_table_row($text{ds_method},html_escape($compression));
    if ($vol) {
        no warnings 'once';
        local $main::theme_forbid_nice_size=1;
        print ui_table_row($text{ds_size},html_escape(nice_size($size)));
        print ui_table_row($text{ds_block},html_escape(nice_size($block)));
    }
    else {
        print ui_table_row($text{ds_mounted},$mounted eq 'yes' ? $text{yes} :
            $mounted eq 'no' ? $text{no} : html_escape($mounted));
        print ui_table_row($text{ds_path},html_escape($mount)) if defined $mount;
    }
    print ui_table_row($text{ds_source},html_escape($origin));
    print ui_table_row($text{ds_next},html_escape($after)) if $action eq 'inherit';
    print ui_table_end();
    if (@dependencies) {
        print '<details open><summary>',html_escape($text{ds_deps}),' (',scalar @dependencies,')</summary>',
              '<ul style="max-height:14em;overflow:auto;line-height:1.9">';
        for my $dep (@dependencies) {
            my ($item,$type) = @$dep;
            my $label=html_escape($item);
            if ($item =~ m{\A\Q$ds\E/[A-Za-z0-9_][A-Za-z0-9_.:-]*\z}) {
                $label='<a href="'.html_escape($manage_url->($item)).'">'.$label.'</a>';
            }
            print '<li>',html_escape($text{"ds_$type"}),' &middot; ',$label,'</li>';
        }
        print '</ul></details>';
    }
    print ui_alert_box($editable ? $text{ds_warn} : $text{disk_denied},'warning');
    print table_backup_offer($disk) if $editable;
}
my $form=sub {
    my ($op)=@_;
    print ui_form_start('dataset.cgi','post');
    for (qw(device slice part dataset)) { print ui_hidden($_,$in{$_}) if exists $in{$_} }
    print ui_hidden('ds_op',$op),ui_hidden('stage',$stage ? 'apply' : 'preview');
    print ui_hidden('identity',$identity);
};
if ($apply) {
    print '<h3>',html_escape($action eq 'rename' ? $after : $ds),'</h3>';
    print disk_result(1,$text{ds_done});
    print '<pre>',html_escape($cmd),'</pre>';
}
elsif ($stage) {
    $form->($action);
    print '<pre>',html_escape($cmd),'</pre>';
    print '<pre>',html_escape($dry),'</pre>' if defined $dry;
    print ui_hidden('value',$value);
    if ($mount) {
        print '<p>',html_escape(text('ds_mount_warn',$mount)),'</p>',
              '<p>',ui_checkbox('allow_unmount',1,$text{ds_mount_confirm},0),'</p>';
    }
    print $text{ds_confirm},' ',ui_textbox('confirm','',42);
    my $end = ui_form_end([[undef,$text{"ds_$action"}]]);
    print $action eq 'destroy' ? danger_controls($end) : $end;
}
elsif ($editable && $known) {
    my ($leaf)=$ds =~ m{([^/]+)$};
    print '<p>',html_escape($blocked),'</p>' if $blocked;
    print '<p>',html_escape(text('ds_mount_warn',$mount)),'</p>' if $mount && !$blocked;
    for my $op (qw(rename compression inherit volsize destroy)) {
        next if $op eq 'inherit' && !$local;
        next if $op eq 'volsize' && !$vol;
        next if $blocked && ($op eq 'rename' || $op eq 'destroy');
        $form->($op);
        my $style=$op eq 'destroy' ? 'btn-danger' : 'btn-default';
        my $button = qq{<button id="ds-act-$op" type="submit" class="btn $style" style="min-width:min(100%,14em);white-space:normal;margin:0">};
        print '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:.45em 1em;margin:.7em 0">',
              ($op eq 'destroy' ? danger_controls($button) : $button),
              html_escape($text{"ds_$op"}),'</button>';
        my $tags=qq{aria-labelledby="ds-act-$op" style="max-width:100%"};
        if ($op eq 'compression') {
            my @choices=map { [$_,$_] } @methods;
            unshift @choices,['',$compression] unless grep { $_ eq $compression } @methods;
            print ui_select('ds_compression',$compression,\@choices,undef,0,0,0,$tags);
        }
        elsif ($op eq 'rename') {
            print ui_textbox('ds_rename',$leaf,30,0,128,$tags),html_escape($text{ds_help});
        }
        elsif ($op eq 'volsize') {
            print ui_textbox('ds_volsize','',16,0,undef,$tags),html_escape($text{ds_total});
        }
        print '</div>',ui_form_end();
    }
}
elsif (!$known) { print disk_result(0,$text{ds_invalid}) }
if ($apply && $action eq 'rename') { ui_print_footer($manage_url->($after),$text{ds_manage}) }
else { ui_print_footer($url,$text{pool_datasets}) }
