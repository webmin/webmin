#!/usr/bin/perl
# Links and images in emails must not let the sender act as the reader.
use strict;
use warnings;
no warnings qw(once redefine uninitialized);
use Test::More;
use FindBin;

# The image endpoint ends the request with exit
BEGIN { *CORE::GLOBAL::exit = sub { die "exit\n" }; }

my $root = "$FindBin::Bin/..";
require "$root/web-lib-funcs.pl";
require "$root/mailboxes/boxes-lib.pl";
require "$root/mailboxes/xhr-lib.pl";

# link_tags(text, separate)
# Return the opening tag of each link made from the text
sub link_tags
{
return main::link_urls_and_escape(@_) =~ /(<a [^>]*>)/g;
}

subtest 'web links open in a new window without a referrer' => sub {
	my @urls = ('https://webmin.example.test:10000/proc/kill.cgi?pid=1',
		    'http://example.test/', 'ftp://example.test/file');
	foreach my $separate (0, 1) {
		my @tags = link_tags("See @urls now", $separate);
		is(scalar(@tags), 3, 'every link on a line is found');
		foreach my $i (0..2) {
			like($tags[$i], qr/ href='\Q$urls[$i]\E'/, 'address is unchanged');
			like($tags[$i], qr/ target=_blank\b/, "$urls[$i] opens in a new window");
			like($tags[$i], qr/ rel=noreferrer\b/, "$urls[$i] sends no referrer");
			}
		}
	};

subtest 'email addresses still follow the window setting' => sub {
	unlike((link_tags('mailto:reader@example.test', 0))[0], qr/target=/, 'same window');
	like((link_tags('mailto:reader@example.test', 1))[0], qr/target=_blank/, 'new window');
	};

# image_response(content-type)
# Return the headers and body for a file downloaded from the sender's server
sub image_response
{
my ($type) = @_;
local %main::in = ( 'action' => 'fetch', 'type' => 'download',
		    'subtype' => 'blob', 'url' => 'http://example.test/file' );
local *main::get_download_address_callback = sub { };
local *main::http_download = sub {
	${$_[3]} = "<script>\n\nraw";
	${$_[13]} = { 'content-type' => $type };
	};
my $response = '';
open(my $out, '>', \$response) or die "open scalar: $!";
{
	local *STDOUT = $out;
	eval { main::xhr(); };
	}
is($@, "exit\n", 'request completed');
close($out);
return split(/\n\n/, $response, 2);
}

subtest 'a downloaded image never opens as a page' => sub {
	foreach my $case (
		[ 'image/png', 'image/png' ],
		[ 'IMAGE/JPEG; name=photo.jpg', 'IMAGE/JPEG' ],
		[ 'image/svg+xml', 'image/svg+xml' ],
		# Real images can arrive with these types, so they are still sent
		[ 'application/octet-stream', 'application/octet-stream' ],
		[ 'text/html', 'application/octet-stream' ],
		[ 'text/html; x=image/png', 'application/octet-stream' ],
		[ 'application/xhtml+xml', 'application/octet-stream' ],
		[ undef, 'application/octet-stream' ]) {
		my ($type, $expected) = @$case;
		my $name = $type // 'no type';
		my ($headers, $body) = image_response($type);
		like($headers, qr/^Content-type: \Q$expected\E$/m, "$name output type");
		like($headers, qr/^Content-Disposition: Attachment$/m, "$name is a download");
		like($headers, qr/^X-Content-Type-Options: nosniff$/m, "$name nosniff");
		is($body, "<script>\n\nraw", "$name body is unchanged");
		}
	};

done_testing();
