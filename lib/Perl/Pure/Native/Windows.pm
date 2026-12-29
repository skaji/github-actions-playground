package Perl::Pure::Native::Windows;
use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use DynaLoader ();
use File::Temp ();

# Windows locks mapped DLLs. Keep one reference per interpreter until
# teardown, including for XSUBs inherited by a cloned interpreter.
my @mappings;

sub load ($bytes) {
    my $dir = File::Temp->newdir('ppn-XXXXXXXX', TMPDIR => 1);
    my $fh = File::Temp->new(DIR => "$dir", SUFFIX => '.dll');
    Perl::Pure::Native::write_image($fh, $bytes);
    my $path = $fh->filename;
    close $fh or die "Close $path: $!";
    my $lib = DynaLoader::dl_load_file($path, 0)
        or die "Load native DLL: " . DynaLoader::dl_error();
    $fh->unlink_on_destroy(0);
    $dir->unlink_on_destroy(0);
    push @mappings, bless { lib => $lib, path => $path, dir => "$dir" }, __PACKAGE__;
    return { lib => $lib, path => $path };
}

sub CLONE {
    warn "CLONE\n"; return if $ENV{NOCLONE};
    for my $mapping (@mappings) {
        $mapping->{lib} = DynaLoader::dl_load_file($mapping->{path}, 0)
            or die "Cannot retain native DLL: " . DynaLoader::dl_error();
    }
}

sub DESTROY ($self) {
    warn "DESTROY $self->{path}\n"; return if $ENV{NOCLONE} && !$ENV{NOWORKER};
    return unless $self->{lib};
    DynaLoader::dl_unload_file($self->{lib});
    # Only the last interpreter can remove the mapped file.
    rmdir $self->{dir} if unlink $self->{path};
}

1;
