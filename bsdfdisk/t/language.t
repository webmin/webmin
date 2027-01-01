use strict;
use warnings;
use Test::More;
use FindBin;
use Encode qw(decode FB_CROAK);
my $root = "$FindBin::Bin/..";
sub entries {
    my ($lang) = @_;
    open my $fh, '<:raw', "$root/lang/$lang" or die $!;
    my %lines;
    while (my $raw = <$fh>) {
        my $line = decode('UTF-8',$raw,FB_CROAK);
        next if $line =~ /^\s*(?:#|$)/;
        $line =~ /^(\w+)=(.+)/ or die "Malformed $lang entry: $line";
        my ($key,$value)=($1,$2);
        die "Duplicate $key in $lang" if exists $lines{$key};
        $lines{$key} = join(',',sort ($value =~ /(\$\d+)/g));
    }
    return \%lines;
}
my $keys = entries('en');
is_deeply(entries('hu'),$keys,'Hungarian keys and placeholders match English');
my %missing;
opendir(my $dir,$root) or die $!;
for my $file (grep { /\.cgi$/ || /^(?:bsdfdisk-lib|acl_security|log_parser)\.pl$/ } readdir $dir) {
    open my $fh,'<',"$root/$file" or die $!;
    local $/;
    my $source=<$fh>;
    while ($source =~ /(?:\$text\{\s*['"]?(\w+)['"]?\s*\}|\btext\(\s*['"](\w+)['"])/g) {
        my $key = $1 // $2;
        $missing{$key} = $file unless exists $keys->{$key};
    }
    if ($file =~ /\.cgi$/) {
        like($source,qr/ui_print_(?:unbuffered_)?header\([^;]*["']intro["']/,"$file links to help")
            if $source =~ /ui_print_(?:unbuffered_)?header\(/;
        like($source,qr/\bread_disk_inputs\(\)/,"$file uses shared input validation") unless $file eq 'index.cgi';
    }
}
for my $key (qw(disk_acl_datasets disk_acl_partitions disk_acl_destroy_table disk_acl_install_tools
                log_zfs_create_dataset log_zfs_create_zvol log_dataset_volsize_volume),
             map { ("log_dataset_".$_."_filesystem","log_dataset_".$_."_volume") }
             qw(rename destroy inherit compression)) {
    $missing{$key} = 'dynamic reference' unless exists $keys->{$key};
}
for my $file (qw(intro.html intro.hu.html)) {
    open my $fh,'<:raw',"$root/help/$file" or die $!;
    local $/;
    my $raw=<$fh>;
    like(decode('UTF-8',$raw,FB_CROAK),qr/\A<header>.+?<\/header>.*gpart.*fdisk.*<footer>\s*\z/s,"$file covers both backends");
}
is_deeply(\%missing,{},'all literal language references exist');
done_testing();
