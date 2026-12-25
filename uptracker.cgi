#!/usr/local/bin/perl
# Output Javascript in a loop to track an upload

BEGIN { push(@INC, "."); };
use WebminCore;

&init_config();
&ReadParse();
$id = $in{'id'};
$id || &error($text{'uptracker_eid'});
$id =~ /^[a-z0-9_]+$/i || &error($text{'uptracker_eid2'});

# Find the location of the user's upload progress file
if ($in{'uid'}) {
	$in{'uid'} =~ /^\d+$/ && (@uinfo = getpwuid($in{'uid'})) ||
		&error($text{'uptracker_euid'});
	$upfile = "$uinfo[7]/.tmp/upload.$id";
	}
else {
	$upfile = "$ENV{'WEBMIN_VAR'}/uploads/upload.$id";
	}

&popup_header($text{'uptracker_title'}, undef,
	      "onunload='if (!window.doneupload) { opener.stop() }'");
$| = 1;

# Output text boxes that get updated with filenames and progress
$ff = "style='font-family: courier,monospace'";
print "<form>\n";
print "<center><table>\n";
print "<tr> <td><b>$text{'uptracker_file'}</b></td>\n";
print "<td>",&ui_textbox("file", undef, 50, 1, undef, $ff),"</td> </tr>\n";
print "<tr> <td><b>$text{'uptracker_size'}</b></td>\n";
print "<td>",&ui_textbox("size", undef, 50, 1, undef, $ff),"</td> </tr>\n";
print "<tr> <td><b>$text{'uptracker_pc'}</b></td>\n";
print "<td>",&ui_textbox("pc", undef, 50, 1, undef, $ff),"</td> </tr>\n";
print "</table></center>\n";
print "</form>\n";

# Read the tracker file in a loop until done, or until 1 minute has passed
# with no progress
print "<script>\n";
print "window.doneupload = 1;\n";
print "</script>\n";
$start = time();
while(1) {
	sleep(1);
	$now = time();
	$lines = &as_upload_user(\&read_upload_file);
	if (!$lines) {
		# Doesn't exist yet
		if ($now - $start > 60) {
			# Give up after 60 seconds
			print "<script>\n";
			print "document.forms[0].pc.value = \"Not started\";\n";
			print "</script>\n";
			last;
			}
		next;
		}
	($size, $totalsize, $filename) = @$lines;
	if ($size == -1) {
		# Come to the end OK .. set percent bar to 100
		print "<script>\n";
		print "document.forms[0].pc.value = \"".("X" x 50)."\";\n";
		print "window.doneupload = 1;\n";
		print "</script>\n";
		last;
		}

	# Check if there has been no activity for 60 seconds
	if ($size == $last_size) {
		if ($last_time && $last_time < $now-60) {
			# Too slow! Give up
			print "<script>\n";
			print "document.forms[0].pc.value = \"Timeout\";\n";
			print "</script>\n";
			last;
			}
		}
	else {
		$last_size = $size;
		$last_time = $now;
		}

	$pc = $totalsize ? int(100 * $size / $totalsize) / 2 : 100;
	next if (defined($lastpc) && $pc == $lastpc);
	print "<script>\n";
	print "document.forms[0].file.value = \"".
		&quote_javascript($filename)."\";\n";
	print "document.forms[0].size.value = \"".
		&quote_javascript(&text('uptracker_of',
				&nice_size($size),
				&nice_size($totalsize)))."\";\n";
	print "document.forms[0].pc.value = \"".("|" x $pc)."\";\n";
	print "</script>\n";
	
	$lastpc = $pc;
	last if ($size >= $totalsize);
	}

# All done, so close the window and remove the file
print "<script>\n";
print "window.close();\n";
print "</script>\n";
&as_upload_user(sub { unlink($upfile) });

&popup_footer();

# as_upload_user(&code)
# Runs code that reads or removes the progress file. A file in a user's home
# is handled as that user and not as root, because the user controls that
# directory and could put a link there that leads to any other file.
sub as_upload_user
{
my ($code) = @_;
return @uinfo && !$> ? &eval_as_unix_user($uinfo[0], $code) : &$code();
}

# read_upload_file()
# Returns an array ref of the lines in the progress file, or undef if it does
# not exist yet. Only the start of a regular file is read, as the size, total
# and filename are short, and a linked device or huge file would never end.
sub read_upload_file
{
-f $upfile && open(UPFILE, "<", $upfile) || return undef;
my $buf;
read(UPFILE, $buf, 65536);
close(UPFILE);
return [ split(/\r?\n/, $buf) ];
}

