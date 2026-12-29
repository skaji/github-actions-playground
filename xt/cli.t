use v5.24;
use warnings;
use Test::More;
use Compress::Zlib qw(uncompress);
use File::Copy qw(copy);
use File::Temp ();
use MIME::Base64 qw(decode_base64);
use Perl::Pure::Native;
use Perl::Pure::Native::Bridge ();

my $target = eval { Perl::Pure::Native::target() };
if (!$target) {
    die $@ if $ENV{PPN_REQUIRE_BRIDGE};
    plan skip_all => $@;
}

sub run { system { $^X } $^X, @_ }

my $dir = File::Temp->newdir;
my $source = "$dir/example source.c";
copy('eg/reverse.c', $source) or die "Copy $source: $!";
my @cli = ('-Ilib', 'script/perl-pure-native', '--output-dir', "$dir/lib");
is run(@cli, '--module', 'My::Host', $source), 0, 'compile the example';
unlink $source or die "Remove $source: $!";
require "$dir/lib/My/Host.pm";
my $images = My::Host::images();
is_deeply [keys %$images], [$target], 'compile for this host only';
my $lib = Perl::Pure::Native->load($images);
is $lib->function('reverse')->('hello'), 'olleh', 'call the compiled example';

# Repackage the same library as a prebuilt image.
my $library = "$dir/prebuilt";
open my $fh, '>:raw', $library or die "Create $library: $!";
print {$fh} uncompress(decode_base64($images->{$target}[1])) or die "Write $library: $!";
close $fh or die "Close $library: $!";
is run(@cli, '--module', 'My::App::Images', '--image', "$target=$library"),
    0, 'package a prebuilt image';
unlink $library or die "Remove $library: $!";

# Put the generated module and the selected runtime into a single script.
# Use the bridge loaded by this test, including a CI override in @INC.
my $module = "$dir/lib/My/App/Images.pm";
my %files = (
    'My/App/Images.pm' => $module,
    map { $_ => $INC{$_} } qw(Perl/Pure/Native.pm Perl/Pure/Native/Bridge.pm),
);
for my $name (qw(Perl/Pure/Native/Memfd.pm Perl/Pure/Native/Windows.pm)) {
    $files{$name} = "lib/$name" if -f "lib/$name";
}
my $script = "$dir/app.pl";
open my $out, '>', $script or die "Create $script: $!";
print {$out} "use v5.24;\nBEGIN {\nmy %files;\n";
for my $name (sort keys %files) {
    open my $in, '<', $files{$name} or die "Read $files{$name}: $!";
    print {$out} "\$files{'$name'} = <<'MODULE';\n", <$in>, "\nMODULE\n";
}
print {$out} <<'APP';
    unshift @INC, sub {
        my $name = $_[1];
        return unless exists $files{$name};
        return \$files{$name};
    };
}
use My::App::Images;
use Perl::Pure::Native;
my $lib = Perl::Pure::Native->load(My::App::Images::images());
die "Unexpected output" unless $lib->function('reverse')->("A\0\xff") eq "\xff\0A";
APP
close $out or die "Close $script: $!";
unlink $module or die "Remove $module: $!";
local @ENV{qw(PERL5LIB PERLLIB)};
is run($script), 0, 'run a single-file app without the input library or module';

done_testing;
