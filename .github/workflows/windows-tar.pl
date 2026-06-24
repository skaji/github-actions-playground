use v5.24;
use warnings;
use Archive::Tar ();
use Digest::SHA ();
use File::Basename qw(basename);
use File::Temp qw(tempdir);
use IO::Uncompress::Gunzip qw(gunzip $GunzipError);

my @dist = (
    [fail => 'https://cpan.metacpan.org/authors/id/H/HA/HAARG/CPAN-Changes-0.500005.tar.gz'],
    [fail => 'https://cpan.metacpan.org/authors/id/S/SY/SYP/Test-Mojibake-1.3.tar.gz'],
    [ok   => 'https://cpan.metacpan.org/authors/id/E/ET/ETHER/Test-EOL-2.02.tar.gz'],
    [ok   => 'https://cpan.metacpan.org/authors/id/P/PL/PLICEASE/Test-Version-2.09.tar.gz'],
);

print "perl=$]\n";
print "perl_path=$^X\n";
system 'where', 'tar';
system 'tar', '--version';
print "Archive::Tar=$Archive::Tar::VERSION\n";

my $work = tempdir(CLEANUP => 0);
chdir $work or die "chdir $work: $!";
print "work=$work\n";

for my $case (@dist) {
    my ($expected, $url) = @$case;
    my $gz = basename($url);
    my $tar_text = $gz =~ s/\.gz\z//r;
    my $tar_bin = $gz =~ s/\.tar\.gz\z/.bin.tar/r;
    print "\n== $gz expected=$expected ==\n";
    run('curl', '-fsSLO', $url);
    print_file($gz);

    my $ok = gunzip $gz => $tar_text;
    print "gunzip_text_ok=", ($ok ? 1 : 0), "\n";
    print "gunzip_error=$GunzipError\n" if !$ok;
    print_file($tar_text) if -e $tar_text;
    print_header($tar_text) if -e $tar_text;

    $ok = gunzip $gz => $tar_bin, BinModeOut => 1;
    print "gunzip_bin_ok=", ($ok ? 1 : 0), "\n";
    print "gunzip_error=$GunzipError\n" if !$ok;
    print_file($tar_bin) if -e $tar_bin;
    print_header($tar_bin) if -e $tar_bin;

    print "-- tar -tzf original --\n";
    run_capture('tar', '-tzf', $gz);
    print "-- tar -tf text plain --\n";
    run_capture('tar', '-tf', $tar_text);
    print "-- tar -tf binary plain --\n";
    run_capture('tar', '-tf', $tar_bin);
    print "-- Archive::Tar original --\n";
    my $t = Archive::Tar->new;
    my $read = $t->read($gz);
    my @files = $read ? $t->list_files : ();
    print "archive_tar_read=", ($read ? 1 : 0), " error=", ($t->error || ''), " files=", scalar(@files), " first=", ($files[0] // ''), "\n";
}

sub run {
    print "+ @_\n";
    my $ok = system @_;
    print "exit=$ok\n";
}

sub run_capture {
    my @cmd = @_;
    my $out = 'out.txt';
    my $err = 'err.txt';
    unlink $out, $err;
    print "+ @cmd >$out 2>$err\n";
    my $exit = system((join ' ', map { quotemeta_cmd($_) } @cmd) . " >$out 2>$err");
    print "exit=$exit\n";
    summarize_output(stdout => $out);
    summarize_output(stderr => $err);
}

sub quotemeta_cmd {
    my ($arg) = @_;
    return $arg if $arg =~ /\A[A-Za-z0-9_.:=\\\/-]+\z/;
    $arg =~ s/"/\\"/g;
    return qq{"$arg"};
}

sub summarize_output {
    my ($label, $file) = @_;
    return if !-e $file;
    open my $fh, '<', $file or die "open $file: $!";
    my @line = <$fh>;
    chomp @line;
    my $first = @line ? $line[0] : '';
    my $last = @line ? $line[-1] : '';
    print "$label lines=", scalar(@line), " first=$first last=$last\n";
}

sub print_file {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "open $file: $!";
    my $ctx = Digest::SHA->new(256);
    $ctx->addfile($fh);
    my $size = -s $file;
    print "file=$file size=$size sha256=", $ctx->hexdigest, "\n";
}

sub print_header {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "open $file: $!";
    read $fh, my $block, 512;
    my $name = unpack 'Z100', $block;
    my $stored = substr $block, 148, 8;
    my $calc_block = $block;
    substr $calc_block, 148, 8, ' ' x 8;
    my $sum = 0;
    $sum += ord for split //, $calc_block;
    my $stored_octal = $stored;
    $stored_octal =~ s/[^0-7].*\z//s;
    my $stored_sum = length($stored_octal) ? oct($stored_octal) : -1;
    printf "header_name=%s stored_checksum=%s calculated_checksum=%o match=%s\n",
        $name, $stored_sum, $sum, $stored_sum == $sum ? 1 : 0;
}
