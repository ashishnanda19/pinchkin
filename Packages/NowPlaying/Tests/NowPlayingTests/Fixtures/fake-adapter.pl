# Stands in for mediaremote-adapter in tests. FRAMEWORK is a folder: `stream` prints the lines of its file `stream`
# and follows it, `get` prints the file `get-` with the bundle identifier, and every call is noted in `calls`.
use strict; use warnings;
$| = 1;
my ($folder, @args) = @ARGV;
shift @args if $args[0] =~ m{/};
open(my $calls, '>>', "$folder/calls"); print $calls "@args\n"; close $calls;
sub show { my ($name) = @_; open(my $f, '<', "$folder/$name") or return; local $/; print <$f>; }
if ($args[0] eq 'test') { exit(-e "$folder/broken" ? 4 : 0) }
if ($args[0] eq 'get') { my ($id) = "@args" =~ /--bundle-id=(\S+)/; show("get-$id"); exit 0 }
if ($args[0] ne 'stream') { exit 0 }
open(my $pid, '>', "$folder/pid"); print $pid $$; close $pid;
open(my $f, '<', "$folder/stream") or exit 1;
while (1) {
  while (my $line = <$f>) { exit 3 if $line =~ /^crash/; print $line; }
  seek($f, 0, 1);
  select(undef, undef, undef, 0.02);
}
