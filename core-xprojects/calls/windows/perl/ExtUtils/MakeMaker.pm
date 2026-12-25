package ExtUtils::MakeMaker;
package MM;
sub maybe_command {
    my ($class, $path) = @_;
    for my $file ($path, "$path.exe") { return $file if -f $file && -x _ }
    return;
}
1;
