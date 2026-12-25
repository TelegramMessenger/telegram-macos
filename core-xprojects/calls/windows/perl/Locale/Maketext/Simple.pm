package Locale::Maketext::Simple;
sub import {
    my $package = caller;
    no strict 'refs';
    *{"${package}::loc"} = sub { my ($text, @values) = @_; $text =~ s/%(\d+)/$values[$1 - 1]/g; $text };
    *{"${package}::loc_lang"} = sub { 1 };
}
1;
