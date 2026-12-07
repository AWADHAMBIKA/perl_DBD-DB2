use strict;
use warnings;
use Test::More;
use FindBin;
use File::Copy qw(copy);
use File::Path qw(mkpath);
use File::Temp qw(tempdir);
use Cwd qw(getcwd);
use lib "$FindBin::Bin/../inc";
use DBD::DB2::ClidriverConfig qw(resolve_clidriver_config resolve_download_source);

my @args = ('--clidriver=v11.5.9', '--installer-url=/cli.tar.gz', 'PREFIX=/tmp/perl');
my $config = resolve_clidriver_config(\@args, {
    IBM_DB_CLIDRIVER_VERSION => 'v12.1.2',
    IBM_DB_HOME => '/environment/home',
    IBM_DB_SKIP_CLIDRIVER_DOWNLOAD => '1',
});
is($config->{version}, 'v11.5.9', 'CLI version overrides environment');
is($config->{source}, 'installer-url', 'CLI source overrides environment home');
is($config->{path}, '/cli.tar.gz', 'CLI tarball path is retained');
is($config->{no_download}, 1, 'offline environment setting is retained');
is_deeply(\@args, ['PREFIX=/tmp/perl'], 'MakeMaker arguments are preserved');

@args = ('--db-home', '/cli/home', '--no-download');
$config = resolve_clidriver_config(\@args, {
    IBM_DB_INSTALLER_URL => '/env.tar.gz',
    IBM_DB_SKIP_CLIDRIVER_DOWNLOAD => '0',
});
is($config->{source}, 'db-home', 'CLI home overrides environment tarball');
is($config->{path}, '/cli/home', 'space-separated CLI value is accepted');
is($config->{no_download}, 1, 'CLI offline flag overrides environment');

@args = ();
$config = resolve_clidriver_config(\@args, {
    IBM_DB_HOME => '/env/home',
    IBM_DB_INSTALLER_URL => '/env.tar.gz',
});
is($config->{source}, 'db-home', 'environment home takes priority over tarball');
is($config->{version}, 'v12.1.4', 'stable default matches the Go driver');

@args = ();
$config = resolve_clidriver_config(\@args, {
    IBM_DB_CLIDRIVER_VERSION => 'v12.1.2',
    IBM_DB_INSTALLER_URL => '/env.tar.gz',
});
is($config->{version}, 'v12.1.2', 'environment version is selected');
is($config->{source}, 'installer-url', 'environment tarball is selected');

my $download = resolve_download_source('linux', 'x86_64-linux', 8, 'v12.1.4');
is($download->{archive}, 'linuxx64_odbc_cli.tar.gz', 'Linux x64 uses IBM tarball');
is($download->{sha256}, '77b754d19be2cd5c55f6feb8bd951c2b17aa6646289944855612c5a2ac555f55',
    'Linux default has the Go driver SHA-256 pin');
like($download->{urls}[0], qr{/v12\.1\.4/linuxx64_odbc_cli\.tar\.gz\z},
    'IBM URL contains the resolved version and artifact');
$download = resolve_download_source('MSWin32', 'MSWin32-x64-multi-thread', 8, 'v12.1.4');
is($download->{archive}, 'ntx64_odbc_cli.zip', 'Windows x64 uses IBM zip');
is($download->{sha256}, '28748e451e628c41a49676548439c980f02155890d4126342c167fed27a0d63f',
    'Windows default has the Go driver SHA-256 pin');
for my $version ('v11.5.9', 'v12.1.2') {
    for my $platform (['linux', 'x86_64-linux'], ['MSWin32', 'MSWin32-x64']) {
        my $source = resolve_download_source(@$platform, 8, $version);
        like($source->{urls}[0], qr{/\Q$version\E/}, "$version URL uses requested version");
        like($source->{sha256}, qr/\A[0-9a-f]{64}\z/, "$version has a checksum");
    }
}
$download = resolve_download_source('linux', 'x86_64-linux', 8, 'v99.1.2', 'A' x 64);
is($download->{sha256}, 'a' x 64, 'explicit checksum is normalized');
eval { resolve_download_source('linux', 'aarch64-linux', 8, 'v12.1.4') };
like($@, qr/unsupported.*Supported platforms: Linux x64 and Windows x64/,
    'unsupported architecture reports available platforms');
eval { resolve_download_source('linux', 'x86_64-linux', 8, 'v99.1.2') };
like($@, qr/IBM_DB_DOWNLOAD_SHA256 is required/,
    'unknown version requires a trusted checksum');
eval { resolve_download_source('linux', 'x86_64-linux', 8, 'v99.1.2', 'bad') };
like($@, qr/64 hexadecimal/, 'malformed checksum fails early');

for my $case (
    [ ['--clidriver=latest'], {}, qr/Invalid clidriver version.*v11\.5\.9/ ],
    [ ['--db-home'], {}, qr/--db-home requires a value/ ],
    [ ['--db-home=/a', '--installer-url=/b'], {}, qr/only one/ ],
    [ ['--no-download'], {}, qr/Downloads are disabled.*IBM_DB_HOME/ ],
    [ [], { IBM_DB_SKIP_CLIDRIVER_DOWNLOAD => 'yes' }, qr/must be 0 or 1/ ],
    [ [], { IBM_DB_HOME => '' }, qr/path must not be empty/ ],
) {
    my ($arguments, $environment, $error) = @$case;
    eval { resolve_clidriver_config($arguments, $environment) };
    like($@, $error, 'invalid configuration fails with an actionable message');
}

SKIP: {
    skip 'MakeMaker integration fixture requires Linux', 10 if $^O ne 'linux';
    my $tmp = tempdir(CLEANUP => 1);
    my $home = "$tmp/driver";
    mkpath(["$home/include", "$home/lib", "$tmp/inc/DBD/DB2", "$tmp/Constants"]);
    for my $path ("$home/include/sqlcli.h", "$home/lib/libdb2.so") {
        open my $file, '>', $path or die "Cannot create $path: $!";
        close $file or die "Cannot close $path: $!";
    }
    copy("$FindBin::Bin/../Makefile.PL", "$tmp/Makefile.PL") or die $!;
    copy("$FindBin::Bin/../DB2.pm", "$tmp/DB2.pm") or die $!;
    copy("$FindBin::Bin/../inc/DBD/DB2/ClidriverConfig.pm",
         "$tmp/inc/DBD/DB2/ClidriverConfig.pm") or die $!;
    for my $file (qw(Makefile.PL Constants.pm Constants.xs)) {
        copy("$FindBin::Bin/../Constants/$file", "$tmp/Constants/$file") or die $!;
    }

    my $cwd = getcwd();
    chdir $tmp or die "Cannot enter $tmp: $!";
    local %ENV = %ENV;
    delete @ENV{qw(IBM_DB_HOME IBM_DB_INSTALLER_URL DB2_HOME DB2PATH)};
    $ENV{IBM_DB_CLIDRIVER_VERSION} = 'v12.1.2';
    $ENV{IBM_DB_SKIP_CLIDRIVER_DOWNLOAD} = '1';
    $ENV{DB2LIB} = '/unrelated/library';
    open my $output, '-|', $^X, 'Makefile.PL', '--clidriver=v11.5.9',
        "--db-home=$home", "PREFIX=$tmp/prefix" or die "Cannot run Makefile.PL: $!";
    my $log = do { local $/; <$output> };
    close $output;
    my $exit = $?;
    is($exit, 0, 'Makefile.PL accepts clidriver options with MakeMaker arguments');
    like($log, qr/Clidriver version: v11\.5\.9/, 'configuration logs CLI version');
    like($log, qr/Clidriver source: db-home/, 'configuration logs chosen source');
    open my $makefile, '<', 'Makefile' or die "Cannot read generated Makefile: $!";
    my $contents = do { local $/; <$makefile> };
    close $makefile;
    like($contents, qr/^INC\s*=.*\Q$home\/include\E/m,
        'Makefile uses the selected headers');
    like($contents, qr/^LDLOADLIBS\s*=.*\Q$home\/lib\E.*-ldb2/m,
        'Makefile links against the selected library directory');
    unlike($contents, qr/LDLOADLIBS\s*=.*\/unrelated\/library/,
        'legacy DB2LIB does not override the explicitly selected home');
    open my $constants_makefile, '<', 'Constants/Makefile'
        or die "Cannot read Constants Makefile: $!";
    my $constants_contents = do { local $/; <$constants_makefile> };
    close $constants_makefile;
    like($constants_contents, qr/^INC\s*=.*\Q$home\/include\E/m,
        'nested Constants build uses the same selected headers');
    open my $relative, '-|', $^X, 'Makefile.PL', '--db-home=driver'
        or die "Cannot run Makefile.PL: $!";
    my $relative_log = do { local $/; <$relative> };
    close $relative;
    like($relative_log, qr/\Q$home\E/, 'relative home resolves to an absolute path');
    my $spaced = "$tmp/driver space";
    mkpath(["$spaced/include", "$spaced/lib"]);
    for my $path ("$spaced/include/sqlcli.h", "$spaced/lib/libdb2.so") {
        open my $file, '>', $path or die $!;
        close $file or die $!;
    }
    open my $space_run, '-|', $^X, 'Makefile.PL', '--db-home=driver space'
        or die "Cannot run Makefile.PL: $!";
    my $space_log = do { local $/; <$space_run> };
    close $space_run;
    is($?, 0, 'home path containing spaces configures');
    open my $space_makefile, '<', 'Makefile' or die $!;
    my $space_contents = do { local $/; <$space_makefile> };
    close $space_makefile;
    like($space_contents, qr/^OTHERLDFLAGS\s*=.*\Q$spaced\/lib\E.*-ldb2/m,
        'home path containing spaces is quoted in linker flags');
    chdir $cwd or die "Cannot return to $cwd: $!";
}

done_testing();
