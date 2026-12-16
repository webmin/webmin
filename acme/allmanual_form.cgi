#!/usr/local/bin/perl
# View ACME client logs using the theme's read-only manual editor.

use strict;
use warnings;
require './acme-lib.pl';
our (%in, %text);

&ReadParse();
my %access = &acme_access();
my $restricted;
&list_acme_renewal_modules(\$restricted);
&error($text{'err_denied'}) unless (
	&can_view_acme_logs(\%access, &acme_webmin_ssl_access(), $restricted));

my @files = &list_acme_logs();
if (($ENV{'REQUEST_METHOD'} // '') eq 'POST' && defined($in{'log_search'})) {
	# Only search logs discovered here, regardless of submitted filenames.
	&print_json(&search_acme_logs($in{'log_search'}, @files));
	exit;
	}
my $file = $in{'file'} // $files[0];
&error($text{'err_log_file'}) if (defined($file) && !grep { $_ eq $file } @files);

&ui_print_header(undef, $text{'logs_title'}, "");
if (@files) {
	print &ui_form_start("allmanual_form.cgi", "get");
	print &ui_tag('label', $text{'logs_file'},
		{ 'for' => 'file', 'style' => 'font-weight: normal; margin-right: 4px;' }), "\n";
	print &ui_select("file", $file, \@files), "\n";
	print &ui_submit($text{'logs_view'});
	print &ui_form_end();

	# Keep log contents outside the file selection form.
	my ($data, $short) = &acme_log_view($file);
	if (defined($data)) {
		print &ui_note($text{'logs_tail'}) if ($short);
		print &ui_table_start(undef, undef, 2);
		print &ui_table_row(undef, &ui_textarea("data", $data, 24, 100, "off", 0,
			'readonly spellcheck="false" style="width:100%" data-log-search="'.
			&quote_escape($text{'logs_search'}).'"'), 2);
		print &ui_table_end();
		}
	else {
		print &ui_alert($text{'err_log_read'}, 'warning');
		}
	}
else {
	print &ui_tag('p', &text('logs_none', &html_escape(&acme_log_directory())));
	}
&ui_print_footer("index.cgi", $text{'index_title'});
