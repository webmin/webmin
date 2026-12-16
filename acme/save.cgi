#!/usr/local/bin/perl
# Save one group of ACME settings.

use strict;
use warnings;
use Fcntl qw(:flock);
require './acme-lib.pl';
our (%in, %text, $module_config_file, $module_var_directory);

&ReadParse();
&error_setup($text{'save_error'});
&error($text{'err_denied'}) unless (($ENV{'REQUEST_METHOD'} // '') eq 'POST');
my %access = &acme_access();
&acme_edit_section(\%access);
my %legacy = &foreign_config("webmin");

# Lock a separate file during the read and write because save_module_config
# replaces the configuration file.
open(my $lock, '>>', "$module_var_directory/settings.lock") or &error($text{'err_lock'});
flock($lock, LOCK_EX) or &error($text{'err_lock'});
my %saved;
if (-e $module_config_file && !&read_file($module_config_file, \%saved)) {
	&error($text{'err_read'});
	}
my $current = &get_acme_settings(\%legacy, \%saved);
my ($changes, $err) = &acme_settings_changes(\%in, $current, \%access);
&error($err) if ($err);
# The configuration may contain an External Account Binding secret.
{
	my $mask = umask(0077);
	&save_module_config({ %saved, %$changes });
	umask($mask);
	&set_ownership_permissions(undef, undef, 0600, $module_config_file);
}
close($lock);
&webmin_log("settings");
&redirect("index.cgi?saved=1");
