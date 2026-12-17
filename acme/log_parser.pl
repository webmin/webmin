use strict;
use warnings;
do 'acme-lib.pl';
our %text;

# Describe changes without including any account details.
sub parse_webmin_log
{
my ($user, $script, $action, $type, $object) = @_;
return &text('log_'.$action, &html_escape($object)) if ($action =~ /^timer_/);
return $action eq 'settings' ? $text{'log_settings'} : undef;
}

1;
