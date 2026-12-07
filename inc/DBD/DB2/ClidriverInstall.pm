package DBD::DB2::ClidriverInstall;

use strict;
use warnings;
use Exporter 'import';
use File::Spec;
use File::Temp qw(tempdir);
use DBD::DB2::ClidriverArchive qw(extract_clidriver verify_sha256);

our @EXPORT_OK = qw(write_config check_existing install_clidriver);
our @curl_command = ('curl');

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

sub _download {
    my ($config, $archive) = @_;
    for my $key (qw(url1 url2)) {
        my $url = $config->{$key};
        next unless defined $url && length $url;
        die "Download URL must use HTTPS.\n" unless $url =~ m{\Ahttps://}i;
        print "Downloading clidriver from $url\n";
        my $status = system(@curl_command, '--fail', '--location', '--silent', '--show-error',
            '--proto', '=https', '--proto-redir', '=https', '--connect-timeout', '30',
            '--max-time', '1800', '--output', $archive, $url);
        if ($status == -1) {
            die "Cannot run curl: $!; install curl or use IBM_DB_INSTALLER_URL.\n";
        }
        if ($status == 0) {
            verify_sha256($archive, $config->{sha256});
            return;
        }
        warn "Download failed from $url (status $status).\n";
        unlink $archive if -e $archive;
    }
    die "Could not download clidriver; use IBM_DB_INSTALLER_URL for an offline archive.\n";
}

sub check_existing {
    my ($config, $dest, $os) = @_;
    die "Install destination is a symbolic link: $dest.\n" if -l $dest;
    if (-e $dest) {
        die "Install destination is not a directory: $dest.\n" unless -d $dest;
        opendir my $dh, $dest or die "Cannot inspect $dest: $!\n";
        my @entries = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh or die "Cannot close $dest: $!\n";
        if (@entries) {
            my $metadata = File::Spec->catfile($dest, '.dbd-db2-clidriver');
            die "Refusing to replace nonempty driver directory $dest; use a clean build directory.\n"
                unless -f $metadata && !-l $metadata;
            my $previous = _read_config($metadata);
            for my $key (qw(source version path sha256)) {
                die "Clidriver configuration changed; run make clean and configure again.\n"
                    if ($previous->{$key} || '') ne ($config->{$key} || '');
            }
            _validate_home($dest, $os);
            return 1;
        }
    }
    return 0;
}

sub install_clidriver {
    my ($config_path, $dest, $os) = @_;
    my $config = _read_config($config_path);
    die "Invalid clidriver installer source.\n"
        unless defined $config->{source}
            && ($config->{source} eq 'download' || $config->{source} eq 'installer-url');
    die "Invalid clidriver version in installer configuration.\n"
        unless defined $config->{version} && $config->{version} =~ /\Av\d+\.\d+\.\d+\z/;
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
    write_config(File::Spec->catfile($home, '.dbd-db2-clidriver'), $config);
    if (-d $dest) {
        rmdir $dest or die "Cannot replace nonempty driver directory $dest: $!\n";
    }
    rename $home, $dest or die "Cannot install clidriver in $dest: $!\n";
    print "Installed clidriver in $dest.\n";
}

1;
