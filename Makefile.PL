
#   engn/perldb2/Makefile.PL, engn_perldb2, db2_v82fp9, 1.11 04/09/14 10:47:41
#
#   Copyright (c) 1995-2004 International Business Machines Corp.
#
#!/usr/local/bin/perl -sw

use ExtUtils::MakeMaker qw(&WriteMakefile $Verbose );
use Getopt::Std;
use Config;
use FindBin;
use File::Path qw(mkpath);
use File::Spec;
use lib "$FindBin::Bin/inc";
use DBD::DB2::ClidriverConfig qw(resolve_clidriver_config resolve_download_source);
#require 'flush.pl';

use DBI::DBD;        # The DBI must be installed before we can build a DBD

my %opts = (
    'NAME'         => 'DBD::DB2',
    'VERSION_FROM' => 'DB2.pm',
    'LICENSE'      => 'apache_2_0',
    ($] ge '5.005')
       ? ( 'AUTHOR' => 'DB2 Perl (db2perl@ca.ibm.com)',
           'ABSTRACT' => 'Perl driver for IBM DB2 Universal Database', )
       : (),
    ( $Config{archname} =~ /-object\b/i )
       ? ( 'CAPI' => 'TRUE', )
       : (),
    'OBJECT'       => '$(O_FILES)',
    'PREREQ_PM'    => { 'DBI' => '1.41' },
    'CONFIGURE_REQUIRES' => {
        'ExtUtils::MakeMaker' => '6.63',
        'DBI' => '1.41',
        'Archive::Tar' => 0,
        'Digest::SHA' => 0,
        'IO::Uncompress::Gunzip' => 0,
        'IO::Uncompress::Unzip' => 0,
    },
    'BUILD_REQUIRES' => { 'Test::More' => 0, 'IO::Compress::Zip' => 0 },
);

# --- Introduction

print "\nConfiguring DBD::DB2...\n";
print "Remember to actually read the README and CAVEATS files!\n\n";

# --- Operating system

my $os = $^O;

# --- Where is DB2 installed...

my $clidriver = resolve_clidriver_config(\@ARGV, \%ENV);
print "Clidriver version: $clidriver->{version}\n";
if (defined $clidriver->{source}) {
  print "Clidriver source: $clidriver->{source} ($clidriver->{path})\n";
}

my $envvar = 'DB2_HOME';
my $DB2;
our $clidriver_managed = 0;
if (defined $clidriver->{source} && $clidriver->{source} eq 'db-home') {
  $envvar = 'IBM_DB_HOME/--db-home';
  $DB2 = File::Spec->rel2abs($clidriver->{path});
  $DB2 =~ s{\\}{/}g if $os eq 'MSWin32' || $os eq 'MSWin64';
  die "$envvar path contains unsupported shell metacharacters.\n"
      if $DB2 =~ /[\r\n\$"`#\\]/;
  die "$envvar ($DB2) must contain include/sqlcli.h and a lib, lib64, or lib32 directory.\n"
      unless -f "$DB2/include/sqlcli.h"
          && (-d "$DB2/lib" || -d "$DB2/lib64" || -d "$DB2/lib32");
}
elsif (!defined $clidriver->{source} && !$clidriver->{version_explicit}) {
  $DB2 = $ENV{$envvar};
}
if( !$DB2 && !defined $clidriver->{source} && !$clidriver->{version_explicit} )
{
  $envvar = 'DB2PATH';
  $DB2 = $ENV{$envvar};
}
if( !$DB2 && !defined $clidriver->{source} && !$clidriver->{version_explicit} )
{
  my ($pathsep, $path, @pathlist);

  $pathsep = $Config{'path_sep'};
  $pathsep = ':' unless $pathsep;

  $path = $ENV{'PATH'} || '';
  $path =~ s:\\:/:g if $pathsep eq ';';

  @pathlist = split /$pathsep/, $path;
  foreach $path (@pathlist)
  {
    if( lc( substr( $path, -4 ) ) eq '/bin' &&
        -f "$path/../include/sqlcli.h" )
    {
      $DB2 = substr( $path, 0, -4 );
      last;
    }
  }
}
if (!$DB2) {
  die "Managed clidriver installation is supported only on Linux x64 and Windows x64; use IBM_DB_HOME on this platform.\n"
      unless ($os eq 'linux' || $os eq 'MSWin32' || $os eq 'MSWin64')
          && $Config{ptrsize} == 8 && $Config{archname} =~ /(?:x86_64|amd64|x64)/i;
  require DBD::DB2::ClidriverInstall;
  my %install = (
      version => $clidriver->{version},
      source  => $clidriver->{source} || 'download',
  );
  if ($install{source} eq 'installer-url') {
    $install{path} = File::Spec->rel2abs($clidriver->{path});
    die "Local clidriver archive $install{path} must be an existing .tar.gz or .zip file.\n"
        unless -f $install{path} && $install{path} =~ /\.(?:tar\.gz|zip)\z/i;
    if (defined $ENV{IBM_DB_DOWNLOAD_SHA256} && length $ENV{IBM_DB_DOWNLOAD_SHA256}) {
      die "IBM_DB_DOWNLOAD_SHA256 must contain exactly 64 hexadecimal characters.\n"
          unless $ENV{IBM_DB_DOWNLOAD_SHA256} =~ /\A[0-9a-fA-F]{64}\z/;
      $install{sha256} = lc $ENV{IBM_DB_DOWNLOAD_SHA256};
    }
  }
  else {
    my $download = resolve_download_source(
        $os, $Config{archname}, $Config{ptrsize}, $clidriver->{version},
        $ENV{IBM_DB_DOWNLOAD_SHA256});
    @install{qw(archive sha256 url1 url2)} =
        ($download->{archive}, $download->{sha256}, @{$download->{urls}});
    print "Clidriver source: download ($install{url1})\n";
  }
  my $archlib = 'blib/arch';
  for my $arg (@ARGV) {
    $archlib = $1 if $arg =~ /\AINST_ARCHLIB=(.+)\z/;
  }
  $DB2 = File::Spec->rel2abs(File::Spec->catdir($archlib, 'auto', 'DBD', 'DB2', 'clidriver'));
  $DB2 =~ s{\\}{/}g if $os eq 'MSWin32' || $os eq 'MSWin64';
  die "Clidriver build path contains unsupported shell metacharacters or whitespace in INST_ARCHLIB.\n"
      if $DB2 =~ /[\r\n\$"`#\\]/ || $archlib =~ /\s/;
  DBD::DB2::ClidriverInstall::check_existing(\%install, $DB2, $os);
  mkpath($DB2) unless -d $DB2;
  mkpath('blib') unless -d 'blib';
  DBD::DB2::ClidriverInstall::write_config('blib/clidriver-config', \%install);
  $clidriver_managed = 1;
  $envvar = 'clidriver install directory';
  print qq(Clidriver install directory: "$DB2"\n);
}
$DB2 =~ s:\\:/:g if $os eq 'MSWin32' || $os eq 'MSWin64' || $os eq 'os2';
$DB2 =~ s/"//g;
die "DB2_HOME environment variable must be set to installed location of DB2.\n"
    unless $DB2;
die "$envvar environment variable ($DB2) not valid.\n" unless -d $DB2;

print qq(Using DB2 in "$DB2"\n);

# --- Setup include paths and libraries
# $opts{INC} .= qq( -I"$DB2/include" -I"$Config{sitearchexp}/auto/DBI" );
# $opts{INC} .= qq(-I"$Config{installarchlib}/auto/DBI" ) if $Config{installarchlib};
# $opts{INC} .= qq(-I"$Config{installvendorarch}/auto/DBI" ) if $Config{installvendorarch};
# $opts{INC} .= qq(-I"$Config{installsitearch}/auto/DBI" ) if $Config{installsitearch};

# DBI migth be installed anywhere in @INC, not just the compiled-in
# site/vendor/core directories. So instead of trying to guess the header
# files are based on various %Config values, just ask DBI::DBD
my $dbd_dbi_arch_dir = dbd_dbi_arch_dir(); 
$opts{INC} .= qq( -I"$DB2/include" -I"$dbd_dbi_arch_dir");
$opts{dynamic_lib} = { OTHERLDFLAGS => '$(COMPOBJS) '};
if ($clidriver_managed) {
  if ($os eq 'linux') {
    $opts{dynamic_lib}{OTHERLDFLAGS} .= qq(-L"$DB2/lib" -ldb2 )
        . q(-Wl,-rpath,'$$ORIGIN/clidriver/lib');
  }
  else {
    $opts{dynamic_lib}{OTHERLDFLAGS} .= qq("$DB2/lib/db2cli64.lib" "$DB2/lib/db2app64.lib");
  }
}

# libraries required to build DBD::DB2 driver
if ($clidriver_managed)
{
  $sysliblist = '';
}
elsif (defined $clidriver->{source} && $os eq 'linux' && $DB2 =~ /\s/)
{
  my ($libdir) = grep { -d $_ } map { "$DB2/$_" } qw(lib64 lib lib32);
  die "$envvar ($DB2) does not contain libdb2.so.\n" unless -f "$libdir/libdb2.so";
  $opts{dynamic_lib}{OTHERLDFLAGS} .= qq(-L"$libdir" -ldb2 -Wl,-rpath,"$libdir");
  $sysliblist = '';
}
elsif( $os eq 'MSWin32' || $os eq 'MSWin64' || $os eq 'os2' )
{
  my $DB2LIB = defined $clidriver->{source} ? undef : $ENV{'DB2LIB'};
  if( not $DB2LIB )
  {
    if (-e "$DB2/lib64")
    {
      $DB2LIB = "$DB2/lib64";
    }
    else
    {
      if (-e "$DB2/lib")
      {
         $DB2LIB = "$DB2/lib";
      }
      else
      {
        $DB2LIB = "$DB2/lib32";
      }
    }
  }
  if (defined $clidriver->{source} && -f "$DB2LIB/db2cli64.lib" && -f "$DB2LIB/db2app64.lib") {
    $sysliblist = qq(-L"$DB2LIB" db2cli64.lib db2app64.lib);
  }
  else {
    $sysliblist = qq(-L"$DB2LIB" db2cli.lib db2api.lib);
  }
  my @libpaths = split /;/, $ENV{'LIB'};
  my $libpath;
  while( @libpaths )
  {
    ( $libpath = shift(@libpaths) ) =~ s/"//g;  # Remove quotes
    $libpath =~ s:\\:/:g;

    if( $libpath && $sysliblist !~ /-L"$libpath"/i )
    {
      $sysliblist .= qq( -L"$libpath");
    }
  }
}
else
{
  my $DB2LIB = defined $clidriver->{source} ? undef : $ENV{'DB2LIB'};
  if( not $DB2LIB )
  {
    if (-e "$DB2/lib64")
    {
      $DB2LIB = "$DB2/lib64";
    }
    else
    {
      if (-e "$DB2/lib")
      {
         $DB2LIB = "$DB2/lib";
      }
      else
      {
        $DB2LIB = "$DB2/lib32";
      }
    }
  }
      
  $sysliblist = "-L$DB2LIB -ldb2";

}

# --- Handle special cases ---
if ($os eq 'hpux')
{
  $sysliblist .= ' -lcl';
  $opts{DEFINE} .= ' +e';
}

#Defining a macro to fix the compile issue in DBD::DB2  
#which was due to change in definition of DBIc_CACHED_KIDS in DBIv1.55  
 
#if( $DBI::VERSION > 1.54 )
if( "$DBI::VERSION" ge "1.55" )
{
   $opts{DEFINE} .= ' -DDB2_CACHE_FIX ';
}

$opts{LIBS} = [ $sysliblist ];

# log key platform information to help me help you quickly
print "System: perl$] DBI$DBI::VERSION @Config{qw(myuname archname dlsrc)}\n";
print "Compiler: @Config{qw(cc optimize ccflags)}\n";
print "Includes: $opts{INC}\n";
print "Libraries: @{$opts{LIBS}}\n";
print "\n";

{
  local $ENV{'DB2_HOME'} = $DB2;
  WriteMakefile(%opts);
}

exit 0;


sub MY::post_initialize{
  return "\ndefault_target: all\n"
      . ($clidriver_managed
          ? 'CLIDRIVER_STAMP = $(INST_ARCHLIB)/auto/DBD/DB2/clidriver/.dbd-db2-clidriver' . "\n"
          : '');
}

{
  package MY;
  sub subdirs {
    my $self = shift;
    my $rules = $self->SUPER::subdirs(@_);
    if ($main::clidriver_managed) {
      die "Cannot add clidriver dependency to MakeMaker subdirectory rules.\n"
          unless $rules =~ s/^subdirs ::[ \t]*$/subdirs :: \$\(CLIDRIVER_STAMP\)/m;
    }
    return $rules;
  }
}

sub MY::postamble {
  return '' unless $clidriver_managed;
  return <<'MAKE';

clidriver_install: $(CLIDRIVER_STAMP)
$(CLIDRIVER_STAMP): blib/clidriver-config
	$(FULLPERLRUN) -Iinc inc/clidriver-install.pl "blib/clidriver-config" "$(INST_ARCHLIB)/auto/DBD/DB2/clidriver"

all :: clidriver_install
$(O_FILES) : $(CLIDRIVER_STAMP)
MAKE
}

__END__
