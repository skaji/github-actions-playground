use v5.24;
use warnings;
use Test::More;
use File::Temp ();
use File::Basename qw(dirname);
use Perl::Pure::Native::Bridge ();

plan skip_all => 'Windows DLL lifetime' unless $^O eq 'MSWin32';

# Inspect the directory from a different process after its loader has exited.
my $dir = File::Temp->newdir;
my $module = $INC{'Perl/Pure/Native/Bridge.pm'};
my $lib = dirname(dirname(dirname(dirname($module))));
my $program = "$dir/loader.pl";
open my $fh, '>', $program or die "Open $program: $!";
print {$fh} <<'PERL';
use v5.24;
use warnings;
use DynaLoader ();
use Perl::Pure::Native;
my $original = \&DynaLoader::dl_load_file;
no warnings 'redefine';
local *DynaLoader::dl_load_file = sub {
    say $_[0] if $_[0] =~ /ppn-.*\.dll\z/;
    return $original->(@_);
};
my $call = Perl::Pure::Native->load(My::Images::images())->function('reverse');
die 'Unexpected result' unless $call->('abc') eq 'cba';
PERL
close $fh or die "Close $program: $!";
is system($^X, '-Ilib', 'script/perl-pure-native', '--module', 'My::Images',
    '--output-dir', "$dir/lib", 'eg/reverse.c'), 0, 'build example DLL';
open my $child, '-|', $^X, "-I$lib", '-Ilib', "-I$dir/lib", '-MMy::Images', $program
    or die "Start loader: $!";
my @paths = <$child>;
ok close($child), 'loader exited normally';
chomp @paths;
is scalar(@paths), 2, 'mapped application and bridge';
for my $path (@paths) {
    ok !-e $path, "removed $path";
    ok !-d dirname($path), 'removed the private directory';
}

done_testing;
