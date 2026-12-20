#!/usr/bin/perl
use strict;
use warnings;
use DynaLoader;

my $dylib_path = $ARGV[0] or die "Usage: $0 <path-to-dylib> [entry-symbol]\n";
my $symbol_name = $ARGV[1] || "vinyl_media_bridge_run";
my $libref = DynaLoader::dl_load_file($dylib_path, 0)
    or die "dl_load_file failed: " . DynaLoader::dl_error() . "\n";

my $sym = DynaLoader::dl_find_symbol($libref, $symbol_name)
    or die "dl_find_symbol($symbol_name) failed: " . DynaLoader::dl_error() . "\n";

# Call void fn(void) cleanly via minimal XS install using Perl's internal XSUB trampoline?
# Wait: DynaLoader::dl_install_xsub passes (pTHX_ CV* cv), which ignores extra args on arm64/x86_64 C ABI!
# Better yet, let's check both or pass a constructor / XS-safe entry!
DynaLoader::dl_install_xsub("VinylBridge::run", $sym);
VinylBridge::run();
