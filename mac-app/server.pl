#!/usr/bin/perl
# Tiny web server for Melody Meadow (the game used to be called Floating Garden). Serves game.html on 127.0.0.1:5173 only
# (nobody else on the network can see it). Stops by itself 3 minutes after the
# game is closed (the game pings it every 20 seconds while it is open).
# Each connection is handled on its own, so a browser's spare "warm-up"
# connections (Safari opens these) can't hold the game up.
# It also lets the game control the Spotify app on this Mac (free accounts too):
# play/pause, skip, what's playing, and play a pasted song or playlist link.
use strict; use warnings; use IO::Socket::INET; use IO::Select;
my $file = shift or die "no game file\n";
my $noopen = shift;   # the app opens its own window
my $url = 'http://127.0.0.1:5173/';
my $osa = $ENV{FG_OSASCRIPT} || '/usr/bin/osascript';   # (tests swap this out)
my $opener = $ENV{FG_OPEN} || '/usr/bin/open';
my $srv = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 5173, Proto => 'tcp', Listen => 20, ReuseAddr => 1);
if (!$srv) { system($opener, $url) unless $noopen; exit 0; }   # already running
$SIG{CHLD} = 'IGNORE';

# ---- Updates: the game file can come from the internet (no re-download) ----
# Resources/update-url.txt holds the web address of the latest game (empty = off).
# Each start, a background check fetches <url>/version.txt; if it is newer, it
# downloads <url>/game.html into ~/Library/Application Support/Floating Garden.
# The newest of that copy and the built-in one is the one served.
use File::Basename qw(dirname);
my $res = dirname($file);
my $cache = ($ENV{FG_CACHE} || "$ENV{HOME}/Library/Application Support/Floating Garden") . '/update';
sub slurp { my $f = shift; open(my $h, '<', $f) or return ''; local $/; my $t = <$h> // ''; close $h; $t =~ s/\s+//g; return $t; }
sub readall { my $f = shift; open(my $h, '<:raw', $f) or return ''; local $/; my $t = <$h> // ''; close $h; return $t; }
sub ver { my $v = slurp(shift); return $v =~ /^\d+$/ ? $v : 0; }
# An update the app found broken (blank garden) is listed in skip.txt and not used.
sub game_file { my $cv = ver("$cache/version.txt");
  return $cv > ver("$res/version.txt") && $cv != ver("$cache/skip.txt") && -s "$cache/game.html" ? "$cache/game.html" : $file; }
my $base = slurp("$res/update-url.txt");
if ($base =~ m{^https://[\w.-]+/[\w./-]*$} || ($ENV{FG_TEST} && $base =~ m{^http://127\.0\.0\.1:\d+/})) {
  if (!fork) {   # background check: never holds the game up
    close $srv; $SIG{CHLD} = 'DEFAULT';
    my $curl = $ENV{FG_CURL} || '/usr/bin/curl';
    $base =~ s{/$}{};
    system('/bin/mkdir', '-p', $cache);
    if (system($curl, '-fsSL', '--max-time', '15', '-o', "$cache/v.tmp", "$base/version.txt") == 0) {
      my $new = ver("$cache/v.tmp");
      # Fetch the game when its version is newer, and also when the version number
      # stayed the same but the game itself changed (someone forgot to bump it).
      if ($new >= ver("$cache/version.txt") && $new >= ver("$res/version.txt")
          && system($curl, '-fsSL', '--max-time', '60', '-o', "$cache/g.tmp", "$base/game.html") == 0) {
        my $g = do { open(my $h, '<', "$cache/g.tmp"); local $/; <$h> // '' };
        my $old = readall("$cache/game.html"); my $mine = readall($file);
        if (length($g) > 50000 && $g =~ /<title>(?:Floating Garden|Melody Meadow)[^<]*<\/title>/   # only a real game file
            && $g ne $old && $g ne $mine) {
          # same number but new game: count it one higher, so it wins over the copy in the app
          my $v = $new; $v = ver("$res/version.txt") + 1 if $v <= ver("$res/version.txt");
          $v = ver("$cache/version.txt") + 1 if $v <= ver("$cache/version.txt") && $old ne '';
          if (open(my $vh, '>', "$cache/v.tmp")) { print $vh "$v\n"; close $vh; }
          rename("$cache/g.tmp", "$cache/game.html"); rename("$cache/v.tmp", "$cache/version.txt");
          unlink("$cache/skip.txt");
        }
      }
    }
    unlink("$cache/g.tmp", "$cache/v.tmp"); exit 0;
  }
}
system($opener, $url) unless $noopen;

sub reply { my ($c, $code, $type, $body) = @_;
  print $c "HTTP/1.1 $code\r\nContent-Type: $type\r\nContent-Length: " . length($body) . "\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n" . $body; }
sub jstr { my $s = shift // ''; $s =~ s/(["\\])/\\$1/g; $s =~ s/[\x00-\x1f]/ /g; return "\"$s\""; }
sub unesc { my $s = shift // ''; $s =~ tr/+/ /; $s =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge; return $s; }
sub osa { my $script = shift;   # run AppleScript without a shell; returns (output, error)
  my $pid = open(my $fh, '-|') // return ('', 'fail');
  if (!$pid) { open(STDERR, '>&', \*STDOUT); exec($osa, '-e', $script) or exit 1; }
  local $/; my $out = <$fh> // ''; close $fh; my $ok = $? == 0; chomp $out;
  return $ok ? ($out, '') : ('', $out =~ /-1743|not allowed|Not authori[sz]ed/i ? 'perm' : 'fail'); }

my $STATE = <<'AS';
if application "Spotify" is running then
  tell application "Spotify"
    set s to (player state as string)
    try
      set t to current track
      return s & tab & (name of t) & tab & (artist of t) & tab & (artwork url of t) & tab & ((player position) as integer) & tab & (((duration of t) / 1000) as integer)
    on error
      return s
    end try
  end tell
else
  return "off"
end if
AS
my %DO = (playpause => 'playpause', next => 'next track', previous => 'previous track', play => 'play', pause => 'pause');

sub spotify { my ($c, $path, $q) = @_;
  my ($out, $err) = ('', '');
  if ($path eq 'state') {
    ($out, $err) = osa($STATE);
    return reply($c, '200 OK', 'application/json', '{"err":' . jstr($err) . '}') if $err;
    my ($st, $name, $artist, $art, $pos, $dur) = split /\t/, $out;
    return reply($c, '200 OK', 'application/json', '{"state":' . jstr($st) . ',"name":' . jstr($name) . ',"artist":' . jstr($artist) . ',"art":' . jstr($art) . ',"pos":' . (0 + ($pos // 0)) . ',"dur":' . (0 + ($dur // 0)) . '}');
  }
  if ($path eq 'do' && $q =~ /(?:^|&)c=(\w+)/ && $DO{$1}) {
    ($out, $err) = osa("tell application \"Spotify\" to $DO{$1}");
  } elsif ($path eq 'play' && $q =~ /(?:^|&)u=(spotify(?::|%3A)(?:track|album|playlist|artist)(?::|%3A)[A-Za-z0-9]{10,40})(?:&|$)/) {
    my $uri = unesc($1);   # only plain Spotify ids get through, nothing else
    ($out, $err) = osa("tell application \"Spotify\"\nactivate\ndelay 0.5\nplay track \"$uri\"\nend tell");
  } elsif ($path eq 'find' && $q =~ /(?:^|&)q=([^&]{1,300})/) {
    my $words = unesc($1); $words =~ s/[\x00-\x1f]//g;
    (my $enc = $words) =~ s/([^A-Za-z0-9\-_.~])/sprintf('%%%02X', ord $1)/ge;
    system($opener, "spotify:search:$enc"); $err = $? == 0 ? '' : 'fail';
  } else { return reply($c, '400 Bad Request', 'application/json', '{"err":"bad"}'); }
  reply($c, '200 OK', 'application/json', '{"ok":' . ($err ? 'false' : 'true') . ',"err":' . jstr($err) . '}');
}

my $sel = IO::Select->new($srv); my $last = time;
while (time - $last < 180) {
  next unless $sel->can_read(1);
  my $c = $srv->accept or next;
  my $pid = fork;
  if (!defined $pid) { close $c; next; }
  if ($pid) { close $c; next; }          # parent: straight back to waiting
  # child: answer this one connection, then exit
  close $srv; $SIG{CHLD} = "DEFAULT"; $SIG{ALRM} = sub { exit 0 }; alarm 15;
  $c->autoflush(1);
  my $req = <$c> // ''; exit 0 unless $req;
  my %h;
  while (my $l = <$c>) { last if $l =~ /^\r?\n$/; $h{lc $1} = $2 if $l =~ /^([\w-]+):\s*(.*?)\r?$/; }
  if ($req =~ m{^GET /(ping|fgv3|fgv4|fgv5|fgv6)}) { print $c "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n"; }
  elsif ($req =~ m{^(GET|POST) /fgsave}) {
    # Save backup: the game's saves are also kept in a file on this Mac, so they
    # survive even if the browser forgets them. Only the game itself can use this.
    my $m = $1;
    my $dir = ($ENV{FG_CACHE} || "$ENV{HOME}/Library/Application Support/Floating Garden");
    my $f = "$dir/saves.json";
    if (($h{'x-fg'} // '') ne '1' || ($h{host} // '') !~ /^(127\.0\.0\.1|localhost):5173$/) { reply($c, '403 Forbidden', 'text/plain', 'no'); }
    elsif ($m eq 'GET') { my $b = ''; if (open(my $rf, '<:raw', $f)) { local $/; $b = <$rf> // ''; close $rf; } reply($c, '200 OK', 'application/json', length $b ? $b : '{}'); }
    else {
      my $len = $h{'content-length'} // 0;
      if ($len !~ /^\d+$/ || $len > 4_000_000) { reply($c, '413 Too Big', 'text/plain', 'no'); }
      else {
        my $b = ''; while (length($b) < $len) { my $n = read($c, $b, $len - length($b), length($b)); last unless $n; }
        if (length($b) == $len && $b =~ /^\{/) {
          system('/bin/mkdir', '-p', $dir);
          if (open(my $fh, '>:raw', "$f.tmp")) { print $fh $b; close $fh; rename("$f.tmp", $f); reply($c, '200 OK', 'application/json', '{"ok":true}'); }
          else { reply($c, '500 Error', 'application/json', '{"ok":false}'); }
        } else { reply($c, '400 Bad Request', 'text/plain', 'bad'); }
      }
    }
  }
  elsif ($req =~ m{^GET /sp/(\w+)\??(\S*)}) {
    my ($what, $args) = ($1, $2);
    # Spotify control: only for the game itself. Other websites can't add this
    # header without the browser asking us first (and we never say yes).
    if (($h{'x-fg'} // '') ne '1' || ($h{host} // '') !~ /^(127\.0\.0\.1|localhost):5173$/) { reply($c, '403 Forbidden', 'text/plain', 'no'); }
    else { spotify($c, $what, $args); }
  }
  elsif ($req =~ m{^GET /favicon}) { print $c "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"; }
  elsif ($req =~ m{^GET /fgver}) { my $v = ver(game_file() eq $file ? "$res/version.txt" : "$cache/version.txt"); reply($c, '200 OK', 'text/plain', $v); }
  elsif (open(my $fh, '<:raw', game_file())) {
    local $/; my $body = <$fh>; close $fh;
    reply($c, '200 OK', 'text/html; charset=utf-8', $body);
  } else { print $c "HTTP/1.1 500 Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"; }
  shutdown($c, 1); close $c; exit 0;
}
