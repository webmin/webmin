#!/usr/local/bin/perl
use strict;
use warnings;
require './bsdfdisk-lib.pl';
our (%in, %text);
read_disk_inputs();
my $remove = $in{remove} // '';
my $selected = $in{file} // '';
my $older = ($in{scope} // '') eq 'older';
my ($plan,$deleted);
# Review buttons belong to the selector form. Authentic may navigate to
# reviews using GET. Only the separate confirmation can change any files.
if (exists $in{review_one} || exists $in{review_older}) {
    disk_error($text{backup_changed}) if length $remove || exists $in{scope}
        || (exists $in{review_one} && exists $in{review_older});
    $remove = 'review';
    $older = exists $in{review_older};
}
if (length $remove) {
    require_disk_access('partitions');
    my $method = $ENV{REQUEST_METHOD} // '';
    disk_error($text{write_post}) unless $method eq 'POST' || ($method eq 'GET' && $remove eq 'review');
    disk_error($text{backup_changed}) unless !exists $in{save} && !exists $in{download} && $remove =~ /\A(?:review|apply)\z/
        && ($in{scope} // 'single') =~ /\A(?:single|older)\z/;
    if ($remove eq 'apply') {
        ($in{ack} // '') eq '1' or disk_error($text{backup_ack_required});
        begin_disk_write();
    }
    $plan = table_backup_delete_plan($selected,$older);
    if (!$plan || ($remove eq 'apply' && (!@{$plan->{items}}
        || ($in{snapshot} // '') ne $plan->{snapshot}))) {
        end_disk_write() if $remove eq 'apply';
        disk_error($text{backup_changed});
    }
    if ($remove eq 'apply') {
        $deleted = 0;
        for my $item (@{$plan->{items}}) {
            my $err = delete_table_backup($item->{file},$item->{digest},$plan->{catalog});
            if ($err) {
                end_disk_write();
                disk_error(text('backup_stopped',$deleted,$item->{file}).' '.$err);
            }
            ++$deleted;
            webmin_log('backup_delete','object',$item->{file});
        }
        end_disk_write();
        delete $in{other};
        delete $in{file} unless $older;
    }
}
if ($in{'save'}) {
    begin_disk_write();
    my ($disk) = grep { $_->{'device'} eq ($in{'device'} // '') } list_disks_partitions();
    disk_error($text{'disk_egone'}) unless $disk && $disk->{'scheme'};
    my $err = backup_partition_tables($disk);
    end_disk_write();
    disk_error($err) if $err;
}
if ($remove eq 'review') {
    ui_print_header(undef,$text{backup_title},'', "intro");
    my $count = scalar @{$plan->{items}};
    my $back = 'backups.cgi?file='.urlize($selected);
    if ($older) {
        print '<p><strong>',html_escape(text('backup_keep',$selected)),'</strong></p>';
    }
    if ($count) {
        print ui_alert_box(html_escape($text{backup_delete_warn}),'warning');
        print '<p>',html_escape(text('backup_count',$plan->{provider},$count)),'</p>',
            '<ol style="max-height:40vh;overflow:auto;overflow-wrap:anywhere">';
        for my $item (@{$plan->{items}}) {
            print '<li>',join('<br>',map { html_escape($_) } @{$item->{names}}),'</li>';
        }
        print '</ol>',ui_form_start('backups.cgi','post'),ui_hidden('file',$selected),
            ui_hidden('snapshot',$plan->{snapshot}),ui_hidden('remove','apply'),
            ui_hidden('scope',$older ? 'older' : 'single'),
            '<p>',ui_checkbox('ack',1,$text{backup_delete_ack},0),'</p>',
            danger_controls(ui_form_end([[undef,$older ? $text{backup_delete_list} : $text{backup_delete}]]));
    }
    else {
        print ui_alert_box(html_escape(text('backup_no_older',$plan->{provider})),'info');
    }
    ui_print_footer($back,$text{backup_title});
    exit;
}
my @files = table_backup_names();
my %known = map { $_ => 1 } @files;
my $read = sub {
    my ($name) = @_;
    disk_error($text{'backup_error'}) unless $known{$name};
    open my $fh, '<', table_backup_dir() . "/$name" or disk_error($text{'backup_error'});
    binmode $fh;
    local $/;
    my $data = <$fh>;
    close $fh;
    return $data;
};
if ($in{'download'}) {
    my $data = $read->($in{'download'});
    (my $filename = $in{download}) =~ tr{/}{-};
    print "Content-Type: application/octet-stream\r\n",
          "Content-Disposition: attachment; filename=\"$filename\"\r\n",
          "Cache-Control: no-store\r\n\r\n", $data;
    exit;
}
ui_print_header(undef, $text{'backup_title'}, '', "intro");
print disk_result(1,$older ? text('backup_older_done',$deleted,$plan->{provider}) :
    $text{backup_deleted}) if $remove eq 'apply';
print disk_result(1,$text{'backup_saved'}) if $in{'save'};
print ui_alert_box($text{'backup_info'}, 'info');
if (@files) {
    # Keep the original value for requests, but lead with the device and
    # separate the UTC timestamp from the suffix for same-second saves.
    my @opts = map {
        my $label = $_;
        $label =~ s{\A(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)-(\d+-\d+)[-/](.+)\z}{$8  |  $1-$2-$3 $4:$5:$6 UTC  ($7)};
        [$_,$label]
    } @files;
    print ui_form_start('backups.cgi','get');
    print ui_table_start($text{'backup_compare'}, undef, 2);
    print ui_table_row($text{'backup_file'}, ui_select('file', $in{'file'} || $files[0], \@opts));
    print ui_table_row($text{'backup_other'}, ui_select('other', $in{'other'} // '', [['','-'], @opts]));
    print ui_table_end(),ui_submit($text{backup_compare});
    if (disk_access('partitions')) {
        print action_line(danger_controls(ui_submit($text{backup_delete},'review_one')),
            html_escape($text{backup_delete_hint}));
        print action_line(danger_controls(ui_submit($text{backup_older},'review_older')),
            html_escape($text{backup_older_hint}));
    }
    print ui_form_end();
    print "<div style='display:flex;gap:1em;flex-wrap:wrap'>";
    for my $name ($in{'file'} || $files[0], $in{'other'}) {
        next unless $name;
        my $data = $read->($name);
        print "<div style='flex:1 1 24em;min-width:0'><b>$name</b> ",
              "<a download href='backups.cgi?download=$name'>$text{'backup_download'}</a>",
              "<pre style='overflow:auto'>",html_escape($data),"</pre></div>";
    }
    print "</div>";
    if (disk_access('partitions')) {
        my $file = $in{file} || $files[0];
        if (is_using_gpart() && disk_access('destroy_table') &&
            $file =~ m{\A[^/]+/([a-z]+[0-9]+)\.gpart\z}) {
            my $device = "/dev/$1";
            print danger_controls(disk_action('disk_table.cgi',$text{backup_restore},
                html_escape(text('restore_hint',$file,$device)),
                [['device',$device],['file',$file],['operation','restore']]));
        }
    }
}
else {
    print $text{'backup_none'};
}
ui_print_footer('', $text{'index_title'});
