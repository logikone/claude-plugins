#!/usr/bin/env perl
use strict;
use warnings;
use Fcntl qw(:flock);
use File::Basename qw(dirname);

my ($lock, $pid) = @ARGV;
# All contenders use the same parent directory, including after a stale PID file disappears.
open my $parent, '<', dirname($lock) or die $!;
flock $parent, LOCK_EX or die $!;
if (-e $lock) {
    open my $file, '<', $lock or die $!;
    my $old = <$file> // '';
    chomp $old;
    if ($old =~ /^[1-9][0-9]*$/ && kill 0, $old) {
        print "CODEX WATCHER SKIPPED: already running (pid $old)\n";
        exit 3;
    }
}
open my $file, '>', $lock or die $!;
print {$file} "$pid\n";
close $file or die $!;
