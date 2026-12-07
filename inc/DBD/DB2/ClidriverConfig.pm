package DBD::DB2::ClidriverConfig;

use strict;
use warnings;
use Exporter 'import';

our @EXPORT_OK = qw(resolve_clidriver_config resolve_download_source);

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

    my $version = exists $cli{clidriver} ? $cli{clidriver}
        : exists $env->{IBM_DB_CLIDRIVER_VERSION} ? $env->{IBM_DB_CLIDRIVER_VERSION}
        : 'v12.1.4';
    die "Invalid clidriver version '$version'; use a version such as v11.5.9 or v12.1.2.\n"
        unless $version =~ /\Av\d+\.\d+\.\d+\z/;

    my $no_download = $cli{no_download};
    if (!$no_download && exists $env->{IBM_DB_SKIP_CLIDRIVER_DOWNLOAD}) {
        my $value = $env->{IBM_DB_SKIP_CLIDRIVER_DOWNLOAD};
        die "IBM_DB_SKIP_CLIDRIVER_DOWNLOAD must be 0 or 1.\n"
            unless $value eq '0' || $value eq '1';
        $no_download = $value eq '1';
    }

    my ($source, $path);
    if (exists $cli{'db-home'}) {
        ($source, $path) = ('db-home', $cli{'db-home'});
    }
    elsif (exists $cli{'installer-url'}) {
        ($source, $path) = ('installer-url', $cli{'installer-url'});
    }
    elsif (exists $env->{IBM_DB_HOME}) {
        ($source, $path) = ('db-home', $env->{IBM_DB_HOME});
    }
    elsif (exists $env->{IBM_DB_INSTALLER_URL}) {
        ($source, $path) = ('installer-url', $env->{IBM_DB_INSTALLER_URL});
    }
    if (defined $source && !length $path) {
        die "The $source path must not be empty.\n";
    }
    if ($no_download && !defined $source) {
        die "Downloads are disabled; set IBM_DB_HOME or IBM_DB_INSTALLER_URL, "
            . "or pass --db-home or --installer-url.\n";
    }

    return {
        version     => $version,
        version_explicit => exists $cli{clidriver} || exists $env->{IBM_DB_CLIDRIVER_VERSION} ? 1 : 0,
        source      => $source,
        path        => $path,
        no_download => $no_download ? 1 : 0,
    };
}

sub resolve_download_source {
    my ($os, $arch, $ptrsize, $version, $override) = @_;
    die "Invalid clidriver version; use a version such as v11.5.9 or v12.1.2.\n"
        unless defined $version && $version =~ /\Av\d+\.\d+\.\d+\z/;
    my $platform;
    if ($ptrsize == 8 && $arch =~ /(?:x86_64|amd64|x64)/i) {
        $platform = 'linux-x64' if $os eq 'linux';
        $platform = 'windows-x64' if $os eq 'MSWin32' || $os eq 'MSWin64';
    }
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
