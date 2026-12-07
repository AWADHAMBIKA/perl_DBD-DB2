package DBD::DB2::ClidriverInstall;

use strict;
use warnings;
use Exporter 'import';
use File::Copy qw(copy);
use File::Path qw(mkpath rmtree);
use File::Spec;
use File::Temp qw(tempdir);
use DBD::DB2::ClidriverArchive qw(extract_clidriver verify_sha256);

our @EXPORT_OK = qw(write_config check_existing install_clidriver);
our @curl_command = ('curl');
our @ldd_command  = ('ldd');
our $http_client = 'HTTP::Tiny';    # used only when curl cannot be run

sub write_config {
    my ($path, $config) = @_;
    open my $fh, '>', $path or die "Cannot write $path: $!\n";
    for my $key (sort keys %$config) {
        die "Invalid installer configuration key.\n" unless $key =~ /\A[a-z0-9_]+\z/;
        my $value = defined $config->{$key} ? $config->{$key} : '';
        die "Installer configuration values cannot contain control characters.\n"
            if $value =~ /[\x00-\x1f\x7f]/;
        print {$fh} "$key=$value\n"
            or die "Cannot write $path: $!\n";
    }
    close $fh or die "Cannot close $path: $!\n";
}

sub _read_config {
    my ($path) = @_;
    open my $fh, '<', $path or die "Cannot read $path: $!\n";
    my %config;
    while (my $line = <$fh>) {
        chomp $line;
        die "Invalid installer configuration in $path.\n"
            unless $line =~ /\A([a-z0-9_]+)=([^\x00-\x1f\x7f]*)\z/
                && !exists $config{$1};
        $config{$1} = $2;
    }
    close $fh or die "Cannot close $path: $!\n";
    return \%config;
}

sub _validate_home {
    my ($home, $os) = @_;
    my @required = (
        File::Spec->catfile($home, 'include', 'sqlcli.h'),
        $os eq 'MSWin32' || $os eq 'MSWin64'
            ? (File::Spec->catfile($home, 'lib', 'db2cli64.lib'),
               File::Spec->catfile($home, 'lib', 'db2app64.lib'),
               File::Spec->catfile($home, 'bin', 'db2cli64.dll'))
            : File::Spec->catfile($home, 'lib', 'libdb2.so'),
    );
    for my $file (@required) {
        die "Extracted clidriver is missing $file.\n" unless -f $file;
    }
}

sub _cache_file {
    my ($config) = @_;
    return undef unless defined $config->{cache} && length $config->{cache};
    return File::Spec->catfile($config->{cache}, "$config->{sha256}-$config->{archive}");
}

sub _store_in_cache {
    my ($cached, $archive) = @_;
    my $temporary = "$cached.$$.tmp";
    my ($volume, $dirs) = File::Spec->splitpath($cached);
    my $stored = eval {
        mkpath(File::Spec->catpath($volume, $dirs, ''));
        copy($archive, $temporary) or die "$!\n";
        rename $temporary, $cached or die "$!\n";
        1;
    };
    warn "Cannot cache clidriver archive in $cached: $@" unless $stored;
    unlink $temporary if -e $temporary;
}

# On Windows a missing program is reported by cmd.exe rather than by system(),
# so look for curl explicitly.
sub _command_exists {
    my ($command) = @_;
    my @extensions = $^O eq 'MSWin32' ? ('', '.exe', '.cmd', '.bat', '.com') : ('');
    my ($volume, $dirs, $file) = File::Spec->splitpath($command);
    my @candidates = length("$volume$dirs") ? ($command)
        : map { File::Spec->catfile($_, $file) } File::Spec->path;
    for my $candidate (@candidates) {
        for my $extension (@extensions) {
            return 1 if -f "$candidate$extension" && -x "$candidate$extension";
        }
    }
    return 0;
}

# Returns 0 on success; any other value is a failure description.
sub _fetch {
    my ($url, $archive) = @_;
    my $status = -1;
    if (_command_exists($curl_command[0])) {
        no warnings 'exec';
        $status = system(@curl_command, '--fail', '--location', '--silent', '--show-error',
            '--proto', '=https', '--proto-redir', '=https', '--connect-timeout', '30',
            '--max-time', '1800', '--output', $archive, $url);
    }
    return $status unless $status == -1;

    (my $module = "$http_client.pm") =~ s{::}{/}g;
    die "curl was not found and $http_client has no HTTPS support; "
        . "install curl or use IBM_DB_INSTALLER_URL.\n"
        unless eval { require $module; $http_client->can_ssl };
    print "curl is unavailable; downloading with $http_client\n";
    my $response = $http_client->new(verify_SSL => 1, timeout => 1800)->mirror($url, $archive);
    return "HTTP $response->{status}" unless $response->{success};
    return 'redirected to a non-HTTPS URL'
        unless ($response->{url} || $url) =~ m{\Ahttps://}i;
    return 0;
}

sub _download {
    my ($config, $archive) = @_;
    my $cached = _cache_file($config);
    if (defined $cached && -f $cached) {
        if (eval { verify_sha256($cached, $config->{sha256}); 1 }) {
            copy($cached, $archive) or die "Cannot copy cached archive $cached: $!\n";
            print "Using cached clidriver archive $cached\n";
            return;
        }
        warn "Ignoring cached clidriver archive $cached: checksum does not match.\n";
    }
    for my $key (qw(url1 url2)) {
        my $url = $config->{$key};
        next unless defined $url && length $url;
        die "Download URL must use HTTPS.\n" unless $url =~ m{\Ahttps://}i;
        print "Downloading clidriver from $url\n";
        my $status = _fetch($url, $archive);
        if ($status eq '0') {
            verify_sha256($archive, $config->{sha256});
            _store_in_cache($cached, $archive) if defined $cached;
            return;
        }
        warn "Download failed from $url ($status).\n";
        unlink $archive if -e $archive;
    }
    die "Could not download clidriver; use IBM_DB_INSTALLER_URL for an offline archive.\n";
}

# Returns true when a matching driver is already installed. A managed
# directory that is stale or incomplete is removed so it can be replaced.
sub check_existing {
    my ($config, $dest, $os) = @_;
    die "Install destination is a symbolic link: $dest.\n" if -l $dest;
    return 0 unless -e $dest;
    die "Install destination is not a directory: $dest.\n" unless -d $dest;
    opendir my $dh, $dest or die "Cannot inspect $dest: $!\n";
    my @entries = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
    closedir $dh or die "Cannot close $dest: $!\n";
    return 0 unless @entries;

    my $metadata = File::Spec->catfile($dest, '.dbd-db2-clidriver');
    die "Refusing to replace nonempty driver directory $dest; use a clean build directory.\n"
        unless -f $metadata && !-l $metadata;
    my $previous = eval { _read_config($metadata) };
    if ($previous
        && !grep({ ($previous->{$_} || '') ne ($config->{$_} || '') } qw(source version path sha256))
        && eval { _validate_home($dest, $os); 1 }) {
        return 1;
    }
    print "Replacing previously installed clidriver in $dest.\n";
    rmtree($dest);
    return 0;
}

sub install_clidriver {
    my ($config_path, $dest, $os) = @_;
    my $config = _read_config($config_path);
    die "Invalid clidriver installer source.\n"
        unless defined $config->{source}
            && ($config->{source} eq 'download' || $config->{source} eq 'installer-url');
    die "Invalid clidriver version in installer configuration.\n"
        unless defined $config->{version} && $config->{version} =~ /\A(?:v\d+\.\d+\.\d+|unknown)\z/;
    print "Clidriver version: $config->{version}\n";
    print "Clidriver source: $config->{source}\n";
    print "Clidriver install directory: $dest\n";
    if (check_existing($config, $dest, $os)) {
        my $metadata = File::Spec->catfile($dest, '.dbd-db2-clidriver');
        utime time, time, $metadata or die "Cannot update $metadata: $!\n";
        print "Using previously installed clidriver.\n";
        return;
    }

    my ($volume, $dirs) = (File::Spec->splitpath($dest))[0, 1];
    my $parent = File::Spec->catpath($volume, $dirs, '');
    die "Clidriver parent directory does not exist: $parent.\n" unless -d $parent;
    my $work = tempdir('.dbd-db2-clidriver-XXXXXXXX', DIR => $parent, CLEANUP => 1);
    my $archive;
    if ($config->{source} eq 'download') {
        $archive = File::Spec->catfile($work, $config->{archive});
        _download($config, $archive);
    }
    else {
        $archive = $config->{path};
        die "Local clidriver archive is missing: $archive.\n" unless defined $archive && -f $archive;
        verify_sha256($archive, $config->{sha256}) if $config->{sha256};
    }
    my $home = extract_clidriver($archive, $work, $os);
    _validate_home($home, $os);
    my %metadata = %$config;
    delete $metadata{cache};    # a local build setting, not part of the driver's identity
    write_config(File::Spec->catfile($home, '.dbd-db2-clidriver'), \%metadata);
    if (-d $dest) {
        rmdir $dest or die "Cannot replace nonempty driver directory $dest: $!\n";
    }
    rename $home, $dest or die "Cannot install clidriver in $dest: $!\n";
    print "Installed clidriver in $dest.\n";
    _warn_missing_libraries($dest, $os);
}

# The IBM driver needs system libraries (such as libxml2.so.2) that some
# newer distributions no longer provide; say so now rather than at load time.
sub _warn_missing_libraries {
    my ($home, $os) = @_;
    return unless $os eq 'linux';
    my $library = File::Spec->catfile($home, 'lib', 'libdb2.so');
    open my $fh, '<', $library or return;
    binmode $fh;
    read($fh, my $magic, 4);
    close $fh;
    return unless defined $magic && $magic eq "\x7fELF";
    open my $ldd, '-|', @ldd_command, $library or return;
    my @missing = map { /\A\s*(\S+) => not found/ ? $1 : () } <$ldd>;
    close $ldd;
    return unless @missing;
    warn "Warning: the clidriver needs system libraries that are not installed: "
        . join(', ', @missing) . ".\nInstall them (for example the libxml2 and "
        . "libpam packages) before loading DBD::DB2.\n";
}

1;
