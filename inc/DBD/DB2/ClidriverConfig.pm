package DBD::DB2::ClidriverConfig;

use strict;
use warnings;
use Exporter 'import';
use File::Spec;

our @EXPORT_OK = qw(
    resolve_clidriver_config resolve_download_source build_install_plan
    validate_db_home managed_destination checksum_override
);

use constant DEFAULT_VERSION => 'v12.1.4';

# Default pins match go_ibm_db; other pins are from IBM's versioned archives.
my %artifacts = (
    'linux-x64' => {
        archive => 'linuxx64_odbc_cli.tar.gz',
        sha256 => {
            'v11.5.9' => '2254e637d766997acb9f77670a98e082f3dd6adc8e5cd8efe850462bad7d5621',
            'v12.1.2' => '2c10efc71a638cd6b07a5b977b6dbe8aa0408e1dca825bea0d2b63318c9bba2f',
            'v12.1.4' => '77b754d19be2cd5c55f6feb8bd951c2b17aa6646289944855612c5a2ac555f55',
        },
    },
    'windows-x64' => {
        archive => 'ntx64_odbc_cli.zip',
        sha256 => {
            'v11.5.9' => '7fbd59389f3a3493894c020479948f4a75ca102e6c0ec2ae9a365c6e1fb64b99',
            'v12.1.2' => 'ccdbf2413c0612fec026309a75638da5bd4afcce9cb5a8d51d1dde80c32ec7fb',
            'v12.1.4' => '28748e451e628c41a49676548439c980f02155890d4126342c167fed27a0d63f',
        },
    },
);

sub _is_windows { return $_[0] eq 'MSWin32' || $_[0] eq 'MSWin64' }

# Returns the value of an environment variable, treating empty as unset.
sub _env {
    my ($env, $name) = @_;
    return defined $env->{$name} && length $env->{$name} ? $env->{$name} : undef;
}

# Accepts 11.5.9 or v11.5.9 and returns v11.5.9.
sub _version {
    my ($value) = @_;
    die "Invalid clidriver version '" . (defined $value ? $value : '')
        . "'; use a version such as v11.5.9 or v12.1.2.\n"
        unless defined $value && $value =~ /\Av?(\d+\.\d+\.\d+)\z/;
    return "v$1";
}

sub _platform {
    my ($os, $arch, $ptrsize) = @_;
    return undef unless $ptrsize == 8 && $arch =~ /(?:x86_64|amd64|x64)/i;
    return 'linux-x64' if $os eq 'linux';
    return 'windows-x64' if _is_windows($os);
    return undef;
}

sub resolve_clidriver_config {
    my ($args, $env) = @_;
    my %cli;
    my @remaining;

    while (@$args) {
        my $arg = shift @$args;
        if ($arg eq '--no-download') {
            $cli{no_download} = 1;
        }
        elsif ($arg =~ /^--(clidriver|db-home|installer-url)(?:=(.*))?$/) {
            my ($option, $value) = ($1, $2);
            if (!defined $value) {
                die "Option --$option requires a value.\n" unless @$args;
                $value = shift @$args;
            }
            die "Option --$option requires a value.\n"
                if !length($value) || $value =~ /^--/;
            $cli{$option} = $value;
        }
        else {
            push @remaining, $arg;
        }
    }
    @$args = @remaining;

    die "Use only one of --db-home and --installer-url.\n"
        if exists $cli{'db-home'} && exists $cli{'installer-url'};

    my $requested = exists $cli{clidriver} ? $cli{clidriver}
        : _env($env, 'IBM_DB_CLIDRIVER_VERSION');
    my $version = defined $requested ? _version($requested) : undef;

    my $no_download = $cli{no_download};
    my $skip = _env($env, 'IBM_DB_SKIP_CLIDRIVER_DOWNLOAD');
    if (!$no_download && defined $skip) {
        die "IBM_DB_SKIP_CLIDRIVER_DOWNLOAD must be 0 or 1.\n"
            unless $skip eq '0' || $skip eq '1';
        $no_download = $skip eq '1';
    }

    my ($source, $path);
    if (exists $cli{'db-home'}) {
        ($source, $path) = ('db-home', $cli{'db-home'});
    }
    elsif (exists $cli{'installer-url'}) {
        ($source, $path) = ('installer-url', $cli{'installer-url'});
    }
    elsif (defined(my $home = _env($env, 'IBM_DB_HOME'))) {
        ($source, $path) = ('db-home', $home);
    }
    elsif (defined(my $archive = _env($env, 'IBM_DB_INSTALLER_URL'))) {
        ($source, $path) = ('installer-url', $archive);
    }
    if ($no_download && !defined $source) {
        die "Downloads are disabled; set IBM_DB_HOME or IBM_DB_INSTALLER_URL, "
            . "or pass --db-home or --installer-url.\n";
    }

    return {
        # A local driver's version is only known when the user states it.
        version          => defined $version ? $version
                          : defined $source ? 'unknown' : DEFAULT_VERSION,
        version_explicit => defined $version ? 1 : 0,
        source           => $source,
        path             => $path,
    };
}

# Returns the validated lowercase checksum override, or undef.
sub checksum_override {
    my ($env) = @_;
    my $value = _env($env, 'IBM_DB_DOWNLOAD_SHA256');
    return undef unless defined $value;
    die "IBM_DB_DOWNLOAD_SHA256 must contain exactly 64 hexadecimal characters.\n"
        unless $value =~ /\A[0-9a-fA-F]{64}\z/;
    return lc $value;
}

sub validate_db_home {
    my ($path, $os) = @_;
    my $home = File::Spec->rel2abs($path);
    $home =~ s{\\}{/}g if _is_windows($os);
    die "IBM_DB_HOME/--db-home path contains unsupported shell metacharacters.\n"
        if $home =~ /[\r\n\$"`#\\]/;
    die "IBM_DB_HOME/--db-home ($home) must contain include/sqlcli.h "
        . "and a lib, lib64, or lib32 directory.\n"
        unless -f "$home/include/sqlcli.h"
            && (-d "$home/lib" || -d "$home/lib64" || -d "$home/lib32");
    return $home;
}

# Where the managed driver is staged; honors INST_ARCHLIB given to Makefile.PL.
sub managed_destination {
    my ($args, $os) = @_;
    my $archlib = 'blib/arch';
    for my $arg (@$args) {
        $archlib = $1 if $arg =~ /\AINST_ARCHLIB=(.+)\z/;
    }
    my $dest = File::Spec->rel2abs(File::Spec->catdir($archlib, 'auto', 'DBD', 'DB2', 'clidriver'));
    $dest =~ s{\\}{/}g if _is_windows($os);
    die "The clidriver build path contains unsupported shell metacharacters, "
        . "or INST_ARCHLIB contains whitespace.\n"
        if $dest =~ /[\r\n\$"`#\\]/ || $archlib =~ /\s/;
    return $dest;
}

# Describes how the installer obtains the managed driver.
sub build_install_plan {
    my ($config, $env, $os, $arch, $ptrsize) = @_;
    die "Managed clidriver installation is supported only on Linux x64 and Windows x64; "
        . "use IBM_DB_HOME on this platform.\n"
        unless defined _platform($os, $arch, $ptrsize);

    my %plan = (
        version => $config->{version},
        source  => defined $config->{source} ? $config->{source} : 'download',
    );
    my $cache = _env($env, 'IBM_DB_CACHE_DIR');
    if ($plan{source} eq 'installer-url') {
        my $path = File::Spec->rel2abs($config->{path});
        die "IBM_DB_INSTALLER_URL/--installer-url must be a local file path, not a URL; "
            . "download the archive first or omit it to download automatically.\n"
            if $config->{path} =~ m{\A[A-Za-z][A-Za-z0-9+.-]+://};
        die "Local clidriver archive $path must be an existing .tar.gz or .zip file.\n"
            unless -f $path && $path =~ /\.(?:tar\.gz|zip)\z/i;
        $plan{path} = $path;
        my $sha256 = checksum_override($env);
        $plan{sha256} = $sha256 if defined $sha256;
    }
    else {
        my $download = resolve_download_source(
            $os, $arch, $ptrsize, $config->{version}, $env->{IBM_DB_DOWNLOAD_SHA256});
        @plan{qw(archive sha256 url1 url2)} =
            ($download->{archive}, $download->{sha256}, @{$download->{urls}});
        $plan{cache} = File::Spec->rel2abs($cache) if defined $cache;
    }
    return \%plan;
}

sub resolve_download_source {
    my ($os, $arch, $ptrsize, $version, $override) = @_;
    $version = _version($version);
    my $platform = _platform($os, $arch, $ptrsize);
    die "Automatic clidriver download is unsupported for $os/$arch. "
        . "Supported platforms: Linux x64 and Windows x64; "
        . "use IBM_DB_HOME or IBM_DB_INSTALLER_URL instead.\n"
        unless defined $platform;

    my $artifact = $artifacts{$platform};
    my $sha256 = defined $override && length $override
        ? lc $override : $artifact->{sha256}{$version};
    die "IBM_DB_DOWNLOAD_SHA256 is required for clidriver $version on $platform; "
        . "provide a trusted SHA-256 checksum or use an offline source.\n"
        unless defined $sha256;
    die "IBM_DB_DOWNLOAD_SHA256 must contain exactly 64 hexadecimal characters.\n"
        unless $sha256 =~ /\A[0-9a-f]{64}\z/;
    my $archive = $artifact->{archive};
    return {
        platform => $platform,
        archive  => $archive,
        sha256   => $sha256,
        urls     => [
            "https://public.dhe.ibm.com/ibmdl/export/pub/software/data/db2/drivers/odbc_cli/$version/$archive",
            "https://github.com/ibmdb/db2drivers/raw/main/clidriver/$version/$archive",
        ],
    };
}

1;
