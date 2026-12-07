use strict;
use warnings;
use Test::More;
use Archive::Tar;
use File::Spec;
use File::Temp qw(tempdir);
use File::Path qw(mkpath);
use File::Copy qw(copy);
use Digest::SHA;
use Cwd qw(getcwd);
use Config;
use FindBin;
use lib "$FindBin::Bin/../inc";
use DBD::DB2::ClidriverInstall qw(write_config install_clidriver);

my $tmp = tempdir(CLEANUP => 1);
my $tar = Archive::Tar->new;
$tar->add_data('clidriver/include/sqlcli.h', 'header');
$tar->add_data('clidriver/lib/libdb2.so', 'library');
$tar->add_data('clidriver/lib/db2cli64.lib', 'cli');
$tar->add_data('clidriver/lib/db2app64.lib', 'app');
$tar->add_data('clidriver/bin/db2cli64.dll', 'dll');
my $archive = "$tmp/driver.tar.gz";
$tar->write($archive, 1) or die Archive::Tar->error;
my $config = "$tmp/config";
my $dest = "$tmp/clidriver";
write_config($config, { source => 'installer-url', version => 'v11.5.9', path => $archive });
{
    local $ENV{PATH} = '';
    install_clidriver($config, $dest, $^O);
}
ok(-f "$dest/include/sqlcli.h" && -f "$dest/lib/libdb2.so",
    'local archive installs without network tools');
open my $metadata, '<', "$dest/.dbd-db2-clidriver" or die $!;
my $contents = do { local $/; <$metadata> };
close $metadata;
like($contents, qr/^version=v11\.5\.9$/m, 'metadata contains the requested version');
like($contents, qr/^source=installer-url$/m, 'metadata contains the source');
ok(eval { install_clidriver($config, $dest, $^O); 1 }, 'repeat install reuses matching driver');

write_config($config, { source => 'installer-url', version => 'v12.1.2', path => $archive });
ok(eval { install_clidriver($config, $dest, $^O); 1 }, 'changed configuration replaces the managed driver')
    or diag $@;
open $metadata, '<', "$dest/.dbd-db2-clidriver" or die $!;
$contents = do { local $/; <$metadata> };
close $metadata;
like($contents, qr/^version=v12\.1\.2$/m, 'replacement records the new version');

my $required = $^O eq 'MSWin32' ? 'db2cli64.lib' : 'libdb2.so';
unlink "$dest/lib/$required" or die $!;
ok(eval { install_clidriver($config, $dest, $^O); 1 }, 'incomplete managed driver is reinstalled')
    or diag $@;
ok(-f "$dest/lib/$required", 'reinstall restores the missing library');

my $unknown = "$tmp/unmanaged";
mkdir $unknown or die $!;
open my $existing, '>', "$unknown/keep" or die $!;
print {$existing} 'keep';
close $existing;
eval { install_clidriver($config, $unknown, $^O) };
like($@, qr/Refusing to replace nonempty driver directory/, 'unmanaged files are not replaced');
ok(-f "$unknown/keep", 'unmanaged file remains intact');

write_config($config, {
    source => 'installer-url', version => 'v12.1.2', path => $archive, sha256 => '0' x 64,
});
eval { install_clidriver($config, "$tmp/mismatch", $^O) };
like($@, qr/SHA-256 mismatch/, 'local checksum mismatch fails');
ok(!-e "$tmp/mismatch", 'checksum mismatch leaves no installed driver');

SKIP: {
    skip 'fixture uses a Unix executable', 9 if $^O ne 'linux';
    my $bin = "$tmp/bin";
    mkdir $bin or die $!;
    open my $curl, '>', "$bin/curl" or die $!;
    print {$curl} "#!$^X\n", <<'FAKE_CURL';
use File::Copy qw(copy);
for (my $i = 0; $i < @ARGV; $i++) {
    if ($ARGV[$i] eq '--output') {
        copy($ENV{CLIDRIVER_TEST_ARCHIVE}, $ARGV[$i + 1]) or die $!;
        exit 0;
    }
}
die "missing output";
FAKE_CURL
    close $curl or die $!;
    local @DBD::DB2::ClidriverInstall::curl_command = ($^X, "$bin/curl");
    local $ENV{PATH} = $bin;
    local $ENV{CLIDRIVER_TEST_ARCHIVE} = $archive;
    my %download = (
        source => 'download', version => 'v11.5.9', archive => 'driver.tar.gz',
        url1 => 'https://example.invalid/driver.tar.gz', sha256 => '0' x 64,
    );
    write_config($config, \%download);
    eval { install_clidriver($config, "$tmp/bad-download", $^O) };
    like($@, qr/SHA-256 mismatch/, 'download checksum mismatch fails');
    ok(!-e "$tmp/bad-download", 'mismatch is not extracted into destination');
    open my $fh, '<', $archive or die $!;
    binmode $fh;
    my $sha = Digest::SHA->new(256);
    $sha->addfile($fh);
    close $fh;
    $download{sha256} = $sha->hexdigest;
    write_config($config, \%download);
    install_clidriver($config, "$tmp/good-download", $^O);
    ok(-f "$tmp/good-download/include/sqlcli.h", 'verified download is installed');

    $download{cache} = "$tmp/cache";
    write_config($config, \%download);
    install_clidriver($config, "$tmp/cached-download", $^O);
    my $cached = "$tmp/cache/$download{sha256}-driver.tar.gz";
    ok(-f $cached, 'verified download is stored in the cache');
    local $ENV{CLIDRIVER_TEST_ARCHIVE} = "$tmp/missing";
    my $log = '';
    {
        open my $stdout, '>&', \*STDOUT or die $!;
        close STDOUT;
        open STDOUT, '>', \$log or die $!;
        install_clidriver($config, "$tmp/from-cache", $^O);
        close STDOUT;
        open STDOUT, '>&', $stdout or die $!;
    }
    ok(-f "$tmp/from-cache/include/sqlcli.h", 'cached archive is installed without downloading');
    like($log, qr/Using cached clidriver archive/, 'cache use is logged');
    open my $bad_cache, '>', $cached or die $!;
    print {$bad_cache} 'corrupt';
    close $bad_cache;
    local $SIG{__WARN__} = sub { };
    local $ENV{CLIDRIVER_TEST_ARCHIVE} = $archive;
    install_clidriver($config, "$tmp/repaired-cache", $^O);
    ok(-f "$tmp/repaired-cache/include/sqlcli.h", 'a corrupt cache entry is ignored and re-downloaded');
}

{
    local @DBD::DB2::ClidriverInstall::curl_command = ("$tmp/no-such-curl");
    local $DBD::DB2::ClidriverInstall::http_client = 'Fake::HttpClient';
    local $INC{'Fake/HttpClient.pm'} = 1;
    my $result;
    {
        package Fake::HttpClient;
        sub can_ssl { 1 }
        sub new { bless {}, shift }
        sub mirror {
            my ($self, $url, $file) = @_;
            File::Copy::copy($main::archive_for_fake, $file) or die $!;
            return { success => 1, status => 200, url => $main::fake_final_url || $url };
        }
    }
    local $main::archive_for_fake = $archive;
    open my $fh, '<', $archive or die $!;
    binmode $fh;
    my $sha = Digest::SHA->new(256);
    $sha->addfile($fh);
    close $fh;
    my %download = (
        source => 'download', version => 'v11.5.9', archive => 'driver.tar.gz',
        url1 => 'https://example.invalid/driver.tar.gz', sha256 => $sha->hexdigest,
    );
    write_config($config, \%download);
    ok(eval { install_clidriver($config, "$tmp/http-tiny", $^O); 1 }, 'HTTP::Tiny is used when curl is unavailable')
        or diag $@;
    ok(-f "$tmp/http-tiny/include/sqlcli.h", 'HTTP::Tiny download is verified and installed');
    local $main::fake_final_url = 'http://example.invalid/downgraded';
    eval { install_clidriver($config, "$tmp/http-downgrade", $^O) };
    like($@, qr/Could not download/, 'a redirect to HTTP is rejected');
    ok(!-e "$tmp/http-downgrade", 'rejected redirect is not installed');
}

SKIP: {
    skip 'fixture uses Unix make', 9 if $^O ne 'linux';
    my $build = "$tmp/build with space";
    mkpath(["$build/inc/DBD/DB2", "$build/Constants"]);
    for my $file (qw(Makefile.PL DB2.pm)) {
        copy("$FindBin::Bin/../$file", "$build/$file") or die $!;
    }
    for my $file (qw(ClidriverConfig.pm ClidriverArchive.pm ClidriverInstall.pm)) {
        copy("$FindBin::Bin/../inc/DBD/DB2/$file", "$build/inc/DBD/DB2/$file") or die $!;
    }
    copy("$FindBin::Bin/../inc/clidriver-install.pl", "$build/inc/clidriver-install.pl") or die $!;
    for my $file (qw(Makefile.PL Constants.pm Constants.xs)) {
        copy("$FindBin::Bin/../Constants/$file", "$build/Constants/$file") or die $!;
    }
    my $cwd = getcwd();
    chdir $build or die $!;
    local %ENV = %ENV;
    delete @ENV{qw(IBM_DB_HOME IBM_DB_INSTALLER_URL IBM_DB_CLIDRIVER_VERSION
                   IBM_DB_SKIP_CLIDRIVER_DOWNLOAD IBM_DB_DOWNLOAD_SHA256 DB2PATH)};
    $ENV{DB2_HOME} = $dest;
    open my $configure, '-|', $^X, 'Makefile.PL', "--installer-url=$archive", '--no-download'
        or die "Cannot run Makefile.PL: $!";
    my $log = do { local $/; <$configure> };
    close $configure;
    is($?, 0, 'local archive configures even when legacy DB2_HOME is set');
    like($log, qr/Clidriver install directory:/, 'explicit archive selects managed installation');
    open my $makefile, '<', 'Makefile' or die $!;
    my $make = do { local $/; <$makefile> };
    close $makefile;
    like($make, qr/^subdirs :: \$\(CLIDRIVER_STAMP\)$/m,
        'nested build waits for the installation stamp');
    open my $runner, '-|', $Config{make}, '-j2', 'clidriver_install'
        or die "Cannot run make: $!";
    my $install_log = do { local $/; <$runner> };
    close $runner;
    is($?, 0, 'make installs the local archive');
    unlike($install_log, qr/Downloading clidriver/, 'offline make does not download');
    open my $changed, '-|', $^X, 'Makefile.PL', '--clidriver=v11.5.9'
        or die "Cannot run Makefile.PL: $!";
    my $changed_log = do { local $/; <$changed> };
    close $changed;
    is($?, 0, 'changed managed source is reconfigured');
    like($changed_log, qr/Replacing previously installed clidriver/,
        'reconfiguration replaces the stale managed driver');
    open my $strict, '-|', $^X, 'Makefile.PL', '--no-download'
        or die "Cannot run Makefile.PL: $!";
    my $strict_log = do { local $/; <$strict> };
    close $strict;
    isnt($?, 0, 'offline mode does not silently use legacy DB2_HOME');
    local $ENV{IBM_DB_HOME} = "$tmp/does-not-exist";
    open my $invalid, '-|', $^X, 'Makefile.PL' or die "Cannot run Makefile.PL: $!";
    my $invalid_log = do { local $/; <$invalid> };
    close $invalid;
    isnt($?, 0, 'invalid explicit home does not fall back to a legacy driver');
    delete $ENV{IBM_DB_HOME};
    open my $missing, '-|', $^X, 'Makefile.PL', "--installer-url=$tmp/missing.tar.gz"
        or die "Cannot run Makefile.PL: $!";
    my $missing_log = do { local $/; <$missing> };
    close $missing;
    isnt($?, 0, 'missing local archive fails during configuration');
    chdir $cwd or die $!;
}

SKIP: {
    skip 'fixture uses a Unix executable', 2 if $^O ne 'linux';
    mkpath(["$tmp/elf/lib", "$tmp/ldd-bin"]);
    open my $library, '>', "$tmp/elf/lib/libdb2.so" or die $!;
    print {$library} "\x7fELFfake";
    close $library or die $!;
    open my $ldd, '>', "$tmp/ldd-bin/ldd" or die $!;
    print {$ldd} "print \"\\tlibxml2.so.2 => not found\\n\\tlibc.so.6 => /lib/libc.so.6\\n\";\n";
    close $ldd or die $!;
    local @DBD::DB2::ClidriverInstall::ldd_command = ($^X, "$tmp/ldd-bin/ldd");
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    DBD::DB2::ClidriverInstall::_warn_missing_libraries("$tmp/elf", 'linux');
    is(scalar @warnings, 1, 'missing system libraries are reported once');
    like($warnings[0], qr/libxml2\.so\.2/, 'the missing library is named');
}

done_testing();
