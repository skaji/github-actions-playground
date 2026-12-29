package Perl::Pure::Native v0.0.1;
use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

our $TRIAL = 0;

use Config;
use Compress::Raw::Zlib qw(Z_STREAM_END);
use Digest::SHA qw(sha256_hex);
use DynaLoader ();
use MIME::Base64 qw(decode_base64);
use POSIX ();

# bridge.c declares Perl API functions without including Perl headers.
# A calling convention mismatch can crash Perl before eval can recover.
sub target () {
    my $error = "Unsupported native Perl ABI";

    # DynaLoader needs dynamic loading support to map the bridge and the
    # user library, resolve their symbols and install the bridge XSUB.
    die $error unless $Config{usedl};

    # The bundled images use 64-bit pointers. The bridge copies the
    # resolved symbol address into an eight-byte C function pointer.
    die $error unless $Config{ptrsize} == 8;

    # pack('J') uses Perl's UV width to encode that address. The packed
    # value must occupy exactly the same number of bytes as the pointer.
    die $error unless $Config{uvsize} == 8;

    # The XSUB reuses its incoming stack mark and arguments for _collect.
    # We have not verified that handoff on a reference-counted argument
    # stack. Skip builds that explicitly enable it in the compiler flags.
    die $error if $Config{ccflags} =~ /-DPERL_RC_STACK\b/;

    # The bridge declares Perl's STRLEN as size_t for sv_2pv_flags and
    # sv_setpvn. Both the input length and the output length are 64-bit.
    die $error unless $Config{sizesize} == 8;

    # Perl uses I32 for the flags of call_pv and get_sv, and for the
    # return value of call_pv before Perl 5.40.
    die $error unless $Config{i32size} == 4;

    # The bridge uses C int for I32 and unsigned int for the U32 flags
    # of sv_2pv_flags. Both must be 32-bit.
    die $error unless $Config{intsize} == 4;

    # All bundled images are little-endian. The bridge copies the packed
    # UV directly into a function pointer without swapping bytes.
    die $error unless $Config{byteorder} eq '12345678';

    # Native code can bypass taint checks and the bridge does not
    # propagate input taint to its result. Exclude both -T and -t.
    die $error if ${^TAINT};

    # Use the interpreter architecture even when an x64 Perl runs under
    # emulation. The Windows bridge expects a DLL-backed Strawberry Perl.
    if ($^O eq 'MSWin32') {
        die "Unsupported native Perl ABI" unless $Config{archname} =~ /\AMSWin32-x64-multi-thread\b/
            && $Config{usemultiplicity};
        return 'windows-amd64';
    }

    # Only these OS and CPU pairs have bundled bridge images. Normalize
    # uname's architecture names to the keys used in Bridge.pm.
    die "Unsupported native platform" unless $^O eq 'linux' || $^O eq 'darwin';
    my $machine = (POSIX::uname())[4];
    my $arch = $machine eq 'x86_64' ? 'amd64'
             : $machine =~ /\A(?:arm64|aarch64)\z/ ? 'arm64' : die "Unsupported native CPU";
    return "$^O-$arch";
}

my sub write_image ($fh, $bytes) {
    binmode $fh, ':raw' or die "Cannot set native image mode: $!";
    my $offset = 0;
    while ($offset < length $bytes) {
        my $n = syswrite($fh, $bytes, length($bytes) - $offset, $offset);
        die "Cannot write native image: $!" unless $n;
        $offset += $n;
    }
}

my sub loader_error () {
    my $error = DynaLoader::dl_error() // 'unknown loader error';
    $error =~ s/\0+\z//;
    return $error;
}

my sub load_memfd ($bytes) {
    require Perl::Pure::Native::Memfd;
    my $fh = Perl::Pure::Native::Memfd::create() or return;
    write_image($fh, $bytes);
    return unless Perl::Pure::Native::Memfd::seal($fh);
    my $path = '/proc/self/fd/' . fileno $fh;
    my $lib = DynaLoader::dl_load_file($path, 0) or return;
    return { lib => $lib, path => $path, fh => $fh };
}

my sub load_file ($bytes) {
    if ($^O eq 'MSWin32') {
        require Perl::Pure::Native::Windows;
        return Perl::Pure::Native::Windows::load($bytes, \&write_image);
    }
    require File::Temp;
    # A writable parent without the sticky bit would let another user
    # replace the name before dlopen. Ignore environment overrides.
    my @stat = stat '/tmp';
    die "Unsafe native temporary directory" unless @stat && -d _ && $stat[4] == 0
        && (!($stat[2] & 0022) || ($stat[2] & 01000));
    my $fh = File::Temp->new(DIR => '/tmp', UNLINK => 1);
    write_image($fh, $bytes);
    my $path = $fh->filename;
    my $lib = DynaLoader::dl_load_file($path, 0) or die "Load native image: " . loader_error();
    # File::Temp removes the file when the handle leaves scope, also on errors.
    return { lib => $lib, path => $path };
}

our ($binding, $input, $output);
sub _collect ($bytes) {
    die "Native bridge requires bytes" if !defined($bytes) || ref($bytes) || utf8::is_utf8($bytes);
    $input = $bytes;
}

my sub load_image ($digest, $encoded, $mode) {
    my $compressed = decode_base64($encoded);
    my $stream = Compress::Raw::Zlib::Inflate->new or die "Cannot initialize native image decompressor";
    my $bytes = '';
    die "Corrupt native image" unless $stream->inflate($compressed, $bytes) == Z_STREAM_END
        && !length($compressed) && length($bytes) && sha256_hex($bytes) eq $digest;

    my $handle;
    if ($mode eq 'auto' && $^O eq 'linux') {
        local $@;
        $handle = eval { load_memfd($bytes) };
    }
    return $handle // load_file($bytes);
}

# Only pass trusted images built into the application. The digest catches
# packaging errors and identifies a loaded image. It cannot establish trust.
my %loaded;
my sub embedded ($images, $target, $mode) {
    my $image = $images->{$target} or die "No native image for $target";
    my ($digest, $encoded) = $image->@*;
    die "Invalid native digest" unless $digest =~ /\A[0-9a-f]{64}\z/;
    # Retain each mapping and its fd even if symbol lookup fails. dlopen
    # can cache /proc/self/fd/N by name after that descriptor is recycled.
    return $loaded{$digest} //= load_image($digest, $encoded, $mode);
}

my sub find_symbol ($handle, $name) {
    return DynaLoader::dl_find_symbol($handle->{lib}, $name)
        || die "Missing $name: " . loader_error();
}

my sub install_bridge ($target, $mode) {
    require Perl::Pure::Native::Bridge;
    my $handle = embedded(Perl::Pure::Native::Bridge::images(), $target, $mode);
    my $symbol = 'bridge_v1_' . ($Config{usemultiplicity} ? 'multi' : 'single');
    $symbol .= '_wide' if $^V ge v5.40.0;
    my $addr = find_symbol($handle, $symbol);
    return DynaLoader::dl_install_xsub(__PACKAGE__ . '::_invoke', $addr, $handle->{path})
        || die "Cannot register $symbol";
}

my sub from_path ($source) {
    require Cwd;
    die "Expected a library path" if !defined($source) || ref($source) || $source =~ /\0/;
    my $path = Cwd::abs_path($source);
    die "No native library at $source" unless defined($path) && -f $path;
    return $loaded{$path} if $loaded{$path};
    my $lib = DynaLoader::dl_load_file($path, 0) or die "Load $path: " . loader_error();
    return $loaded{$path} = { lib => $lib, path => $path };
}

sub load ($class, $source, $mode = 'auto') {
    die "Unknown native loader" unless $mode eq 'auto' || $mode eq 'file';
    my $target = target();
    my $handle = ref($source) eq 'HASH'
        ? embedded($source, $target, $mode)
        : from_path($source);
    state $invoke;
    $invoke //= install_bridge($target, $mode);
    return bless { handle => $handle, invoke => $invoke }, $class;
}

sub function ($self, $name) {
    die "Native DLL unavailable during teardown" if $^O eq 'MSWin32' && ${^GLOBAL_PHASE} eq 'DESTRUCT';
    die "Invalid native function" unless defined($name) && !ref($name)
        && $name =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
    return $self->{handle}{calls}{$name} if $self->{handle}{calls}{$name};
    my $pointer = pack('J', find_symbol($self->{handle}, $name));
    my $invoke = $self->{invoke};
    return $self->{handle}{calls}{$name} = sub ($bytes) {
        # DLL references may already have been released by global destruction.
        die "Native DLL unavailable during teardown" if $^O eq 'MSWin32' && ${^GLOBAL_PHASE} eq 'DESTRUCT';
        local $binding = $pointer;
        local ($input, $output);
        $invoke->($bytes);
        return $output;
    };
}

1;
__END__

=encoding utf-8

=head1 NAME

Perl::Pure::Native - Call native byte transformations using a bundled bridge

=head1 SYNOPSIS

  use Perl::Pure::Native;

  my $lib = Perl::Pure::Native->load('./reverse.so');
  my $reverse = $lib->function('reverse');
  say $reverse->('hello');  # olleh

=head1 DESCRIPTION

This experimental module ships a prebuilt bridge for Linux and macOS
on amd64 and arm64. Only load trusted libraries and bind functions
whose exact C signature you know. A wrong signature can crash Perl.

=head2 load

  my $lib = Perl::Pure::Native->load($path);
  my $lib = Perl::Pure::Native->load($images, 'file');

Supply a path to a shared library or a hash reference mapping platform
names such as C<darwin-arm64> to array references containing a SHA-256
hex digest and the Base64-encoded zlib-compressed library. The digest
checks for packaging errors. It cannot establish trust.

The default C<auto> loader tries a Linux memfd for embedded images,
including the bridge, and falls back to a temporary file. Use C<file>
to skip the memfd attempt before the first load. Paths are opened
directly. Libraries remain loaded for the lifetime of the process.
Loading and symbol lookup raise exceptions on failure.

=head2 function

  my $call = $lib->function('reverse');
  my $result = $call->($bytes);

Each exported function must follow this C calling convention.

  size_t reverse(const unsigned char *in, size_t len,
                 unsigned char *out, size_t capacity);

Read at most C<len> bytes and write at most C<capacity> bytes (currently
16,385). The buffers are valid only during the call. Return the number
of output bytes, or C<SIZE_MAX> on failure. The module cannot check a
function's type or prevent buffer overruns.

The code reference takes one byte string without the UTF-8 flag and
returns bytes, including an empty string. A returned size greater than
the capacity yields C<undef>. Invalid arguments raise an exception.

=head1 ARTIFACT ATTESTATIONS

GitHub Artifact Attestations are generated for release tarballs uploaded to
CPAN. If you care about provenance for the uploaded tarballs, see:

L<https://github.com/skaji/perl-pure-native/attestations>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Shoichi Kaji <skaji@cpan.org>

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
