# Shared ACME client defaults and request history.
BEGIN { push(@INC, ".."); }
use strict;
use warnings;
use WebminCore;
&init_config();

our ($module_root_directory, $module_var_directory, %config, %text);
do "$module_root_directory/acme-funcs.pl" or die $@ || $!;

# get_acme_settings(&webmin-config, [&overrides])
# Only inherit Webmin's client settings. Its hostnames and job belong to Webmin.
sub get_acme_settings
{
my ($old, $overrides) = @_;
return &acme_defaults($old, $overrides || \%config);
}

# get_acme_client(command)
# Keep the client search order used by existing installations.
sub get_acme_client
{
my ($cmd) = @_;
return &has_command($cmd) if ($cmd);
return &has_command("letsencrypt-auto") || &has_command("letsencrypt") ||
       &has_command("certbot-auto") || &has_command("certbot");
}

# acme_edit_permissions()
# List the independent settings and timer permissions.
sub acme_edit_permissions
{
return qw(edit_dns_wait edit_provider edit_keys edit_history edit_timer edit_client edit_log_dir edit_hooks);
}

# acme_acl_defaults(&access)
# Keep the previous view/edit grants for accounts without individual settings.
sub acme_acl_defaults
{
my ($access) = @_;
my $edit = $access->{'edit'} ? 1 : 0;
$access->{'requests'} //= $access->{'view'};
$access->{'logs'} //= $access->{'view'} && $edit && !$access->{'noconfig'} ? 1 : 0;
foreach my $key (&acme_edit_permissions()) {
	$access->{$key} //= $edit;
	}
}

# acme_access()
# Apply the editing restrictions here so the ACL form retains individual grants.
sub acme_access
{
my %access = &get_module_acl(undef, 'acme');
$access{'noconfig'} = 1 if (&is_readonly_mode());
&acme_acl_defaults(\%access);
if ($access{'noconfig'}) {
	$access{$_} = 0 foreach (&acme_edit_permissions());
	}
return %access;
}

# acme_certbot_timers(&access)
# Offer only installed Certbot timers and actions allowed in both modules.
# Rebuild the same list on submission so a form cannot target another unit.
sub acme_certbot_timers
{
my ($access) = @_;
return () unless ($access->{'edit_timer'} && &foreign_available("systemd") &&
		  &foreign_installed("systemd"));
&foreign_require("systemd");
return () unless (defined(&systemd::get_unit_state));
my @timers;
foreach my $name (qw(certbot.timer certbot-renew.timer)) {
	my ($state) = &systemd::get_unit_state($name);
	next unless ($state && $state->{'LoadState'} =~ /^(loaded|masked)$/);
	my $file = $state->{'UnitFileState'} // '';
	my $masked = $state->{'LoadState'} eq 'masked' || $file =~ /^masked/;
	my %actions;
	if ($state->{'ActiveState'} eq 'active') {
		$actions{'stop'} = \&systemd::stop_unit if (&systemd::systemd_can_runtime('stop', 0));
		}
	elsif (!$masked && &systemd::systemd_can_runtime('start', 0)) {
		$actions{'start'} = \&systemd::start_unit;
		}
	if ($masked) {
		$actions{'unmask'} = \&systemd::unmask_unit if (&systemd::systemd_can_mask(0));
		}
	elsif ($file =~ /^(enabled|disabled|enabled-runtime)$/ && &systemd::systemd_can_boot(0)) {
		$actions{'enable'} = \&systemd::enable_unit;
		$actions{'disable'} = \&systemd::disable_unit;
		}
	push(@timers, { 'name' => $name, 'enabled' => $file eq 'enabled',
			'actions' => \%actions }) if (%actions);
	}
return @timers;
}

# can_view_acme_logs(&access, webmin-ssl, restricted)
# Client logs can include requests from every module and outside Webmin.
sub can_view_acme_logs
{
my ($access, $webmin, $restricted) = @_;
return $access->{'logs'} && $webmin && !$restricted;
}

# accessible_acme_logs()
# Apply the same access checks before viewing or searching client logs.
sub accessible_acme_logs
{
my %access = &acme_access();
my $restricted;
&list_acme_renewal_modules(\$restricted);
&error($text{'err_denied'}) unless (
	&can_view_acme_logs(\%access, &acme_webmin_ssl_access(), $restricted));
return &list_acme_logs();
}

# acme_header_link()
# Link certificate editors directly to the shared ACME module.
sub acme_header_link
{
return '' unless (&foreign_available("acme"));
my %access = &acme_access();
if (!$access{'view'} && !$access{'requests'} && !&acme_sections(\%access) &&
    !&acme_certbot_timers(\%access)) {
	return '' unless ($access{'logs'} && &acme_webmin_ssl_access());
	my $restricted;
	&list_acme_renewal_modules(\$restricted);
	return '' if ($restricted);
	}
my $title = $text{'index_title'};
return &ui_tag('a', &ui_icon('cog', { 'aria-hidden' => 'true' }).
	&ui_tag('span', $title, { 'class' => 'sr-only' }), {
	'href' => '../acme/', 'title' => $title, 'aria-label' => $title,
	'class' => 'btn btn-link text-lighter text-decoration-none',
	'data-toggle' => 'tooltip', 'data-container' => 'body' });
}

# list_acme_renewal_modules([&restricted])
# Modules opt in through acme_renewals.pl. For restricted users,
# acme_renewal_info() returns undef, which also hides the shared client logs.
# Otherwise it returns a hash reference. The optional source identifies
# requests in the history and desc explains the renewal schedule.
#
# list_acme_renewals() returns one hash reference per visible certificate.
# Include domain, issuer, the managed and disabled flags, the renewal window
# in seconds (window) and timestamps for expires, success and failure.
# Optional fields include a module-relative link, an array reference of
# hostnames and IP addresses (names), the installed public key algorithm
# (algo) and its size in bits (size). Set renewal_email to always, failure
# or never and email_master if the master administrator receives a copy.
sub list_acme_renewal_modules
{
my ($restricted) = @_;
my @rv;
foreach my $m (&get_all_module_infos()) {
	my $mod = $m->{'dir'};
	my $mdir = &module_root_directory($mod);
	next if ($m->{'cloneof'} || !-r "$mdir/acme_renewals.pl" ||
		 !&check_os_support($m));
	my $info;
	if (&foreign_available($mod)) {
		local $main::error_must_die = 1;
		$info = eval {
			&foreign_require($mod, "acme_renewals.pl");
			&foreign_defined($mod, "acme_renewal_info") &&
			&foreign_defined($mod, "list_acme_renewals") &&
			&foreign_call($mod, "acme_renewal_info");
			};
		}
	if (ref($info) ne 'HASH') {
		# The native Certbot log can include names from every module.
		$$restricted = 1 if ($restricted);
		next;
		}
	push(@rv, { %$info, 'dir' => $mod,
		    'name' => $m->{'shortdesc'} || $m->{'desc'} });
	}
return sort { $a->{'dir'} cmp $b->{'dir'} } @rv;
}

# acme_edit_section(&access)
# Check the same permissions and sections on display and save.
sub acme_edit_section
{
our %in;
my ($access) = @_;
my $section = $in{'section'} // '';
&error($text{'err_denied'}) unless (&acme_section_fields($section, $access));
return $section;
}

# acme_webmin_ssl_access()
# Match the allowed and excluded Webmin Configuration categories.
sub acme_webmin_ssl_access
{
return 0 unless (&foreign_available("webmin"));
my %acl = &get_module_acl(undef, "webmin");
my @allow = split(/\s+/, $acl{'allow'} || '');
return 0 if (@allow && !grep { $_ eq 'ssl' } @allow);
return !grep { $_ eq 'ssl' } split(/\s+/, $acl{'disallow'} || '');
}

# acme_service_certificate(&miniserv, [requested-names])
# Only show installed certificate details for the corresponding request.
sub acme_service_certificate
{
my ($server, $names) = @_;
my $file = $server->{'certfile'} || $server->{'keyfile'};
return {} unless ($file && -r $file);
my $info = &webmin::cert_info($file);
if ($names) {
	my %names = map { lc($_) => 1 } split(/\s+/, $names);
	return {} unless (grep { $names{lc($_)} }
		($info->{'cn'} || '', @{$info->{'alt'} || []}));
	}
my $expiry = $info->{'notafter'} // '';
if ($expiry =~ /^(\w+)\s+(\d+)\s+(\d+):(\d+):(\d+)\s+(\d+) GMT$/) {
	require Time::Local;
	$info->{'expires'} = eval {
		Time::Local::timegm($5, $4, $3, $2, &month_to_number($1), $6)
		};
	}
return $info;
}

# acme_webmin_schedule(&miniserv)
# Webmin schedules elapsed intervals from the start tracked by MiniServ.
sub acme_webmin_schedule
{
my ($server) = @_;
my $job = &webmin::find_letsencrypt_cron_job();
return ('manual') if (!$job);
return ('disabled') if ($job->{'disabled'});
my $interval = $job->{'interval'};
return ('active', $text{'schedule_cron'}) if (!$interval);
my $file = $server->{'webmincron_last'};
if (!$file && ($server->{'logfile'} // '') =~ m{^(.*)/[^/]+$}) {
	$file = "$1/miniserv.lastcrons";
	}
my %last;
&read_file($file, \%last) if ($file);
my $start = $last{$job->{'id'}};
my $next = $start ? $start + $interval : undef;
my $period = $interval == 86400 ? $text{'schedule_daily'} :
	     $interval % 86400 == 0 ?
	&text('schedule_days', $interval / 86400) :
	&text('schedule_seconds', $interval);
return ('active', $period, $next);
}

1;
