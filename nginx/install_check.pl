# install_check.pl

do 'nginx-lib.pl';

# is_installed(mode)
# A readable configuration is needed to manage an installed Nginx server.
sub is_installed
{
return 0 if (!&has_command($config{'nginx_cmd'}));
return $_[0] && -r $config{'nginx_config'} ? 2 : 1;
}
