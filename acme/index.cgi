#!/usr/local/bin/perl
# Manage shared ACME settings and show schedules from the certificate owners.

use strict;
use warnings;
no warnings 'once';
require './acme-lib.pl';
our (%in, %text);

&ReadParse();
my %access = &acme_access();
my @sections = &acme_sections(\%access);
my @timers = &acme_certbot_timers(\%access);
my $activity = $access{'view'} || $access{'requests'};
my $content = @sections || $activity || @timers;
&error($text{'err_denied'}) unless ($content || $access{'logs'});
&foreign_require("webmin");
my $webmin = &acme_webmin_ssl_access();
my $restricted;
my @modules = &list_acme_renewal_modules(\$restricted);
my $logs = &can_view_acme_logs(\%access, $webmin, $restricted);
&error($text{'err_denied'}) unless ($content || $logs);
my $cmd = $webmin::letsencrypt_cmd;
my $problem = &webmin::check_letsencrypt();
my $version = $cmd && &webmin::get_certbot_version($cmd);
my $subtitle = $version ? &text('index_version', $version) :
	       $cmd ? $text{'client_unknown'} :
	       $problem ? $text{'client_missing'} : $text{'client_builtin'};

&ui_print_header($subtitle, $text{'index_title'}, "", undef, 0, 1);
print &ui_alert($text{'saved'}, 'success') if (@sections && $in{'saved'});
if ($webmin::acme_settings->{'cmd'} && !$cmd) {
	print &ui_alert($text{'client_path_error'}, 'warning');
	}
print &ui_alert($problem, 'danger') if ($problem);
if (!$cmd && $access{'edit_client'} && &foreign_available("software")) {
	my $form = &webmin::get_letsencrypt_install_message("/acme/", $text{'index_title'});
	print &ui_alert_box($form, 'warn') if ($form);
	}

my @requests;
if ($activity) {
	@requests = &list_acme_requests() if ($access{'requests'});
	my @tabs;
	push(@tabs, [ 'renewals', $text{'tab_renewals'} ]) if ($access{'view'});
	push(@tabs, [ 'requests', $text{'tab_requests'} ]) if ($access{'requests'});
	my $tab = $in{'tab'} // $in{'mode'} // '';
	$tab = $tabs[0]->[0] unless (grep { $_->[0] eq $tab } @tabs);
	print &ui_page_start();
	print &ui_tabs_start(\@tabs, "tab", $tab, 1);
	if ($access{'view'}) {
		print &ui_tabs_start_tab("tab", "renewals");
		&print_renewals();
		print &ui_tabs_end_tab("tab", "renewals");
		}
	if ($access{'requests'}) {
		print &ui_tabs_start_tab("tab", "requests");
		&print_requests();
		&print_certbot_events() if ($logs);
		print &ui_tabs_end_tab("tab", "requests");
		}
	print &ui_tabs_end(1);
	print &ui_page_end();
	}

if (@sections || $logs) {
	my @links = map { "edit.cgi?section=$_" } @sections;
	my @titles = map { $text{'section_'.$_} } @sections;
	# Older themes check icon paths relative to the module directory.
	my %images = (client => 'network-globe', provider => 'secure-certificate',
		      keys => 'key-settings', hooks => 'terminal', history => 'text-document');
	my @icons = map { "../images/shared/$images{$_}.svg" } @sections;
	if ($logs) {
		push(@links, 'allmanual_form.cgi');
		push(@titles, $text{'logs_title'});
		push(@icons, '../images/shared/search-document.svg');
		}
	print &ui_hr() if ($activity);
	print &ui_subheading($text{'index_global'});
	&icons_table(\@links, \@titles, \@icons, scalar(@links));
	}

if (@timers) {
	print &ui_hr() if ($activity || @sections || $logs);
	my $rows = &ui_buttons_start();
	foreach my $timer (@timers) {
		my $name = $timer->{'name'};
		my $unit = &ui_tag('tt', $name);
		my $actions = $timer->{'actions'};
		foreach my $action (qw(start stop unmask)) {
			next unless ($actions->{$action});
			$rows .= &ui_buttons_row('timer.cgi', $text{'index_'.$action},
				&text('index_'.$action.'desc', $unit),
				[ [ 'timer', $name ], [ 'action', $action ] ]);
			}
		if ($actions->{'enable'}) {
			$rows .= &ui_buttons_row('timer.cgi', $text{'index_boot'},
				&text('index_bootdesc', $unit), [ [ 'timer', $name ] ],
				&ui_yesno_radio("boot_$name", $timer->{'enabled'}));
			}
		}
	# Some themes hard-code GET for button rows.
	$rows =~ s/\bmethod=(['"])get\1/method='post'/gi;
	print $rows, &ui_buttons_end();
	}

&ui_print_footer("/", $text{'index_return'});

# print_table(id, &headings, &rows)
# Let wide tables scroll without splitting dates or hostnames across lines.
sub print_table
{
my ($id, $headings, $rows) = @_;
my $table = &ui_columns_table($headings, 100, $rows, undef, 0, undef, undef, 1);
if ($id eq 'schedules') {
	# Keep product groups in place when sorting certificates by another column.
	my $fixed = q{data-order-fixed='[0,"asc"]' data-column-defs='[{"targets":0,"orderable":false}]'};
	$table =~ s/\bdata-sortable=/$fixed data-sortable=/;
	}
my $scroll = &ui_tag('div', $table, { 'id' => $id, 'class' => 'ui_table_scroll' });
print &ui_stack([ $scroll ], { 'class' => 'ui_table_layout' });
}

# table_cell(html, [sort-value])
# Keep each line intact and sort formatted values by the underlying data.
sub table_cell
{
my ($html, $order) = @_;
my $td = 'class="vertical-align-top"';
$td .= ' data-order="'.&html_escape($order).'"' if (defined($order));
return { 'type' => 'string', 'value' => $html, 'nowrap' => 1, 'td' => $td };
}

# certificate_cell(&certificate)
# Keep the owner's link visible when the list of other names is collapsed.
sub certificate_cell
{
my ($cert) = @_;
my @names = &uniquelc(grep { defined($_) && length($_) }
	($cert->{'domain'}, @{$cert->{'names'} || []}));
my $primary = shift(@names) || $cert->{'action'} || $text{'unknown'};
my $name = &html_escape($primary);
if ($cert->{'link'}) {
	my %attrs = ( 'href' => $cert->{'link'}, 'style' => 'padding: 0;' );
	$attrs{'title'} = $cert->{'action'} if ($cert->{'action'});
	$name = &ui_tag('a', $name, \%attrs);
	}
if (@names) {
	# Stack the list below the summary so their widths don't add up.
	$name = &ui_details({
		'class' => 'inline', 'html' => 1, 'title' => $name,
		'content' => join(&ui_br(), map { &html_escape($_) } @names) });
	}
return &table_cell($name, $primary);
}

# schedule_date(timestamp, [label], [description])
# Keep the exact local date and any renewal details in one help bubble.
sub schedule_date
{
my ($when, $label, $desc) = @_;
return '&mdash;' unless ($when);
my $date = &make_date($when);
my $help = $label ? &text($label, $date) : $date;
$help .= "\n".$desc if ($desc);
return &make_date_relative($when)."&nbsp;".&ui_help($help);
}

# renewal_row(&certificate, show-email)
# Use the same columns for fixed schedules, renewal windows and manual copies.
sub renewal_row
{
my ($cert, $show_email) = @_;
my $empty = '&mdash;';
my $state = $cert->{'state'};
my $badge = &ui_badge($text{'state_'.$state}, $state eq 'failed' ? 'danger' :
	$state eq 'active' ? 'success' : $state eq 'due' ? 'warning' : 'neutral',
	{ 'small' => 1, 'title' => $cert->{'hint'} });
my $schedule = $cert->{'period'} || '';
if ($cert->{'next'}) {
	$schedule .= &ui_br().&schedule_date($cert->{'next'}, 'next_run');
	}
elsif ($cert->{'start'}) {
	$schedule = &schedule_date($cert->{'start'}, 'window_from', $cert->{'desc'});
	}
my $algo = lc($cert->{'algo'} || '');
my $key = $algo eq 'ec' ? 'ECDSA' : $algo eq 'ed25519' ? 'Ed25519' : uc($algo);
my $size = $cert->{'size'} || '';
my @row = ( &table_cell(&html_escape($cert->{'service'}), $cert->{'service_order'}),
	&certificate_cell($cert),
	&table_cell($cert->{'issuer'} ? &html_escape($cert->{'issuer'}) : $empty),
	&table_cell($key ? &html_escape($key) : $empty),
	&table_cell($size =~ /^\d+$/ ? &text('key_bits', $size) : $empty, $size),
	&table_cell($badge),
	&table_cell($schedule || $empty, $cert->{'next'} || $cert->{'start'} || ''),
	&table_cell(&schedule_date($cert->{'expires'}), $cert->{'expires'} || ''),
	&table_cell(&schedule_date($cert->{'last'}), $cert->{'last'} || '') );
if ($show_email) {
	my $policy = $cert->{'renewal_email'} || '';
	my $email = $policy =~ /^(always|failure|never)$/ ? $text{'email_'.$policy} : $empty;
	$email .= &ui_br().&ui_note($text{'email_master'}, 0)
		if ($cert->{'email_master'} && $policy =~ /^(always|failure)$/);
	push(@row, &table_cell($email));
	}
return \@row;
}

# tab_message(message, [empty])
# Use the theme's spacing for tab descriptions and empty messages.
sub tab_message
{
my ($message, $empty) = @_;
return &ui_tag('div', &ui_tag('p', &html_escape($message),
	$empty ? { 'class' => 'vp-tab-empty' } : undef),
	{ 'class' => 'vui_ui_block' });
}

# Display the certificates visible to the current user across products.
sub print_renewals
{
my @certs;
if ($webmin) {
	my %server;
	&get_miniserv_config(\%server);
	my ($state, $period, $next) = &acme_webmin_schedule(\%server);
	my $names = $webmin::config{'letsencrypt_doms'} || '';
	my $noinstall = $webmin::config{'letsencrypt_nouse'};
	my $info = $noinstall ? {} : &acme_service_certificate(\%server, $names);
	my @requested = split(/\s+/, $names);
	my $requested = join(', ', @requested);
	my ($last) = grep { $_->[1] =~ /^(webmin|renew)$/ && $_->[3] ne 'staging' &&
			    $_->[6] eq $requested } @requests;
	$state = 'failed' if ($state eq 'active' && $last && $last->[4] ne 'ok');
	push(@certs, {
		'service' => 'Webmin', 'service_order' => 1, 'domain' => $info->{'cn'},
		'names' => $info->{'alt'} || \@requested,
		'link' => '../webmin/edit_ssl.cgi?mode=lets', 'action' => $text{'webmin_request'},
		'issuer' => $info->{'issuer_o'} || $info->{'issuer_cn'}, 'expires' => $info->{'expires'},
		'algo' => $info->{'algo'}, 'size' => $info->{'size'},
		'state' => $state, 'period' => $period, 'next' => $next, 'last' => $last && $last->[0],
		'hint' => $noinstall ? $text{'noinstall'} : undef });
	}
if (&foreign_available("usermin") && &foreign_installed("usermin")) {
	my %acl = &get_module_acl(undef, "usermin");
	if ($acl{'ssl'}) {
		&foreign_require("usermin");
		my %server;
		&usermin::get_usermin_miniserv_config(\%server);
		my $info = &acme_service_certificate(\%server);
		push(@certs, {
			'service' => 'Usermin', 'service_order' => 2,
			'domain' => $info->{'cn'}, 'names' => $info->{'alt'},
			'link' => '../usermin/edit_ssl.cgi?mode=current', 'action' => $text{'usermin_view'},
			'issuer' => $info->{'issuer_o'} || $info->{'issuer_cn'}, 'expires' => $info->{'expires'},
			'algo' => $info->{'algo'}, 'size' => $info->{'size'},
			'state' => 'manual', 'hint' => $text{'usermin_copy'} });
		}
	}
foreach my $m (@modules) {
	push(@certs, &module_renewals($m));
	}
if (@certs) {
	print &tab_message($text{'renewals_desc'});
	my @headings = @text{qw(product domain issuer key_type key_size status renewal expires last)};
	my $show_email = grep { defined($_->{'renewal_email'}) } @certs;
	push(@headings, $text{'renewal_email'}) if ($show_email);
	# List modules alphabetically, followed by Webmin and then Usermin.
	@certs = sort { $a->{'service_order'} cmp $b->{'service_order'} ||
			($a->{'expires'} || 0) <=> ($b->{'expires'} || 0) ||
			($a->{'domain'} // '') cmp ($b->{'domain'} // '') } @certs;
	my @rows = map { &renewal_row($_, $show_email) } @certs;
	&print_table("schedules", \@headings, \@rows);
	}
else {
	print &tab_message($text{'services_none'}, 1);
	}
}

# Convert a module's schedule entries into certificate table rows.
sub module_renewals
{
my ($m) = @_;
my @domains;
{
	local $main::error_must_die = 1;
	eval { @domains = &foreign_call($m->{'dir'}, "list_acme_renewals"); };
	if ($@) {
		print &ui_alert(&text('module_error', &html_escape($m->{'name'})), 'warning');
		return ();
		}
}
my @certs;
foreach my $d (@domains) {
	my $start = $d->{'expires'} && $d->{'window'} ? $d->{'expires'} - $d->{'window'} : undef;
	my $failed = ($d->{'failure'} || 0) > ($d->{'success'} || 0);
	my $state = $d->{'disabled'} ? 'disabled' :
		    !$d->{'managed'} || !$start ? 'unavailable' :
		    $failed ? 'failed' : $start <= time() ? 'due' : 'active';
	push(@certs, {
		'service' => $m->{'name'}, 'service_order' => '0 '.lc($m->{'name'}),
		'domain' => $d->{'domain'}, 'names' => $d->{'names'},
		'link' => $d->{'link'} ? "../$m->{'dir'}/$d->{'link'}" : undef,
		'algo' => $d->{'algo'}, 'size' => $d->{'size'},
		'renewal_email' => $d->{'renewal_email'}, 'email_master' => $d->{'email_master'},
		'issuer' => $d->{'issuer'}, 'expires' => $d->{'expires'}, 'state' => $state,
		'start' => $d->{'disabled'} || !$d->{'managed'} ? undef : $start,
		'desc' => $m->{'desc'}, 'last' => $failed ? $d->{'failure'} : $d->{'success'} });
	}
return @certs;
}

# Show recorded attempts only for products the user can access.
sub print_requests
{
my %sources;
if ($webmin) {
	@sources{qw(webmin renew)} = @text{qw(source_webmin source_renew)};
	}
foreach my $m (@modules) {
	my $source = $m->{'source'} || $m->{'dir'};
	$sources{$source} = &html_escape($m->{'name'});
	$sources{$source.'_renew'} = &text('source_module_renew', $sources{$source});
	}
my @rows;
foreach my $req (@requests) {
	my ($when, $source, $method, $server, $result, $elapsed, $names) = @$req;
	next unless (defined($sources{$source}));
	my $ok = $result eq 'ok';
	my $label = $ok ? $text{'state_ok'} : $text{'state_failed'};
	my $status = &ui_badge($label, $ok ? 'success' : 'danger', { 'small' => 1 });
	if (!$ok) {
		my $reason = $text{'reason_'.$result} || $text{'reason_failed'};
		$status .= &ui_br().&ui_note(&ui_tag('span', $reason,
			{ 'style' => 'white-space: normal; word-break: normal;' }), 0);
		}
	push(@rows, [ &table_cell(&make_date($when), $when),
		&table_cell($sources{$source}),
		&certificate_cell({ 'names' => [ split(/,\s*/, $names) ] }),
		&table_cell($text{'method_'.$method}),
		&table_cell($text{'server_'.$server}),
		&table_cell(&text('seconds', $elapsed), $elapsed),
		&table_cell($status, $label) ]);
	}
if (!@rows) {
	print &tab_message($text{'requests_none'}, 1);
	return;
	}
print &tab_message(&text('requests_desc', &acme_history_limit('history_limit')));
&print_table("history", [ @text{qw(when product names method endpoint duration result)} ], \@rows);
}

# Summarize the latest events from the current client log.
sub print_certbot_events
{
my ($log) = &read_acme_log('letsencrypt.log', 256*1024);
($log) = &read_acme_log('certbot.log', 256*1024) unless (defined($log));
return unless (defined($log));
my $limit = &acme_history_limit('events_limit');
my @events = &acme_certbot_events($log, $limit);
return unless (@events);
print &tab_message(&text('events_desc', $limit));
print &ui_feed(\@events);
}
