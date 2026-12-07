use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use DBD::DB2::ClidriverInstall qw(install_clidriver);

die "Usage: clidriver-install.pl CONFIG DESTINATION\n" unless @ARGV == 2;
install_clidriver($ARGV[0], $ARGV[1], $^O);
