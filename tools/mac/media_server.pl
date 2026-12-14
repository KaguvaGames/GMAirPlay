#!/usr/bin/perl
# A small web server on this computer only, for the autotest's media: /silence.wav is 30 seconds of silence, made here; every
# other address is 404. AVPlayer asks for parts of the file (Range), so it answers with parts.
#     perl tools/mac/media_server.pl <file for the address> [seconds to live]
use strict;
use warnings;
use IO::Socket::INET;

my ($file, $life) = @ARGV;
my $server = IO::Socket::INET->new(LocalAddr => "127.0.0.1", LocalPort => 0, Proto => "tcp", Listen => 16, ReuseAddr => 1) or die "no port: $!\n";
open(my $f, ">", $file) or die "$file: $!\n";
print $f "http://127.0.0.1:" . $server->sockport . "/";
close $f;
$SIG{PIPE} = "IGNORE";
$SIG{CHLD} = "IGNORE";
$SIG{ALRM} = sub { exit 0 };
alarm($life || 300);

my $rate = 44100;
my $samples = "\0\0" x ($rate * 30);
my $wav = "RIFF" . pack("V", 36 + length $samples) . "WAVEfmt " . pack("VvvVVvv", 16, 1, 1, $rate, $rate * 2, 2, 16) . "data" . pack("V", length $samples) . $samples;

while (my $c = $server->accept) {
    my $pid = fork;
    if ($pid) { close $c; next; }
    alarm(60);
    binmode $c;
    my ($method, $path, $from, $to) = ("", "", undef, undef);
    while (defined(my $line = <$c>)) {
        ($method, $path) = ($1, $2) if $line =~ m{^(\w+) (\S+) HTTP};
        ($from, $to) = ($1, $2) if $line =~ /^Range:\s*bytes=(\d+)-(\d*)/i;
        last if $line =~ /^\r?\n$/;
    }
    if ($path ne "/silence.wav") { print $c "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"; exit 0; }
    my $all = length $wav;
    my $head = "Content-Type: audio/wav\r\nAccept-Ranges: bytes\r\nConnection: close\r\n";
    if (defined $from && $from < $all) {
        $to = $all - 1 if !defined $to || $to eq "" || $to >= $all;
        print $c "HTTP/1.1 206 Partial Content\r\n${head}Content-Range: bytes $from-$to/$all\r\nContent-Length: " . ($to - $from + 1) . "\r\n\r\n";
        print $c substr($wav, $from, $to - $from + 1) unless $method eq "HEAD";
    } else {
        print $c "HTTP/1.1 200 OK\r\n${head}Content-Length: $all\r\n\r\n";
        print $c $wav unless $method eq "HEAD";
    }
    exit 0;
}
