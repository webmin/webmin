use strict;
use warnings;
use Fcntl qw(:DEFAULT :flock);

our ($module_var_directory, %config, %text);
my %sections = (
	client => [ qw(dns_wait cmd) ],
	provider => [ qw(directory_url eab_kid eab_hmac) ],
	keys => [ qw(algo reuse) ],
	hooks => [ qw(before after) ],
	history => [ qw(history_limit events_limit log_dir) ],
	);
my %history_defaults = (history_limit => 20, events_limit => 20);
my $default_log_dir = '/var/log/letsencrypt';

# acme_sections([&access])
# Only offer a section if at least one of its settings can be changed.
sub acme_sections
{
my ($access) = @_;
return grep { &acme_section_fields($_, $access) } qw(client provider keys hooks history);
}

# acme_section_fields(section, [&access])
# The DNS delay and log directory have separate permissions from the other
# settings on their forms. Use the same field list for display and save.
sub acme_section_fields
{
my ($section, $access) = @_;
return grep {
	my $key = $_ eq 'dns_wait' || $_ eq 'log_dir' ? $_ : $section;
	!$access || $access->{'edit_'.$key};
	} @{$sections{$section} || []};
}

# valid_acme_history_limit(value)
# Check the range shared by request retention and the Certbot event list.
sub valid_acme_history_limit
{
my ($value) = @_;
return defined($value) && $value =~ /\A[0-9]+\z/ && $value >= 1 && $value <= 1000;
}

# acme_history_limit(name, [&saved])
# Use the default for this limit if the saved value is missing or invalid.
sub acme_history_limit
{
my ($name, $saved) = @_;
my $limit = ($saved || \%config)->{'letsencrypt_'.$name};
return &valid_acme_history_limit($limit) ? int($limit) : $history_defaults{$name};
}

# acme_defaults(&legacy, &saved)
# Empty strings and zeroes override inherited settings, including the DNS delay.
sub acme_defaults
{
my ($old, $saved) = @_;
my %defaults = (dns_wait => 10, algo => 'rsa', reuse => 1, log_dir => $default_log_dir);
my %rv;
foreach my $name (map { @$_ } values %sections) {
	my $key = 'letsencrypt_'.$name;
	$rv{$name} = exists($history_defaults{$name}) ? &acme_history_limit($name, $saved) :
		$saved->{$key} // $old->{$key} // $defaults{$name} // '';
	}
return \%rv;
}

# acme_settings_changes(&in, &current, [&access])
# Validate the submitted section and return only fields the user can edit.
sub acme_settings_changes
{
my ($in, $current, $access) = @_;
my $section = $in->{'section'} // '';
my @fields = &acme_section_fields($section, $access);
return (undef, $text{'err_denied'}) unless (@fields);
my %new;
foreach my $name (@fields) {
	my $value = $in->{$name} // '';
	return (undef, &text('err_field', $text{'field_'.$name}))
		if ($value =~ /[\0\r\n]/ || !defined($in->{$name}));
	$value =~ s/^\s+|\s+$//g unless ($section eq 'hooks');
	$new{$name} = $value;
	}
if ($section eq 'client') {
	if (exists($new{'cmd'})) {
		my $cmd = $new{'cmd'};
		return (undef, $text{'err_cmd'}) if (length($cmd) &&
			($cmd !~ m{^/[\w./+-]+$} || !-f $cmd || !-x $cmd));
		return (undef, $text{'err_native'}) if (length($current->{'eab_hmac'}) &&
			!&get_acme_client($cmd));
		}
	return (undef, $text{'err_wait'}) if (exists($new{'dns_wait'}) &&
		($new{'dns_wait'} !~ /^\d+$/ || $new{'dns_wait'} > 86400));
	}
elsif ($section eq 'history') {
	foreach my $name (qw(history_limit events_limit)) {
		next unless (exists($new{$name}));
		return (undef, $text{'err_'.$name}) unless (&valid_acme_history_limit($new{$name}));
		$new{$name} = int($new{$name});
		}
	if (exists($new{'log_dir'})) {
		$new{'log_dir'} = $default_log_dir if ($new{'log_dir'} eq '');
		my $dir = $new{'log_dir'};
		return (undef, $text{'err_log_dir'}) if ($dir ne $default_log_dir &&
			($dir !~ m{^/} || $dir =~ m{/\.\.(?:/|$)|[[:cntrl:]]} ||
			 !-d $dir || !-r _ || !-x _));
		}
	}
elsif ($section eq 'keys') {
	return (undef, $text{'err_algo'}) unless ($new{'algo'} =~ /^(rsa|ecdsa)$/);
	return (undef, $text{'err_reuse'}) unless ($new{'reuse'} =~ /^[01]$/);
	}
elsif ($section eq 'provider') {
	my $url = $new{'directory_url'};
	if (length($url)) {
		my ($host, $port, undef, $ssl) = &parse_http_url($url);
		return (undef, $text{'err_url'}) unless ($host && $ssl < 2 &&
			$port > 0 && $port <= 65535 && $url !~ m{^https?://[^/]*@|\s});
		}
	# Never send a stored secret to the browser or reuse it for another account.
	if ($in->{'clear_eab'}) {
		$new{'eab_kid'} = $new{'eab_hmac'} = '';
		}
	elsif (!length($new{'eab_hmac'}) && length($current->{'eab_hmac'})) {
		return (undef, $text{'err_replace'}) if ($url ne $current->{'directory_url'} ||
			$new{'eab_kid'} ne $current->{'eab_kid'});
		$new{'eab_hmac'} = $current->{'eab_hmac'};
		}
	if (length($new{'eab_kid'}) || length($new{'eab_hmac'})) {
		return (undef, $text{'err_pair'}) unless ($url && length($new{'eab_kid'}) &&
			length($new{'eab_hmac'}));
		return (undef, $text{'err_native'}) unless (&get_acme_client($current->{'cmd'}));
		}
	}
my %changes = map { ('letsencrypt_'.$_, $new{$_}) } keys %new;
return (\%changes, undef);
}

# acme_failure_reason(message)
# Store only known outcomes. Client and hook output can include account
# credentials, command arguments, certificate data and validation tokens.
sub acme_failure_reason
{
my ($msg) = @_;
$msg //= '';
return 'webroot' if ($msg =~ /webroot .*does not exist|no webroot saved/i);
return 'names' if ($msg =~ /no domains saved/i);
# A website request can fail at address lookup before any TXT challenge.
return 'txt' if ($msg =~ /no TXT record|incorrect TXT|looking up TXT|_acme-challenge/i);
return 'dns' if ($msg =~ /NXDOMAIN|DNS problem/i);
return 'rate' if ($msg =~ /rate.?limit|too many (?:requests|certificates|failed)/i);
return 'port' if ($msg =~ /port 80|address already in use/i);
return 'timeout' if ($msg =~ /timed? ?out|timeout/i);
return 'wildcard' if ($msg =~ /wildcard/i);
return 'hook' if ($msg =~ /pre-request command|hook.*fail/i);
return 'zone' if ($msg =~ /DNS zone/i);
return 'auth' if ($msg =~ /unauthorized|failed to authenticate|invalid response/i);
return 'client' if ($msg =~ /certbot .*required|requires? .*certbot|certbot .*installed/i);
return 'failed';
}

# record_acme_request(names, mode, staging, directory, source, &result, started)
# A failure to record an attempt must not change the result of the request.
sub record_acme_request
{
my ($names, $mode, $staging, $server, $source, $result, $started) = @_;
my $now = time();
my @names = ref($names) ? @$names : ($names);
@names = grep { defined($_) && /\A[a-z0-9.*:_-]+\z/i } @names;
$source = 'webmin' unless (($source // '') =~ /\A[a-z0-9][a-z0-9_-]*\z/);
$mode = 'web' unless (($mode // '') =~ /^(dns|certbot)$/);
my $provider = $server ? 'custom' : $staging ? 'staging' : 'production';
my $reason = $result->[0] ? 'ok' : &acme_failure_reason($result->[1]);
my $line = join("\t", $now, $source, $mode, $provider, $reason,
		$now - $started, substr(join(', ', @names), 0, 2048))."\n";
my $file = "$module_var_directory/requests";
sysopen(my $fh, $file, O_RDWR|O_CREAT, 0600) or return;
flock($fh, LOCK_EX) or return;
my $limit = &acme_history_limit('history_limit');
my @old;
while (@old < $limit - 1 && defined(my $row = <$fh>)) {
	push(@old, $row);
	}
seek($fh, 0, 0) or return;
print $fh $line, @old or return;
truncate($fh, tell($fh));
close($fh);
}

# list_acme_requests()
# Read the newest complete entries up to the configured limit.
sub list_acme_requests
{
local *REQUESTS;
&open_readfile(\*REQUESTS, "$module_var_directory/requests") or return ();
flock(REQUESTS, LOCK_SH) or return ();
my $limit = &acme_history_limit('history_limit');
my @rv;
while (@rv < $limit && defined(my $line = <REQUESTS>)) {
	chomp($line);
	my @row = split(/\t/, $line, -1);
	next unless (@row == 7 && $row[0] =~ /^\d+$/ && $row[5] =~ /^\d+$/);
	push(@rv, \@row);
	}
close(REQUESTS);
return @rv;
}

# Recognize the current client logs and numbered or dated rotations.
my $log_name = qr/\A(?:letsencrypt|certbot|acme(?:\.sh)?)\.log(?:[.-]\d+(?:-\d+)*)?(?:\.gz)?\z/;

# acme_log_directory()
# Use the same log directory for the timeline and the file viewer.
sub acme_log_directory
{
return $config{'letsencrypt_log_dir'} || $default_log_dir;
}

# list_acme_logs()
# List readable client logs and rotations, newest first.
sub list_acme_logs
{
my $dir = &acme_log_directory();
opendir(my $dh, $dir) or return ();
my %modified;
while (defined(my $name = readdir($dh))) {
	next unless ($name =~ $log_name);
	my @info = lstat("$dir/$name");
	next unless (@info && -f _ && -r _);
	$modified{$name} = $info[9];
	}
closedir($dh);
return sort { $modified{$b} <=> $modified{$a} || $a cmp $b } keys %modified;
}

# read_acme_log(name, limit)
# Keep only the requested number of bytes from the end of the log.
# Skip files replaced during rotation.
sub read_acme_log
{
my ($name, $limit) = @_;
return unless ($name =~ $log_name);
my $file = &acme_log_directory()."/$name";
my @before = lstat($file);
return unless (@before && -f _);
local *ACMELOG;
my $data = '';
my $size = 0;
if ($name =~ /\.gz$/) {
	&open_execute_command(\*ACMELOG, "gunzip -c ".quotemeta($file), 1, 1) or return;
	while (1) {
		defined(my $n = read(ACMELOG, my $chunk, 65536)) or return;
		last unless ($n);
		# Bound decompression work as well as the size of the page.
		return if (($size += $n) > 32*1024*1024);
		$data .= $chunk;
		substr($data, 0, -$limit, '') if (length($data) > $limit);
		}
	close(ACMELOG) or return;
	# gunzip opens the log by name, so check for rotation again.
	my @after = lstat($file);
	return unless (@after && $before[0] == $after[0] && $before[1] == $after[1]);
	}
else {
	&open_readfile(\*ACMELOG, $file) or return;
	my @opened = stat(ACMELOG);
	return unless (@opened && -f _ && $before[0] == $opened[0] && $before[1] == $opened[1]);
	$size = $opened[7];
	return if ($size > $limit && !seek(ACMELOG, -$limit, 2));
	defined(read(ACMELOG, $data, $limit)) or return;
	}
return ($data, $size > $limit);
}

# acme_log_text(data)
# Hide private keys, client arguments and common authentication fields.
sub acme_log_text
{
my ($data) = @_;
my $mask = $text{'logs_hidden'};
$data =~ s/-----BEGIN [^\n-]*PRIVATE KEY-----.*?(?:-----END [^\n-]*PRIVATE KEY-----|\z)/$mask/gs;
$data =~ s/\A.*?-----END [^\n-]*PRIVATE KEY-----/$mask/s;
$data =~ s/^.*(?:\bArguments:|--eab-hmac-key|\b(?:authorization|password|token|secret|api[_-]?key|eab[_-]?hmac[_-]?key)["']?\s*[:=]).*$/$mask/gmi;
return $data;
}

# acme_log_view(name)
# Search and display the same lines, including any redactions.
sub acme_log_view
{
my ($name) = @_;
my ($data, $short) = &read_acme_log($name, 1024*1024);
return unless (defined($data));
$data =~ s/\r\n?/\n/g;
return (&acme_log_text($data), $short);
}

# search_acme_logs(query, files...)
# Return matching lines in the manual editor's search result format.
sub search_acme_logs
{
my ($query, @files) = @_;
my (@matches, @notes);
my $result = { 'matches' => \@matches };
$query =~ s/^\s+|\s+$//g;
return $result unless (length($query));
my ($skipped, $truncated);
my $limit = 200;
FILE: foreach my $name (@files) {
	my ($data, $short) = &acme_log_view($name);
	if (!defined($data)) {
		$skipped++;
		next;
		}
	$truncated ||= $short;
	my @lines = split(/\n/, $data);
	for (my $i = $#lines; $i >= 0; $i--) {
		next unless ($lines[$i] =~ /\Q$query\E/i);
		if (@matches == $limit) {
			push(@notes, &text('logs_more', $limit));
			last FILE;
			}
		# Include the match even when a diagnostic line is very long.
		my $start = $-[0] > 48 ? $-[0] - 48 : 0;
		my $snippet = substr($lines[$i], $start, length($query) + 120);
		push(@matches, [ $name, [ &html_escape($snippet), $i + 1 ] ]);
		}
	}
push(@notes, $text{'logs_partial'}) if ($truncated);
push(@notes, $text{'logs_skipped'}) if ($skipped);
$result->{'notice'} = join(' ', @notes) if (@notes);
return $result;
}

# acme_certbot_events(log-tail, limit)
# Only report recognised notification types and the first certificate name.
# Never display arbitrary debug lines, command arguments or response bodies.
sub acme_certbot_events
{
my ($data, $limit) = @_;
my @events;
while ($data =~ /^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)(?:,\d+)?:\w+:certbot\.[\w.]+:(?:Notifying user:[ \t]*)?(?:\r?\n)?([^\r\n]+)/mg) {
	my ($when, $message) = ($1, $2);
	my ($event, $name, $state);
	if ($message =~ /^(Requesting a certificate|Renewing an existing certificate) for ([\w.*:-]+)/) {
		$name = $2;
		$event = $1 eq 'Renewing an existing certificate' ? 'renew' : 'request';
		$state = 'info';
		}
	elsif ($message =~ /^Successfully received certificate\./) {
		$event = 'issued';
		$state = 'success';
		}
	elsif ($message =~ /^(Some challenges have failed|Certbot failed to authenticate)/) {
		$event = 'failed';
		$state = 'danger';
		}
	elsif ($message =~ /^Certificate not yet due for renewal/) {
		$event = 'early';
		$state = 'neutral';
		}
	else {
		next;
		}
	unshift(@events, { 'when' => $when, 'state' => $state,
		'text' => $text{'event_'.$event}.($name ? " ".$name : "") });
	pop(@events) if (@events > $limit);
	}
return @events;
}

1;
