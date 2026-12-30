#!/usr/bin/perl
# Check MIME policy, HTML isolation, and byte-preserving attachment downloads.
use strict;
use warnings;
use Test::More;
use FindBin;
require "$FindBin::Bin/fixtures/mailbox-attachment-response.pl";

my $svg = '<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"/>';
my @plain = qw(text/plain text/xml text/css image/svg image/svg+xml
	application/xml application/xhtml+xml application/rss+xml image/example+xml
	message/delivery-status);
my @images = qw(image/gif image/jpeg image/png image/webp image/bmp image/avif
	image/x-icon image/vnd.microsoft.icon);
my @downloads = qw(application/octet-stream application/zip application/pdf
	application/unknown image/unknown image/png-extra application/xml-extra);

subtest 'MIME policy and raw data' => sub {
	my @cases = (
		(map { [ $_, 'text/plain', 0 ] } @plain),
		(map { [ $_, $_, 0 ] } @images),
		(map { [ $_, 'application/octet-stream', 1 ] } @downloads),
		[ 'Application/XML; charset=UTF-8', 'text/plain', 0 ],
		[ 'IMAGE/PNG; name=fixture.png', 'image/png', 0 ],
		);
	foreach my $case (@cases) {
		my ($type, $expected, $download) = @$case;
		my ($headers, $body) = split(/\n\n/,
			mailbox_attachment_response($type, $svg, 'fixture', {}), 2);
		like($headers, qr/^Content-type: \Q$expected\E$/m, "$type output type");
		like($headers, qr/^X-Content-Type-Options: nosniff$/m, "$type nosniff");
		is($headers =~ /^Content-Disposition: Attachment;/m ? 1 : 0,
			$download, "$type download policy");
		is($body, $svg, "$type body is emitted once and unchanged");
		}
	};

subtest 'HTML preview keeps formatting but is isolated' => sub {
	my $html = '<h1>Heading</h1><b>Bold</b><script>alert(1)</script>'.
		'<img onerror="alert(1)" src="missing">';
	my ($headers, $body) = split(/\n\n/,
		mailbox_attachment_response('text/html', $html, 'page.html', {}), 2);
	like($headers, qr/^Content-type: text\/html$/m, 'HTML preview retained');
	like($headers, qr/^Content-Security-Policy: sandbox; script-src 'none'; /m,
		'scripts and origin privileges disabled independently of filtering');
	unlike($headers, qr/allow-scripts|allow-same-origin/, 'sandbox has no unsafe exceptions');
	is($body, main::safe_urls(main::filter_javascript($html)), 'existing HTML filters retained');
	like($body, qr/<h1>Heading<\/h1><b>Bold<\/b>/, 'formatting retained');
	unlike($body, qr/<script>/, 'script element filtered');
	};

subtest 'keeping mailto links still filters other URLs' => sub {
	my $mail = 'mailto:reader+tag@example.test?subject=Report';
	for my $quote ('', q{'}, q{"}) {
		my $link = "<a href=$quote$mail$quote>Mail</a>";
		is(main::safe_urls($link.'<a href="/help/index.cgi">Help</a>', 1),
		   $link.'<a href="_unsafe_link_">Help</a>',
		   "keeps the full address with quote '$quote' and filters the local link");
		}
	like(main::safe_urls('<a href="mailto:reader@example.test">Mail</a>'),
	     qr/href="reply_mail\.cgi\?new=1&to=/, 'mailbox still links to its compose page by default');
	};

subtest 'overrides cannot enable active content or inject headers' => sub {
	foreach my $override ('text/plain', 'text/html', 'application/xml',
			     "text/html\r\nX-Injected: yes") {
		my ($headers, $body) = split(/\n\n/,
			mailbox_attachment_response('text/plain', $svg, 'file.txt',
				{ type => $override }), 2);
		like($headers, qr/^Content-type: text\/plain$/m, 'override is plain text');
		unlike($headers, qr/X-Injected/, 'override is not reflected into headers');
		is($body, $svg, 'override returns one unchanged copy');
		}
	foreach my $name ('drawing.svg', 'drawing.SVGZ') {
		my ($headers, $body) = split(/\n\n/,
			mailbox_attachment_response('image/png', $svg, $name, {}), 2);
		like($headers, qr/^Content-type: text\/plain$/m, 'SVG filename remains inert');
		is($body, $svg, 'SVG filename does not duplicate data');
		}
	};

subtest 'Save preserves original bytes and filename' => sub {
	foreach my $type ('text/html', 'application/xml', 'image/svg+xml', 'image/png',
			 'application/zip') {
		my $data = "<script>fixture</script>\0\xff\r\n";
		foreach my $override ('', 'text/plain', 'text/html') {
			my ($headers, $body) = split(/\n\n/,
				mailbox_attachment_response($type, $data, 'read me.dat',
					{ save => 1, type => $override }), 2);
			like($headers, qr/^Content-Disposition: Attachment; filename="read me.dat"$/m,
				'save forces download with its filename');
			like($headers, qr/^Content-type: application\/octet-stream$/m,
				'save does not render an active MIME type');
			is($body, $data, 'save returns exactly the original binary bytes');
			}
		}
	};

subtest 'image settings still apply after an embedded image' => sub {
	my $gif = 'data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==';
	my $wrapped = $gif;
	$wrapped =~ s/(base64,.{16})/$1\r\n/;
	my $url = 'https://example.org/photo.png';
	for my $logo (qq{<img src="$gif">}, "<img src=$gif>",
		      qq{<img src="$wrapped">}, "<img src='$wrapped'>") {
		my $html = $logo.qq{<img src="$url">};
		my @urls;
		is(disable_html_images($html, 0), $html, 'both images keep their original sources');
		like(disable_html_images($html, 1, \@urls), qr/\Q$logo\E<img data-nosrc="\Q$url\E">/,
		     'only the external image is blocked');
		is_deeply(\@urls, [ $url ], 'the URL list includes only the external image');
		is(disable_html_images($html, 2), '', 'all images are removed');
		like(disable_html_images($html, 3), qr/\Q$logo\E<img data-presrc="\Q$url\E">/,
		     'only the external image is marked for server download');
		}
	};

subtest 'image settings change only source attributes' => sub {
	my $url = 'https://example.org/photo.png';
	my $lazy = '<img srcset="large.png 2x" data-src="small.png" alt="Photo">';
	my @urls;
	is(disable_html_images(qq{A${lazy}B<img src="$url">C}, 2, \@urls), 'ABC',
	   'mode 2 removes images with and without src');
	is_deeply(\@urls, [ $url ], 'Show images still gets only the real src');

	my $alt = 'alt="Example src=photo"';
	for my $mode (1, 3) {
		my $attr = $mode == 1 ? 'data-nosrc' : 'data-presrc';
		my $html = qq{<img $alt src="$url\r\n"><img src="$url?src=mail" alt='Text src=photo'>};
		my $expected = qq{<img $alt $attr="$url\r\n"><img $attr="$url?src=mail" alt='Text src=photo'>};
		my @urls;
		like(disable_html_images($html, $mode, \@urls), qr/\Q$expected\E/,
		     "mode $mode preserves alt text and URLs");
		is_deeply(\@urls, [ "$url\r\n", "$url?src=mail" ], 'original URLs collected');
		}
	for my $html (qq{<img/src="$url">}, qq{<img alt="x"src="$url">},
		      qq{<img src="$url" alt=>}, qq{<img src=$url width=1 alt= >},
		      qq{<img src="$url" =>}, qq{<img =x src="$url">},
		      qq{<img src="$url" alt="a>b">},
		      qq{<img src="$url" src="https://example.org/other.png">}) {
		is(disable_html_images($html, 0), $html, 'unrestricted image is unchanged');
		is(disable_html_images("A${html}B", 2), 'AB', 'only the image is removed');
		for my $mode (1, 3) {
			my $attr = $mode == 1 ? 'data-nosrc' : 'data-presrc';
			my @urls;
			my $out = disable_html_images($html, $mode, \@urls);
			is_deeply(\@urls, [ $url ], "mode $mode collects only the first URL");
			my $expected = $html;
			$expected =~ s/src=/$attr=/g;
			like($out, qr/\Q$expected\E/, "mode $mode marks every source");
			}
		}
	};

subtest 'HTML print output respects the selected image mode' => sub {
	require "$FindBin::Bin/../ui-lib.pl";
	our ($module_name, %in);
	local $module_name = 'mailbox';
	local $ENV{'HTTP_HOST'} = 'mail.example.test';
	local $ENV{'SERVER_PORT'};
	local $in{'images'} = 0;
	my $mail = { 'header' => { 'subject' => 'Invoice' },
		     'attach' => [ { 'header' => { 'content-id' => '<logo>' }, 'idx' => 1 } ] };
	my $body = { 'data' => '<img src="cid:logo"><img src="https://example.org/photo.png">' };
	for my $mode (0..3) {
		my $page = '';
		open(my $out, '>', \$page) or die $!;
		{
			local *STDOUT = $out;
			show_mail_printable($mail, $body, undef, $body, $mode, 'detach.cgi?id=42');
			}
		$page = html_unescape($page);
		like($page, qr/Invoice/, "mode $mode includes the subject");
		is($page =~ /detach\.cgi\?id=42&attach=1/ ? 1 : 0, $mode == 2 ? 0 : 1,
		   "inline image URL in mode $mode");
		is($page =~ /img-src [^;"]* \*/ ? 1 : 0, $mode == 0 ? 1 : 0,
		   "browser access to external images in mode $mode");
		is($page =~ m{data-presrc="https://example\.org/photo\.png"} ? 1 : 0,
		   $mode == 3 ? 1 : 0, "image marked for server download in mode $mode");
		my $images = $mode == 2 ? "'none'" : 'data: blob: '.($mode == 0 ? '*' :
			join(' ', map { "$_://mail.example.test/mailbox/detach.cgi" } qw(http https)));
		like($page, qr/content="default-src 'none'; style-src 'unsafe-inline'; img-src \Q$images\E"/,
		   "only inline styles and allowed images load in mode $mode");
		}
	};

subtest 'mailbox access is still required' => sub {
	eval { mailbox_attachment_response('text/plain', 'private', 'file.txt', { deny => 1 }); };
	like($@, qr/Mailbox access denied/, 'unauthorized mailbox read rejected');
	};
done_testing();
