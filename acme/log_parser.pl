use strict;
use warnings;
do 'acme-lib.pl';
our %text;

# Describe settings changes without including any account details.
sub parse_webmin_log
{
my ($user, $script, $action) = @_;
return $action eq 'settings' ? $text{'log_settings'} : undef;
}

1;
