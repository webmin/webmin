use strict;
use warnings;
do 'acme-lib.pl';

our %text;

# acl_security_form(&options)
# Separate activity, configuration and commands that run as root.
sub acl_security_form
{
my ($o) = @_;
&acme_acl_defaults($o);
# Webmin Users only adds this row automatically for modules with config.info.
my %acl_text = &load_language("acl");
print &ui_table_row($acl_text{'acl_config'},
	&ui_yesno_radio("noconfig", $o->{'noconfig'} ? 1 : 0, 0, 1), 3);
print &ui_table_hr();
foreach my $key (qw(view requests logs), &acme_edit_permissions()) {
	print &ui_table_hr() if ($key eq 'edit_dns_wait' || $key eq 'edit_client');
	print &ui_table_row($text{'acl_'.$key}, &ui_yesno_radio($key, $o->{$key}), 3);
	}
}

# acl_security_save(&options, &input)
# Store explicit grants so a missing choice never inherits edit access.
sub acl_security_save
{
my ($o, $input) = @_;
$o->{'edit'} = 0;
foreach my $key (qw(view requests logs), &acme_edit_permissions()) {
	$o->{$key} = ($input->{$key} // '') eq '1' ? 1 : 0;
	}
}

1;
