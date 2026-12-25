package Pod::Usage;
sub import { no strict "refs"; *{caller() . "::pod2usage"} = sub { die "usage\n" } }
1;
