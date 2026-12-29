use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use Test::More;
use Config;
use Fcntl ();
use Perl::Pure::Native::Memfd ();

my $fh;
{
    local $^F = 4096;
    $fh = Perl::Pure::Native::Memfd::create();
}
if ($^O ne 'linux') {
    ok !defined($fh), 'anonymous Linux file unavailable on other platforms';
    done_testing;
    exit;
}
plan skip_all => 'Executable memfd unavailable on this system' unless $fh;

my $path = '/proc/self/fd/' . fileno($fh);
like readlink($path), qr{\A/?memfd:perl-native\b}, 'anonymous file';
ok fcntl($fh, Fcntl::F_GETFD(), 0) & Fcntl::FD_CLOEXEC(), 'closed on exec even with high $^F';
is((stat $fh)[2] & 0777, 0500, 'owner-only read and execute permissions');
my $bytes = "\0\xffsample\n";
is syswrite($fh, $bytes), length($bytes), 'write raw bytes';
ok Perl::Pure::Native::Memfd::seal($fh), 'seal before loading';
ok sysseek($fh, 0, 0), 'rewind descriptor';
ok !defined(syswrite($fh, 'x')), 'cannot overwrite sealed data';
ok !truncate($fh, 1), 'cannot shrink sealed file';
ok !truncate($fh, 128), 'cannot grow sealed file';
open my $reader, '<:raw', $path or die "Cannot reopen anonymous file: $!";
is scalar <$reader>, $bytes, 'loader sees original contents';
close $reader;
ok close($fh), 'release the anonymous file';
ok !-l $path, 'descriptor path disappears';

SKIP: {
    skip 'Perl threads unavailable', 2 unless $Config{useithreads} && eval { require threads; 1 };
    my $worker = threads->create(sub {
        return defined(Perl::Pure::Native::Memfd::create()) ? 1 : 0;
    });
    is $worker->join, 0, 'avoid reusing a worker fd path after its interpreter exits';
    ok Perl::Pure::Native::Memfd::create(), 'the main interpreter can still use memfd';
}

close STDIN or die "Cannot close stdin: $!";
my $low_fd = Perl::Pure::Native::Memfd::create();
ok !defined($low_fd), 'decline to reuse a standard descriptor';
ok !-l '/proc/self/fd/0', 'leave stdin closed on fallback';
done_testing;
