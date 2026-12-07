package DBD::DB2::ClidriverArchive;

use strict;
use warnings;
use Archive::Tar::File;
use Digest::SHA;
use Exporter 'import';
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use File::Spec;
use IO::Uncompress::Gunzip;
use IO::Uncompress::Unzip;

our @EXPORT_OK = qw(extract_clidriver verify_sha256);

my $max_file_size = 2 * 1024 * 1024 * 1024;
my $max_total_size = 4 * 1024 * 1024 * 1024;
my $max_entries = 100000;

sub verify_sha256 {
    my ($path, $expected) = @_;
    die "Invalid SHA-256 checksum.\n"
        unless defined $expected && $expected =~ /\A[0-9a-fA-F]{64}\z/;
    open my $fh, '<', $path or die "Cannot open archive $path: $!\n";
    binmode $fh;
    my $sha = Digest::SHA->new(256);
    $sha->addfile($fh);
    close $fh or die "Cannot close archive $path: $!\n";
    my $actual = $sha->hexdigest;
    die "SHA-256 mismatch for $path: expected $expected, got $actual.\n"
        unless $actual eq lc $expected;
    return 1;
}

sub _parts {
    my ($name) = @_;
    die "Unsafe archive path.\n"
        unless defined $name && length $name && $name !~ /[\x00-\x1f\\]/
            && $name !~ m{\A/} && $name !~ /\A[A-Za-z]:/;
    my @parts = grep { length && $_ ne '.' } split m{/+}, $name;
    die "Unsafe archive path '$name'.\n"
        unless @parts && $parts[0] eq 'clidriver'
            && !grep { $_ eq '..' || /:/ } @parts;
    return @parts;
}

sub _target {
    my ($root, $name) = @_;
    my @parts = _parts($name);
    my $path = $root;
    for my $i (0 .. $#parts - 1) {
        $path = File::Spec->catdir($path, $parts[$i]);
        die "Archive path traverses a symbolic link: $name.\n" if -l $path;
        if (!-d $path) {
            mkdir $path, 0755 or die "Cannot create $path: $!\n";
        }
    }
    return File::Spec->catfile($path, $parts[-1]);
}

sub _directory {
    my ($path) = @_;
    die "Archive directory is a symbolic link: $path.\n" if -l $path;
    return if -d $path;
    mkdir $path, 0755 or die "Cannot create $path: $!\n";
}

sub _file {
    my ($path, $mode) = @_;
    sysopen my $fh, $path, O_WRONLY | O_CREAT | O_EXCL, ($mode & 0777) | 0600
        or die "Cannot create archive file $path: $!\n";
    binmode $fh;
    return $fh;
}

sub _read_exact {
    my ($stream, $size) = @_;
    my $data = '';
    while (length $data < $size) {
        my $n = $stream->read(my $chunk, $size - length $data);
        die "Invalid or truncated archive.\n" unless defined $n && $n > 0;
        $data .= $chunk;
    }
    return $data;
}

sub _copy_exact {
    my ($stream, $fh, $size) = @_;
    while ($size > 0) {
        my $chunk = _read_exact($stream, $size > 65536 ? 65536 : $size);
        print {$fh} $chunk or die "Cannot write extracted file: $!\n";
        $size -= length $chunk;
    }
}

sub _pax {
    my ($data) = @_;
    my %values;
    while (length $data) {
        die "Invalid PAX archive metadata.\n"
            unless $data =~ /\A([1-9]\d*) /;
        my $length = $1;
        die "Invalid PAX archive metadata length.\n"
            if $length > length($data) || $length > 1048576;
        my $record = substr($data, 0, $length, '');
        die "Invalid PAX archive metadata record.\n"
            unless $record =~ /\A\d+ ([A-Za-z]+)=(.*)\n\z/s;
        my ($key, $value) = ($1, $2);
        die "Unsupported PAX archive attribute '$key'.\n"
            unless $key =~ /\A(?:path|linkpath|size|mtime|atime|ctime|uid|gid|uname|gname)\z/;
        die "Duplicate PAX archive attribute '$key'.\n" if exists $values{$key};
        $values{$key} = $value;
    }
    return \%values;
}

sub _extract_tar {
    my ($archive, $root) = @_;
    my $gz = IO::Uncompress::Gunzip->new($archive, Strict => 1)
        or die "Cannot read gzip archive $archive: $IO::Uncompress::Gunzip::GunzipError\n";
    my ($total, $count, $pax) = (0, 0);
    while (1) {
        my $header = _read_exact($gz, 512);
        if ($header eq "\0" x 512) {
            die "PAX archive metadata has no following entry.\n" if $pax;
            die "Invalid tar end marker.\n" unless _read_exact($gz, 512) eq "\0" x 512;
            while (1) {
                my $n = $gz->read(my $tail, 65536);
                die "Invalid gzip archive: $IO::Uncompress::Gunzip::GunzipError\n"
                    unless defined $n && $n >= 0;
                last unless $n;
                die "Unexpected data after tar end marker.\n" if $tail =~ /[^\0]/;
            }
            last;
        }
        die "Too many archive entries.\n" if ++$count > $max_entries;
        my $entry = Archive::Tar::File->new(chunk => $header);
        die "Invalid tar header.\n" unless $entry && $entry->validate;
        my $size = $entry->size;
        die "Invalid or oversized tar entry.\n"
            unless defined $size && $size =~ /\A\d+\z/ && $size <= $max_file_size;
        if ($entry->type eq 'x') {
            die "Duplicate or oversized PAX archive metadata.\n"
                if $pax || $size > 1048576;
            $pax = _pax(_read_exact($gz, $size));
            _read_exact($gz, (512 - $size % 512) % 512);
            next;
        }
        $size = $pax->{size} if $pax && exists $pax->{size};
        die "Invalid or oversized PAX entry size.\n"
            unless defined $size && $size =~ /\A\d+\z/ && $size <= $max_file_size;
        $total += $size;
        die "Archive is too large.\n" if $total > $max_total_size;
        my $name = $pax && exists $pax->{path} ? $pax->{path} : $entry->full_path;
        my $path = _target($root, $name);
        if ($entry->is_dir) {
            die "Invalid directory size in archive.\n" if $size;
            _directory($path);
        }
        elsif ($entry->is_file) {
            my $fh = _file($path, $entry->mode);
            _copy_exact($gz, $fh, $size);
            close $fh or die "Cannot close extracted file $path: $!\n";
            _read_exact($gz, (512 - $size % 512) % 512);
        }
        elsif ($entry->is_symlink) {
            die "Invalid symbolic link size in archive.\n" if $size;
            my $link = $pax && exists $pax->{linkpath} ? $pax->{linkpath} : $entry->linkname;
            die "Unsafe symbolic link in archive: $name.\n"
                unless defined $link && length $link
                    && $link !~ m{\A/} && $link !~ /[\x00-\x1f\\:]/
                    && !grep { $_ eq '..' } split m{/}, $link;
            symlink $link, $path or die "Cannot create symbolic link $path: $!\n";
        }
        else {
            die "Unsupported archive entry type for $name.\n";
        }
        $pax = undef;
    }
    $gz->close or die "Cannot finish reading $archive.\n";
}

sub _extract_zip {
    my ($archive, $root) = @_;
    my $zip = IO::Uncompress::Unzip->new($archive, Strict => 1)
        or die "Cannot read zip archive $archive: $IO::Uncompress::Unzip::UnzipError\n";
    my ($total, $count) = (0, 0);
    while (1) {
        die "Too many archive entries.\n" if ++$count > $max_entries;
        my $name = $zip->getHeaderInfo->{Name};
        my $path = _target($root, $name);
        if ($name =~ m{/\z}) {
            my $n = $zip->read(my $data, 1);
            die "Invalid zip directory entry for $name.\n"
                unless defined $n && $n == 0;
            _directory($path);
        }
        else {
            my $fh = _file($path, 0644);
            my $size = 0;
            while (1) {
                my $n = $zip->read(my $data, 65536);
                die "Invalid zip archive: $IO::Uncompress::Unzip::UnzipError\n"
                    unless defined $n && $n >= 0;
                last unless $n;
                $size += $n;
                $total += $n;
                die "Archive is too large.\n"
                    if $size > $max_file_size || $total > $max_total_size;
                print {$fh} $data or die "Cannot write extracted file: $!\n";
            }
            close $fh or die "Cannot close extracted file $path: $!\n";
        }
        my $next = $zip->nextStream;
        die "Invalid zip archive: $IO::Uncompress::Unzip::UnzipError\n"
            unless defined $next && $next >= 0;
        last unless $next;
    }
    $zip->close or die "Cannot finish reading $archive.\n";
}

sub extract_clidriver {
    my ($archive, $root, $os) = @_;
    die "Archive $archive does not exist or is not a regular file.\n" unless -f $archive;
    die "Extraction directory $root must be an existing directory.\n" unless -d $root && !-l $root;
    if ($archive =~ /\.tar\.gz\z/i) {
        _extract_tar($archive, $root);
    }
    elsif ($archive =~ /\.zip\z/i) {
        _extract_zip($archive, $root);
    }
    else {
        die "Archive $archive must be a .tar.gz or .zip file.\n";
    }
    my $home = File::Spec->catdir($root, 'clidriver');
    die "Archive must contain clidriver/include/sqlcli.h and clidriver/lib.\n"
        unless -f File::Spec->catfile($home, 'include', 'sqlcli.h')
            && -d File::Spec->catdir($home, 'lib');
    return $home;
}

1;
