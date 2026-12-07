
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
use lib "$FindBin::Bin/inc";
use DBD::DB2::ClidriverConfig qw(
    resolve_clidriver_config build_install_plan validate_db_home
    managed_destination checksum_override);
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
my $explicit_source = defined $clidriver->{source};
my $managed = 0;
my $DB2;

if ($explicit_source && $clidriver->{source} eq 'db-home') {
  $DB2 = validate_db_home($clidriver->{path}, $os);
  print "Clidriver version: $clidriver->{version}\n";
  print "Clidriver source: db-home ($DB2)\n";
}
elsif (!$explicit_source && !$clidriver->{version_explicit}) {
  $DB2 = find_installed_db2();
}

if (!$DB2) {
  my $plan = build_install_plan($clidriver, \%ENV, $os, $Config{archname}, $Config{ptrsize});
  $DB2 = managed_destination(\@ARGV, $os);
  print "Clidriver version: $plan->{version}\n";
  print "Clidriver source: $plan->{source} (", ($plan->{url1} || $plan->{path}), ")\n";
  print "Clidriver checksum override: IBM_DB_DOWNLOAD_SHA256\n"
      if defined checksum_override(\%ENV);
  print qq(Clidriver install directory: "$DB2"\n);

  require DBD::DB2::ClidriverInstall;
  DBD::DB2::ClidriverInstall::check_existing($plan, $DB2, $os);
  mkpath($DB2) unless -d $DB2;
  mkpath('blib') unless -d 'blib';
  DBD::DB2::ClidriverInstall::write_config('blib/clidriver-config', $plan);
  $managed = 1;
}

print qq(Using DB2 in "$DB2"\n);

# Existing-client discovery: DB2_HOME, DB2PATH, then a PATH entry whose
# parent holds include/sqlcli.h. Returns the path, or nothing if none is found.
sub find_installed_db2 {
  my $name = 'DB2_HOME';
  my $home = $ENV{$name};
  if (!$home) {
    $name = 'DB2PATH';
    $home = $ENV{$name};
  }
  if (!$home) {
    my $pathsep = $Config{'path_sep'} || ':';
    my $path = $ENV{'PATH'} || '';
    $path =~ s:\\:/:g if $pathsep eq ';';
    foreach my $dir (split /$pathsep/, $path) {
      if (lc(substr($dir, -4)) eq '/bin' && -f "$dir/../include/sqlcli.h") {
        $home = substr($dir, 0, -4);
        $name = 'PATH';
        last;
      }
    }
  }
  return unless $home;
  $home =~ s:\\:/:g if $os eq 'MSWin32' || $os eq 'MSWin64' || $os eq 'os2';
  $home =~ s/"//g;
  die "$name ($home) is not a valid DB2 installation directory.\n" unless -d $home;
  return $home;
}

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
if ($os eq 'linux' && ($managed || $explicit_source)) {
  # Link directly (no MakeMaker library probe, which cannot see a driver that is
  # installed during make) and record where to find it at run time.
  my ($libdir) = $managed ? "$DB2/lib"
      : grep { -d $_ } map { "$DB2/$_" } qw(lib64 lib lib32);
  die "$DB2 does not contain libdb2.so.\n" unless $managed || -f "$libdir/libdb2.so";
  my $rpath = $managed ? q('$$ORIGIN/clidriver/lib') : qq("$libdir");
  $opts{dynamic_lib}{OTHERLDFLAGS} .= qq(-L"$libdir" -ldb2 -Wl,-rpath,$rpath);
  $sysliblist = '';
}
elsif ($managed) {
  $opts{dynamic_lib}{OTHERLDFLAGS} .= qq("$DB2/lib/db2cli64.lib" "$DB2/lib/db2app64.lib");
  $sysliblist = '';
}
elsif( $os eq 'MSWin32' || $os eq 'MSWin64' || $os eq 'os2' )
{
  my $DB2LIB = $explicit_source ? undef : $ENV{'DB2LIB'};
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
  if ($explicit_source && -f "$DB2LIB/db2cli64.lib" && -f "$DB2LIB/db2app64.lib") {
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
  my $DB2LIB = $explicit_source ? undef : $ENV{'DB2LIB'};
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


# When the driver is installed during make, its stamp file orders the install
# before every compile, including the nested Constants build.
{
  package MY;

  sub post_initialize {
    return "\ndefault_target: all\n"
        . ($managed
            ? 'CLIDRIVER_STAMP = $(INST_ARCHLIB)/auto/DBD/DB2/clidriver/.dbd-db2-clidriver' . "\n"
            : '');
  }

  sub subdirs {
    my $self = shift;
    my $rules = $self->SUPER::subdirs(@_);
    if ($managed) {
      die "Cannot add clidriver dependency to MakeMaker subdirectory rules.\n"
          unless $rules =~ s/^subdirs ::[ \t]*$/subdirs :: \$\(CLIDRIVER_STAMP\)/m;
    }
    return $rules;
  }

  sub postamble {
    return '' unless $managed;
    return <<'MAKE';

clidriver_install: $(CLIDRIVER_STAMP)
$(CLIDRIVER_STAMP): blib/clidriver-config
	$(FULLPERLRUN) -Iinc inc/clidriver-install.pl "blib/clidriver-config" "$(INST_ARCHLIB)/auto/DBD/DB2/clidriver"

all :: clidriver_install
$(O_FILES) : $(CLIDRIVER_STAMP)
MAKE
  }
}

__END__
