use strict;
use warnings;
use DynaLoader;
use File::Copy;
use File::Temp;
use Win32;
use Cwd;
print "$^X\n";
for my $method(qw(GetModuleHandle GetModuleFileName LoadLibrary FreeLibrary GetProcAddress)) {
    print "$method ",Win32->can($method) // "none","\n";
}
my $file=File::Temp->new(SUFFIX=>'.dll',UNLINK=>0);
my $path=$file->filename;
close $file;
copy("probe.dll",$path) or die $!;
my $handle=DynaLoader::dl_load_file($path,0) or die DynaLoader::dl_error();
print "$handle $path\n";
print "unlink ",unlink($path)," $!\n";
print "unload ",DynaLoader::dl_unload_file($handle)," $!\n";
print "unlink ",unlink($path)," $!\n";
