#!/usr/bin/perl
# Check that the chooser pages can run in a frame of the page that opened
# them, where "top" is that page's window and not the chooser's own.
use strict;
use warnings;
use Test::More;
use FindBin;
use Cwd qw(abs_path);

my $root = abs_path("$FindBin::Bin/..");
require "$root/web-lib-funcs.pl";

# The helper names the chooser's own window, the fields and a way to close
my $js = main::chooser_window_javascript();
foreach my $name ('chooser_top', 'chooser_opener', 'chooser_close',
		  'chooserOpener', 'chooserClose') {
	like($js, qr/\b\Q$name\E\b/, "helper defines or reads $name");
	}

foreach my $script ('chooser.cgi', 'user_chooser.cgi', 'group_chooser.cgi',
		    'module_chooser.cgi', 'date_chooser.cgi',
		    'useradmin/my_group_chooser.cgi') {
	open(my $fh, '<', "$root/$script") or die "$script: $!";
	my $src = do { local $/; <$fh> };
	close($fh);
	like($src, qr/&chooser_window_javascript\(\)/, "$script prints the helper");
	my @top = $src =~ /(?<![\w.])(top\.\w+)/g;
	is_deeply(\@top, [ ], "$script does not reach for the top window");
	my @bare = $src =~ /(?<![\w.])(opener\.\w+|close\(\))/g;
	is_deeply(\@bare, [ ], "$script leaves opening and closing to the helper");
	}

done_testing();
