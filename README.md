# perl_DBD-DB2

[![CPAN Version](https://img.shields.io/cpan/v/DBD-DB2.svg?style=flat-square)](https://metacpan.org/pod/DBD::DB2)
[![Perl Version](https://img.shields.io/badge/perl-5.8%2B-blue.svg?style=flat-square)](https://www.perl.org/)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg?style=flat-square)](LICENSE)
[![GitHub](https://img.shields.io/badge/github-ibmdb%2Fperl_DBD--DB2-blue.svg?style=flat-square)](https://github.com/ibmdb/perl_DBD-DB2)
[![Build Status](https://img.shields.io/badge/status-maintained-brightgreen.svg?style=flat-square)](https://github.com/ibmdb/perl_DBD-DB2)

Perl database interface for **IBM DB2 for z/OS**, **DB2 for Linux/Unix/Windows (LUW)**, and **DB2 for i (AS/400)**.

DBD::DB2 enables Perl applications to connect to, query, and interact with IBM DB2 databases. This repository provides both source code and pre-compiled Windows binaries (DLLs for ActivePerl and Strawberry Perl) to simplify installation and avoid compilation issues with the DB2 CLI Driver.

## Quick Start

> **Windows Users (Easiest):** Use pre-compiled binaries from the `Windows_Binary` folder  
> **CPAN Users:** Run `cpanm install DBD::DB2`  
> **Developers:** Build from source (see [Installation](#installation) section)

## Prerequisite

> **Perl** version 5.8 or later (tested up to 5.40)
> Confirm by typing in command prompt:
```
perl -v
```

> **DBI Module** version 1.41 or later (Perl Database Interface)
> Install with:
```
cpanm install DBI
```

> A C compiler and `make` are required to build the XS extension. Automatic
> driver downloads use `curl` (or `HTTP::Tiny` with HTTPS support if `curl` is
> missing). `Archive::Tar`, `Digest::SHA` and `IO::Uncompress::*` are core
> modules from Perl 5.10; install them from CPAN on older Perls.

## Installation

### CLI driver (clidriver) installation

On **Linux x64** and **Windows x64**, a plain build needs no DB2 client:

```bash
perl Makefile.PL
make              # downloads and verifies the IBM CLI driver, then compiles
make test
make install      # the driver is installed with the module
```

`make` installs the driver under `$(INST_ARCHLIB)/auto/DBD/DB2/clidriver`
(`blib/arch/...` in the build tree) and writes `.dbd-db2-clidriver` there with
the version and source. Nothing is downloaded while configuring. A DB2 client
already found through `DB2_HOME`, `DB2PATH` or `PATH` is still used when you do
not select a version or source. Other platforms need an existing driver
(`IBM_DB_HOME`, or the legacy settings). Windows support is new and
experimental: CI runs the installer tests on Windows, but compiling against
IBM's Windows headers needs MSVC (MinGW fails on their SAL annotations).

| Goal | Command line | Environment |
|------|--------------|-------------|
| Pin a version (default `v12.1.4`) | `--clidriver=v11.5.9` | `IBM_DB_CLIDRIVER_VERSION` |
| Use an extracted driver directory | `--db-home=/path/to/clidriver` | `IBM_DB_HOME` |
| Use a local archive (`.tar.gz`, `.zip`) | `--installer-url=/path/to/clidriver.tar.gz` | `IBM_DB_INSTALLER_URL` |
| Forbid downloads | `--no-download` | `IBM_DB_SKIP_CLIDRIVER_DOWNLOAD=1` |
| Verify a custom archive/version | | `IBM_DB_DOWNLOAD_SHA256=<64 hex digits>` |
| Reuse downloads between builds | | `IBM_DB_CACHE_DIR=/path/to/cache` |

On Linux the IBM driver also needs the system libraries `libxml2.so.2` and
`libpam.so.0`. Some newer distributions (for example Ubuntu 26.04) ship only a
newer libxml2; install a compatibility package. The installer warns if a
library is missing.

Examples:

```bash
perl Makefile.PL --clidriver=v11.5.9                 # pinned download
export IBM_DB_INSTALLER_URL=/path/to/clidriver.tar.gz   # offline: a file path, not a URL
perl Makefile.PL --no-download
export IBM_DB_HOME=/opt/clidriver                    # extracted directory (include/ and lib/)
perl Makefile.PL
```

Rules:

- **Precedence:** command line beats environment. `--db-home` and `--installer-url`
  cannot be combined. If both environment sources are set, `IBM_DB_HOME` wins.
  Empty environment variables are ignored.
- **Offline:** `--no-download` / `IBM_DB_SKIP_CLIDRIVER_DOWNLOAD=1` fails unless a
  home or archive is given. An invalid home or archive is an error; it never
  falls back to a download or another client.
- **Versions:** `v11.5.9`, `v12.1.2` and `v12.1.4` have built-in SHA-256 pins; other
  versions need `IBM_DB_DOWNLOAD_SHA256`. A bare `11.5.9` is accepted. Local sources
  have version `unknown` unless you pass `--clidriver`.
- **Changing options:** run `perl Makefile.PL` again; a managed driver installed
  by an earlier configuration is replaced. Directories not created by this
  installer are never overwritten.
- **Build path:** managed builds reject shell metacharacters in the build path
  and whitespace in `INST_ARCHLIB` (pass it to `perl Makefile.PL`, not to `make`).

Integrity: downloads use HTTPS only and must match the pinned SHA-256 before
extraction; a mismatch fails the build. IBM does not publish checksum files, so
the default (`v12.1.4`) pins match go_ibm_db and the other pins were computed from
IBM's HTTPS archives. Archives are extracted safely (no path traversal, no unsafe
links).

### Windows - Using Pre-Compiled Binaries (Recommended for Beginners)

> Pre-compiled DBD::DB2 DLLs are provided in the `Windows_Binary` folder to avoid compilation issues with the CLI Driver.

#### Steps:

1. **Locate your Perl installation:**
   ```cmd
   perl -v
   ```

2. **Download the appropriate binary from `Windows_Binary` folder:**
   - Choose folder matching your Perl distribution (ActivePerl or Strawberry Perl)
   - Select version matching your Perl version

3. **Copy files to Perl library directory:**
   ```cmd
   copy DB2.dll "C:\Perl\site\lib\auto\DBD\DB2\"
   copy DB2.pm  "C:\Perl\site\lib\DBD\"
   ```
   *(Adjust path based on your Perl installation)*

4. **Verify installation:**
   ```perl
   perl -e "use DBD::DB2; print qq{Success\n};"
   ```

### Windows - Building from Source

> **Prerequisites:** MSVC or MinGW C++ Compiler must be installed. On Windows x64
> `nmake` downloads the CLI driver automatically (see [clidriver installation](#cli-driver-clidriver-installation)).

1. Navigate to the repository directory:
   ```cmd
   cd path\to\perl_DBD-DB2
   ```

2. Run build commands:
   ```cmd
   perl Makefile.PL
   nmake
   nmake test
   nmake install
   ```

### Linux/Unix

```bash
perl Makefile.PL
make
make test
make install
```

#### For Non-Root Installation (Recommended):

```bash
perl Makefile.PL PREFIX=~/lib/perl5
make
make test
make install
```

### AIX

> **Prerequisites:** Perl 5.8+, DB2 CLI v10.5+, xlccmp 13.1.3+

1. **Extract required files to `/tmp/perl`:**
   ```bash
   mkdir -p /tmp/perl
   cd /tmp/perl
   # Extract: v10.5fp11_aix64_odbc_cli_32.tar, DBI-1.643.tar, DBD-DB2-<version>.tar
   ```

2. **Install DBI module:**
   ```bash
   cd DBI-1.643
   perl Makefile.PL
   make
   make test
   make install
   ```

3. **Install DBD::DB2:**
   ```bash
   cd ../DBD-DB2-<version>
   export DB2_HOME=/tmp/perl/odbc_cli_32/clidriver
   export PERL5LIB=/usr/opt/perl5/lib/site_perl/5.28.1/aix-thread-multi:$DB2_HOME/perl:$(pwd)/tests:$(pwd)/Constants
   
   perl Makefile.PL
   make
   make test
   make install
   ```

## Testing Your Installation

> Set `DB2_USER` and `DB2_PASSWD` as environment variables. Configuration can also be provided in `tests/connection.pl`.
> The integration suite drops and recreates tables and may stop a local DB2
> instance. Run it only against an isolated test instance.

CI (`.github/workflows/ci.yml`, job `db2-integration`) runs the legacy suite
against a disposable Db2 Community container. Run **Mirror the Db2 image** once
(`db2-container.yml`) to cache the image on ghcr.io; otherwise CI pulls it from
IBM's registry. The tests that need a local Db2 command line, a second host or
extra operating system users (`perld061`, `perld062`, `perld084`,
`perld_trusted_context`) are skipped there.

### With Connection Configuration:

1. **Edit `tests/connection.pl`:**
   ```perl
   $USERID="your_db2_username";
   $PASSWORD="your_db2_password";
   $PORT=50000;
   $HOSTNAME="your_db_server";
   $DATABASE="your_database_name";
   $PROTOCOL="TCPIP";
   ```

2. **Run test suite** (the legacy scripts load `connection.pl` from the current directory):
   ```bash
   cd tests
   PERL5LIB=../blib/lib:../blib/arch:. perl run-tests.pl
   ```

### Quick Manual Test:

Create `test_db2.pl`:
```perl
#!/usr/bin/perl
use strict;
use warnings;
use DBI;

my $dbh = DBI->connect('dbi:DB2:database=SAMPLE', 'userid', 'password')
    or die "Connection failed: $DBI::errstr";

print "Connected successfully!\n";

my $sth = $dbh->prepare("SELECT * FROM SYSCAT.TABLES FETCH FIRST 5 ROWS ONLY");
$sth->execute() or die "Query failed: $DBI::errstr";

while (my $row = $sth->fetchrow_hashref()) {
    print "Table: ", $row->{TABNAME}, "\n";
}

$sth->finish();
$dbh->disconnect();
```

Run with:
```bash
perl test_db2.pl
```

## Troubleshooting

| Issue | Solution |
|-------|----------|
| "Can't find module DBD::DB2" | Ensure DBI is installed first: `cpanm install DBI` |
| "Downloads are disabled" | Set `IBM_DB_HOME` or `IBM_DB_INSTALLER_URL` (or drop `--no-download`) |
| `libxml2.so.2: cannot open shared object file` | Install `libxml2` (or a compatibility package providing `libxml2.so.2`) |
| "SHA-256 mismatch" | Re-download the archive; for a custom version set the trusted `IBM_DB_DOWNLOAD_SHA256` |
| "Managed clidriver installation is supported only on Linux x64 and Windows x64" | Set `IBM_DB_HOME` to an existing driver |
| Compilation errors with sqlext.h | Use pre-compiled Windows binaries instead of building from source |
| Permission denied during install | Run with `sudo` or use `PREFIX=~/lib/perl5` for user-level installation |
| Test connection fails | Verify credentials in `tests/connection.pl` and ensure DB2 server is running |

#### For More Information:

- **CAVEATS** - Platform-specific solutions and workarounds
- **TESTING_GUIDE.md** - Comprehensive testing procedures
- **TEST_GAP_ANALYSIS.md** - Test coverage details

## Support & Resources

### IBM Support
- **Technical Support:** IBM DB2 service agreements
- **DB2 Documentation:** [IBM DB2 Info Center](http://publib.boulder.ibm.com/infocenter/db2help/index.jsp)
- **DB2 Perl Resources:** [IBM DB2 Perl Page](http://www.software.ibm.com/data/db2/perl)

### Community - DBI Mailing Lists

| List | Purpose |
|------|---------|
| dbi-announce@perl.org | Announcements |
| dbi-dev@perl.org | Developer discussions |
| dbi-users@perl.org | User help & questions |

**Subscribe:** Send email to `<listname>-subscribe@perl.org` or visit [lists.perl.org](http://lists.perl.org/)

### GitHub Repository
- **Project:** [GitHub: perl_DBD-DB2](https://github.com/ibmdb/perl_DBD-DB2)
- **Report Issues:** Use GitHub Issues feature

## Documentation

| File | Content |
|------|---------|
| CAVEATS | Important platform-specific information and workarounds |
| DB2.pod | Example Perl scripts for using DBD::DB2 |

## License

DBD::DB2 is licensed under the [Apache License 2.0](LICENSE). Third-party components
retain their respective licenses, and Db2 client libraries are subject to their
own license terms.

---

**Last Updated:** February 2026

For latest information, visit: [GitHub Repository](https://github.com/ibmdb/perl_DBD-DB2)