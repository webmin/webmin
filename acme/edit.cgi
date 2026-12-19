#!/usr/local/bin/perl
# Edit one group of ACME settings.

use strict;
use warnings;
require './acme-lib.pl';
our %text;

&ReadParse();
my %access = &acme_access();
my $section = &acme_edit_section(\%access);
my %allowed = map { $_ => 1 } &acme_section_fields($section, \%access);
my %legacy = &foreign_config("webmin");
my $settings = &get_acme_settings(\%legacy);

&ui_print_header(undef, $text{'section_'.$section}, "");
print &ui_div($text{'desc_'.$section}) if ($text{'desc_'.$section});
print &ui_form_start("save.cgi", "post");
print &ui_hidden("section", $section);
print &ui_table_start(undef, "width=100%", 2);
if ($section eq 'client') {
	&setting("dns_wait", &ui_textbox("dns_wait", $settings->{'dns_wait'}, 6));
	my $auto = &get_acme_client("") || $text{'automatic'};
	&setting("cmd", &ui_textbox("cmd", $settings->{'cmd'}, 40, 0, undef,
		'placeholder="'.&quote_escape($auto).'"'));
	}
elsif ($section eq 'provider') {
	&setting("directory_url", &ui_textbox("directory_url",
		$settings->{'directory_url'}, 48, 0, undef,
		'placeholder="https://acme-v02.api.letsencrypt.org/directory"'));
	print &ui_table_hr();
	&setting("eab_kid");
	my $hmac = &ui_password("eab_hmac", "", 36, 0, undef, 'autocomplete="new-password"');
	my $bound = length($settings->{'eab_hmac'});
	if ($bound) {
		$hmac .= &ui_br().&ui_checkbox("clear_eab", 1, $text{'clear_eab'}, 0);
		}
	&setting("eab_hmac", $hmac, $bound ? $text{'keep_eab'} : $text{'help_eab_hmac'});
	}
elsif ($section eq 'keys') {
	&setting("algo", &ui_select("algo", $settings->{'algo'},
		[ [ "rsa", "RSA" ], [ "ecdsa", "ECDSA" ] ]));
	&setting("reuse", &ui_yesno_radio("reuse", $settings->{'reuse'}));
	}
elsif ($section eq 'hooks') {
	&setting("before");
	&setting("after");
	}
elsif ($section eq 'history') {
	foreach my $name (qw(history_limit events_limit)) {
		&setting($name, &ui_textbox($name, $settings->{$name}, 6));
		}
	&setting("log_dir", &ui_textbox("log_dir", $settings->{'log_dir'}, 48).
		" ".&file_chooser_button("log_dir", 1));
	}
print &ui_table_end();
print &ui_form_end([ [ undef, $text{'save'} ] ]);
&ui_print_footer("index.cgi", $text{'index_title'});

# setting(name, [control], [help])
# Show only controls the user can save in this section.
sub setting
{
my ($name, $control, $help) = @_;
return unless ($allowed{$name});
$control //= &ui_textbox($name, $settings->{$name}, 48);
my $label = $text{'field_'.$name};
$label = &ui_tag("label", $label, { 'for' => $name }) unless ($name eq 'reuse');
$help //= $text{'help_'.$name};
my $note = $help ? &ui_div(&ui_note($help, 0)) : "";
print &ui_table_row($label, $control.$note);
}
