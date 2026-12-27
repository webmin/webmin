# log_parser.pl
# Functions for parsing this module's logs

do 'bsdfdisk-lib.pl';

# parse_webmin_log(user, script, action, type, object, &params)
# Converts logged information from this module into human-readable form
sub parse_webmin_log
{
my ($user, $script, $action, $type, $object, $p) = @_;
my $key = 'log_'.$action.'_'.$type;
$key =~ tr/-/_/;
$key = 'action_'.$action.'_'.$type if $action =~ /^(create|delete|modify)$/;
$key = 'action_create_fs' if $action eq 'newfs';
$key = 'action_check_fs' if $action eq 'fsck';
return &text($key, "<tt>".&html_escape($object)."</tt>") if exists $text{$key};
return undef;
}

