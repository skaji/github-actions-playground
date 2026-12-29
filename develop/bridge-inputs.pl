package BridgeInputs;
use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use Digest::SHA qw(sha256_hex);

sub targets () { qw(darwin-amd64 darwin-arm64 linux-amd64 linux-arm64 windows-amd64) }

my sub read_file ($path) {
    open my $fh, '<:raw', $path or die "Open $path: $!\n";
    local $/;
    my $bytes = <$fh> // die "Read $path: $!\n";
    close $fh or die "Close $path: $!\n";
    return $bytes;
}

# Include the actual target set so a local single-platform build cannot
# accidentally pass the release check. Use LF for source checkouts on Windows.
sub digest (@targets) {
    my @parts = sort @targets;
    opendir my $dir, 'native' or die "Open native: $!\n";
    my @sources = sort map { "native/$_" } grep { /\.[ch]\z/ } readdir $dir;
    for my $path (@sources, 'develop/build-bridge.pl', 'develop/embed-bridge.pl',
            'lib/Perl/Pure/Native/Image.pm') {
        my $source = read_file($path);
        $source =~ s/\r\n/\n/g;
        push @parts, $path, sha256_hex($source);
    }
    return sha256_hex(join "\0", @parts);
}

my sub main ($option = '', $path = 'lib/Perl/Pure/Native/Bridge.pm', $sha256 = undef) {
    if ($option eq '--targets') {
        say join ' ', targets();
        return;
    }
    die "Usage: $0 --targets | --check [path [sha256]] | --warn\n"
        unless $option eq '--check' || $option eq '--warn';

    my $module = read_file($path);
    die "SHA-256 mismatch for $path\n" if defined($sha256) && sha256_hex($module) ne $sha256;
    my $expected = digest(targets());
    if ($module =~ /^# Bridge inputs SHA-256: \Q$expected\E\r?$/m) {
        say "Bridge inputs match $expected";
        return;
    }
    my $message = "Stale $path. Run the Update bridge workflow on main before releasing.";
    die "$message\n" if $option eq '--check';
    say ($ENV{GITHUB_ACTIONS} ? "::warning::$message" : "Warning: $message");
}

main(@ARGV) unless caller;
1;
