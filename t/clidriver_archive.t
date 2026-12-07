use strict;
use warnings;
use Test::More;
use Archive::Tar;
use Digest::SHA;
use File::Spec;
use File::Temp qw(tempdir);
use IO::Compress::Gzip qw(gzip);
use IO::Compress::Zip;
use FindBin;
use lib "$FindBin::Bin/../inc";
use DBD::DB2::ClidriverArchive qw(extract_clidriver verify_sha256);

my $tmp = tempdir(CLEANUP => 1);
my $tarfile = "$tmp/driver.tar.gz";
my $tar = Archive::Tar->new;
$tar->add_data('clidriver/include/sqlcli.h', 'header');
$tar->add_data('clidriver/lib/libdb2.so.1', 'library');
$tar->add_data('clidriver/lib/libdb2.so', '', { type => 2, linkname => 'libdb2.so.1' });
$tar->write($tarfile, 1) or die Archive::Tar->error;

my $sha = Digest::SHA->new(256);
open my $archive, '<', $tarfile or die $!;
binmode $archive;
$sha->addfile($archive);
close $archive;
ok(verify_sha256($tarfile, $sha->hexdigest), 'matching SHA-256 accepted');
eval { verify_sha256($tarfile, '0' x 64) };
like($@, qr/SHA-256 mismatch/, 'incorrect SHA-256 rejected');

SKIP: {
    skip 'symbolic links are not portable to this Windows test', 3 if $^O eq 'MSWin32';
    my $root = "$tmp/good";
    mkdir $root or die $!;
    my $home = extract_clidriver($tarfile, $root, $^O);
    is($home, File::Spec->catdir($root, 'clidriver'), 'tarball extracts driver root');
    ok(-f "$home/include/sqlcli.h", 'driver header extracted');
    ok(-l "$home/lib/libdb2.so" && -f "$home/lib/libdb2.so", 'relative library symlink works');
}

for my $case (
    [ 'escape', '../outside', qr/Unsafe archive path/ ],
    [ 'absolute', '/outside', qr/Unsafe archive path/ ],
    [ 'backslash', 'clidriver\\..\\outside', qr/Unsafe archive path/ ],
) {
    my ($label, $name, $error) = @$case;
    my $bad = Archive::Tar->new;
    $bad->add_data($name, 'bad');
    my $path = "$tmp/$label.tar.gz";
    $bad->write($path, 1) or die Archive::Tar->error;
    mkdir "$tmp/$label" or die $!;
    eval { extract_clidriver($path, "$tmp/$label", $^O) };
    like($@, $error, "$label archive rejected");
}

SKIP: {
    skip 'symbolic links are not portable to this Windows test', 2 if $^O eq 'MSWin32';
    my $bad = Archive::Tar->new;
    $bad->add_data('clidriver/link', '', { type => 2, linkname => '../../outside' });
    $bad->write("$tmp/link.tar.gz", 1) or die Archive::Tar->error;
    mkdir "$tmp/link" or die $!;
    eval { extract_clidriver("$tmp/link.tar.gz", "$tmp/link", $^O) };
    like($@, qr/Unsafe symbolic link/, 'escaping symbolic link rejected');

    $bad = Archive::Tar->new;
    $bad->add_data('clidriver/link', '', { type => 2, linkname => 'other' });
    $bad->add_data('clidriver/link/file', 'bad');
    $bad->write("$tmp/chain.tar.gz", 1) or die Archive::Tar->error;
    mkdir "$tmp/chain" or die $!;
    eval { extract_clidriver("$tmp/chain.tar.gz", "$tmp/chain", $^O) };
    like($@, qr/traverses a symbolic link/, 'writes through symbolic links rejected');
}

mkdir "$tmp/invalid" or die $!;
eval { extract_clidriver("$tmp/missing.tar.gz", "$tmp/invalid", $^O) };
like($@, qr/does not exist/, 'missing archive rejected');
open my $junk, '>', "$tmp/junk.tar.gz" or die $!;
print {$junk} 'not a tarball';
close $junk;
eval { extract_clidriver("$tmp/junk.tar.gz", "$tmp/invalid", $^O) };
like($@, qr/(?:Cannot read gzip|truncated archive)/, 'invalid gzip rejected');

sub pax_archive {
    my ($filename, $record) = @_;
    my $length = length($record) + 2;
    $length = length($record) + length($length) + 1
        until $length == length($record) + length($length) + 1;
    my $pax = Archive::Tar->new;
    $pax->add_data('PaxHeaders/entry', "$length $record");
    $pax->add_data('clidriver/include/sqlcli.h', 'header');
    $pax->add_data('clidriver/lib/libdb2.so', 'library');
    my $rawfile = "$tmp/pax-raw.tar";
    $pax->write($rawfile) or die Archive::Tar->error;
    open my $rawfh, '<', $rawfile or die $!;
    binmode $rawfh;
    my $raw = do { local $/; <$rawfh> };
    close $rawfh;
    substr($raw, 156, 1, 'x');
    substr($raw, 148, 8, ' ' x 8);
    my $checksum = unpack('%16C*', substr($raw, 0, 512));
    substr($raw, 148, 8, sprintf("%06o\0 ", $checksum));
    gzip(\$raw => $filename) or die $IO::Compress::Gzip::GzipError;
}

pax_archive("$tmp/pax.tar.gz", "mtime=1.0\n");
mkdir "$tmp/pax" or die $!;
ok(extract_clidriver("$tmp/pax.tar.gz", "$tmp/pax", $^O),
    'PAX timestamp metadata is accepted');
pax_archive("$tmp/pax-escape.tar.gz", "path=../outside\n");
mkdir "$tmp/pax-escape" or die $!;
eval { extract_clidriver("$tmp/pax-escape.tar.gz", "$tmp/pax-escape", $^O) };
like($@, qr/Unsafe archive path/, 'PAX path override cannot escape');

my $zipfile = "$tmp/driver.zip";
my $zip = IO::Compress::Zip->new($zipfile, Name => 'clidriver/include/sqlcli.h') or die $!;
$zip->print('header') or die $!;
$zip->newStream(Name => 'clidriver/lib/db2cli64.lib') or die $!;
$zip->print('library') or die $!;
$zip->close or die $!;
mkdir "$tmp/zip" or die $!;
my $ziphome = extract_clidriver($zipfile, "$tmp/zip", 'MSWin32');
ok(-f "$ziphome/include/sqlcli.h" && -f "$ziphome/lib/db2cli64.lib",
    'Windows zip extracts driver files');

my $badzip = IO::Compress::Zip->new("$tmp/bad-directory.zip", Name => 'clidriver/bad/')
    or die $!;
$badzip->print('unexpected data') or die $!;
$badzip->close or die $!;
mkdir "$tmp/bad-directory" or die $!;
eval { extract_clidriver("$tmp/bad-directory.zip", "$tmp/bad-directory", 'MSWin32') };
like($@, qr/Invalid zip directory entry/, 'zip directory payload is rejected');

done_testing();
