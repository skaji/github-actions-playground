use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use Test::More;
use Config;
use Cwd qw(abs_path);
use File::Temp ();

use Perl::Pure::Native;
use Compress::Zlib qw(compress);
use Digest::SHA qw(sha256_hex);
use MIME::Base64 qw(encode_base64);

my $bridge = 'Perl::Pure::Native';
my $target = eval { Perl::Pure::Native::target() };
die $@ if !$target && $ENV{PPN_REQUIRE_BRIDGE};
plan skip_all => $@ unless $target;

my $windows = $^O eq 'MSWin32';
my $dir = File::Temp::tempdir(CLEANUP => 1);
my $library = "$dir/test." . ($windows ? 'dll' : 'so');
system($ENV{CC} // ($windows ? 'gcc' : 'cc'), '-O3', '-std=c11', '-shared', $windows ? () : '-fPIC', 'eg/reverse.c',
    'xt/identity.c', '-o', $library) == 0 or die "Cannot build test library";
my $bytes = do {
    open my $fh, '<:raw', $library or die "Open $library: $!";
    local $/;
    <$fh>;
};
my $digest = sha256_hex($bytes);
my $data = encode_base64(compress($bytes));
my $images = { $target => [$digest, $data] };

eval { $bridge->load("$dir/missing.so") };
like $@, qr/No native library/, 'missing library';
eval { $bridge->load({}) };
like $@, qr/No native image/, 'unsupported target';
for my $bad (['0' x 64, $data], [$digest, substr($data, 0, 20)]) {
    eval { $bridge->load({ $target => $bad }) };
    like $@, qr/Corrupt native image/, 'reject corrupt package before loading';
}

# Exercise the file path even on hosts with working memfd. Check cleanup
# while the successfully loaded XSUB is still callable.
my ($path, $invoke);
{
    no warnings 'redefine';
    local *DynaLoader::dl_load_file = sub { $path = $_[0]; die "mapping prohibited\n" };
    eval { $bridge->load($images, 'file') };
    like $@, qr/mapping prohibited/, 'dlopen failure propagates';
    ok !-e $path, 'failed load removes temporary image';
}
{
    no warnings 'redefine';
    my $load = \&DynaLoader::dl_load_file;
    local *DynaLoader::dl_load_file = sub {
        return $load->(@_) unless $windows || $_[0] =~ m{\A/tmp/};
        $path = $_[0];
        is((stat $path)[2] & 0777, 0600, 'only the owner can access the image') unless $windows;
        return $load->(@_);
    };
    $invoke = $bridge->load($images, 'file')->function('reverse');
}
if ($windows) {
    ok defined($path) && -f $path, 'mapped DLL remains available';
} else {
    ok defined($path) && !-e $path, 'temporary image removed immediately';
}
if (my $expected = $ENV{PPN_EXPECT_BRIDGE}) {
    is abs_path($INC{'Perl/Pure/Native/Bridge.pm'}), abs_path($expected), 'expected bridge module loaded';
}
is $bridge->load($images)->function('reverse'), $invoke, 'reuse installed operation';
my $lib = $bridge->load($library);
my $identity = $lib->function('identity');
is $identity->('abc'), 'abc', 'second symbol';
is $lib->function('reverse')->('abc'), 'cba', 'first symbol from disk';
is $identity->('abc'), 'abc', 'independent bindings';
is $bridge->load($library)->function('identity'), $identity, 'reuse library by path';
eval { $lib->function('missing') };
like $@, qr/Missing missing/, 'missing symbol';
eval { $lib->function("reverse\0x") };
like $@, qr/Invalid native function/, 'reject truncated names';
is $invoke->(''), '', 'empty output is distinct from failure';
is $invoke->("abc\0\xff"), "\xff\0cba", 'binary bytes';
is length($invoke->('x' x 16385)), 16385, 'full output buffer';
is $invoke->('x' x 16386), undef, 'operation can decline input';
for my $bad (undef, [], "\x{100}") {
    eval { $invoke->($bad) };
    like $@, qr/requires bytes/, 'reject non-bytes during the callback';
    is $invoke->('ab'), 'ba', 'recover from callback exception';
}

{
    no warnings 'redefine';
    my $collect = \&Perl::Pure::Native::_collect;
    my $depth = 0;
    local *Perl::Pure::Native::_collect = sub {
        $collect->(@_);
        if (!$depth++) {
            is $identity->('inner'), 'inner', 'nested call to a different binding';
            is $invoke->('x' x 16386), undef, 'nested failure';
        }
    };
    is $invoke->('outer'), 'retuo', 'nested call restores the outer bytes';
}

my sub repeated () {
    for (1 .. 1000) {
        my @items = (1, $invoke->('ab'), 2, $invoke->('cd'), 3);
        return 0 unless "@items" eq '1 ba 2 dc 3';
    }
    return 1;
}
ok repeated(), 'repeated calls preserve the surrounding argument stack';
SKIP: {
    skip 'Perl threads unavailable', 2 unless $Config{useithreads} && eval { require threads; 1 };
    my @workers = map { threads->create(\&repeated) } 1 .. 2;
    ok $_->join, 'cloned interpreter and localized buffers' for @workers;
}

if ($windows) {
    # The test owns the standalone file. No calls are allowed after this point.
    ok DynaLoader::dl_unload_file($lib->{handle}{lib}), 'release test DLL';
}
done_testing;
