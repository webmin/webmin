#!/usr/local/bin/perl
# kill_proc_list.cgi
# Send a signal to a list of process

require './proc-lib.pl';
&ReadParse();
&switch_acl_uid();
foreach $s ('KILL', 'TERM', 'HUP', 'STOP', 'CONT') {
	$in{'signal'} = $s if ($in{$s});
	}

my @pids = grep { /\A[1-9][0-9]*\z/ } split(' ', $in{'pidlist'} // '');
@pids || &error($text{'search_none'});
&ui_print_unbuffered_header(undef, $text{'proc_kill'}, "");

# Some systems can look up only one PID at a time. For a batch, take one
# snapshot and match each selected PID to its own process record.
my %process = map { $_->{'pid'} => $_ }
		  &list_processes(@pids == 1 ? @pids : ());
my @sent;
my %log = ( signal => $in{'signal'} );
foreach my $pid (@pids) {
	my $p = delete $process{$pid} or next;
	print "$text{'pid'} <tt>".&html_escape($pid)."</tt> ... \n";
	if (&can_edit_process($p->{'user'})) {
		if (&kill_logged($in{'signal'}, $p->{'pid'})) {
			$log{'args'.@sent} = $p->{'args'};
			push(@sent, $pid);
			print "SIG".&html_escape($in{'signal'})." $text{'kill_sent'}<br>\n";
			}
		else {
			print "$!<br>\n";
			}
		}
	else {
		print "$text{'kill_ecannot'}<br>\n";
		}
	}
if (@sent) {
	$log{'pidlist'} = join(" ", @sent);
	&webmin_log("kill", undef, undef, \%log);
	}
print "<p>\n";
&ui_print_footer("index_search.cgi?".&html_escape($in{'args'}),
		 $text{'search_return'});

