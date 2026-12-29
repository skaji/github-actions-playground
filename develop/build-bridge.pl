use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use File::Path qw(make_path);
use File::Temp;
use POSIX ();

# Build one target at a time. No Perl headers, libperl or application code.
my $windows = $^O eq 'MSWin32';
my $darwin = $^O eq 'darwin';
die "Expected Linux, macOS or Windows\n" unless $windows || $darwin || $^O eq 'linux';
my $machine = $windows ? 'x86_64' : (POSIX::uname())[4];
my $host = $machine eq 'x86_64' ? 'amd64'
         : $machine =~ /\A(?:aarch64|arm64)\z/ ? 'arm64' : die "Unknown host CPU\n";
my $arch = shift // $host;
die "Usage: $0 [amd64|arm64]\n" unless !@ARGV && $arch =~ /\A(?:amd64|arm64)\z/;
die "Expected Windows AMD64\n" if $windows && $arch ne 'amd64';
my $cpu = $arch eq 'amd64' ? 'x86_64' : $darwin ? 'arm64' : 'aarch64';
my $prefix = !$darwin && $arch ne $host ? "$cpu-linux-gnu-" : '';
my $cc = $ENV{CC} // ($windows || $prefix ? $prefix . 'gcc' : 'cc');
my $dir = File::Temp->newdir;
my $target = $windows ? 'windows-amd64' : "$^O-$arch";
make_path('native-build');

my sub run (@args) {
    system(@args) == 0 or die "Failed: @args\n";
}

my sub capture (@args) {
    open my $fh, '-|', @args or die "Run @args: $!";
    local $/;
    my $out = <$fh>;
    close $fh or die "Failed: @args\n";
    return $out;
}

my sub check_exports (@names) {
    my $expected = join ' ', map { "bridge_v1_$_" } qw(multi multi_wide single single_wide);
    die "Unexpected exports: @names" unless join(' ', sort @names) eq $expected;
}

my sub inspect ($path) {
    my $imports;
    if ($windows) {
        my $info = capture('objdump', '-p', $path);
        my @dll = $info =~ /DLL Name:\s+(\S+)/g;
        die "Unexpected DLL imports: @dll" unless @dll == 1 && lc $dll[0] eq 'kernel32.dll';
        die "Expected AMD64 DLL" unless $info =~ /file format pei-x86-64/;
        # Binutils versions differ in the ordinal, hint and RVA columns.
        check_exports($info =~ /\b(bridge_v1_\w+)\s*$/mg);
        say "$path: " . (-s $path) . " bytes, imports @dll";
        return;
    }
    if ($darwin) {
        my $exports = capture('nm', '-gjU', $path);
        $exports =~ s/^_//mg;
        check_exports(split ' ', $exports);
        my $libs = capture('otool', '-L', $path);
        die "Unexpected library: $libs" if $libs =~ /^\s+(?!\/usr\/lib\/libSystem\.B\.dylib)/m;
        $imports = capture('nm', '-uj', $path);
        $imports =~ s/^dyld_stub_binder\n//mg;
        $imports =~ s/^_//mg;
    } else {
        my $exports = capture($prefix . 'nm', '-D', '--defined-only', '-j', $path);
        check_exports(split ' ', $exports);
        my $dynamic = capture($prefix . 'readelf', '-dW', $path);
        die "Unexpected dependency: $dynamic" if $dynamic =~ /NEEDED|VERNEED|TEXTREL/;
        $imports = capture($prefix . 'nm', '-D', '-uj', $path);
    }
    my $expected = 'Perl_call_pv Perl_get_sv Perl_sv_2pv_flags Perl_sv_setpvn';
    die "Unexpected imports: $imports" unless join(' ', sort split ' ', $imports) eq $expected;
    say "$path: " . (-s $path) . " bytes, imports $expected";
}

my @platform = $darwin ? ('-arch', $cpu, '-mmacosx-version-min=11.0') : ();
push @platform, '-march=x86-64' if $arch eq 'amd64';
my @flags = (@platform, qw(-O3 -std=c11 -fPIC -ffreestanding -fno-builtin
    -fvisibility=hidden -fno-stack-protector -Wall -Wextra), $darwin ? '-fno-stack-check' : ());
my @link = $windows ? ('-shared', '-nostdlib', '-Wl,--entry,DllMain,--no-insert-timestamp,-s')
                   : $darwin ? ('-bundle', '-undefined', 'dynamic_lookup', '-Wl,-dead_strip')
                   : ('-shared', '-nostdlib', '-Wl,-z,now,-z,relro,-z,noexecstack,--build-id=none,-s');

my $name = 'bridge';
my $capacity = 16385;
my @bridge;
for my $abi (qw(single single_wide multi multi_wide)) {
    push @bridge, "$dir/$abi.o";
    run($cc, @flags, "-DENTRY=bridge_v1_$abi", "-DOUTPUT_CAPACITY=$capacity",
        $abi =~ /^multi/ ? '-DMULTI' : (), $abi =~ /wide$/ ? '-DWIDE' : (),
        '-c', 'native/bridge.c', '-o', $bridge[-1]);
}
if ($windows) {
    run($cc, @flags, '-c', 'native/windows.c', '-o', "$dir/windows.o");
    push @bridge, "$dir/windows.o", '-lgcc', '-lkernel32';
}
my $path = "native-build/$name-$target";
my $binary = "$dir/$name" . ($windows ? '.dll' : '');
run($cc, @flags, @link, @bridge, '-o', $binary);
inspect($binary);
require File::Copy;
File::Copy::copy($binary, $path) or die "Copy $path: $!";
say "Created $path";
