package Util;
# Shared helpers: file IO, HTML escaping, filename titles.

use strict;
use warnings;
use Exporter 'import';
use File::Basename qw(dirname);
use File::Path qw(make_path);

our @EXPORT_OK = qw(slurp splat subsplat escape_html escape_attr title_from_filename clean_line);

sub slurp {
    my ($file) = @_;
    open my $fh, '<', $file or die "Failed to slurp($file): $!";
    local $/;
    my $buf = <$fh>;
    close $fh;
    return $buf;
}

sub splat {
    my ($file, $buf) = @_;
    open my $fh, '>', $file or die "Failed to write($file): $!";
    print $fh $buf;
    close $fh;
    return;
}

sub subsplat {
    my ($file, $buf) = @_;
    my $dir = dirname($file);
    make_path($dir) unless -d $dir;
    # Skip the write when content is unchanged so mtimes survive for rsync
    return if -f $file && slurp($file) eq $buf;
    splat($file, $buf);
}

sub escape_html {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ s/&/'&' . 'amp;'/ge;
    $s =~ s/</'&' . 'lt;'/ge;
    $s =~ s/>/'&' . 'gt;'/ge;
    return $s;
}

sub escape_attr {
    my ($s) = @_;
    $s = escape_html($s);
    $s =~ s/"/'&' . 'quot;'/ge;
    return $s;
}

sub clean_line {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ s/\r//g;
    $s =~ s/[\x{2013}\x{2014}]/-/g;
    $s =~ s/^\s+//;
    $s =~ s/\s+$//;
    return $s;
}

sub title_from_filename {
    my ($name) = @_;
    $name =~ s/\.[^.]+$//;
    $name =~ s/_/ /g;
    $name =~ s/-/ /g;
    $name =~ s/\s+/ /g;
    $name =~ s/\b(\w)/\U$1/g;
    return $name;
}

1;
