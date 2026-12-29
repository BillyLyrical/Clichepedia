#!/usr/bin/env perl
use strict;
use warnings;
use JSON;

# Minimal Clichepedia Frame -> SillyTavern Lorebook JSON converter
# Usage:
#   perl frame2lorebook.pl input_frame.txt [keyword1,keyword2,...] > lorebook.json

my $file     = shift or die "Usage: $0 <frame.txt> [keys,comma,separated]\n";
my $raw_keys = shift // '';

open my $fh, '<:encoding(UTF-8)', $file or die "Cannot open '$file': $!\n";
my @lines = <$fh>;
close $fh;

# Derive title from first markdown heading or filename
my $title = $file;
$title =~ s{^.*/}{};
$title =~ s{\.[^.]+$}{};

my @body;
for my $line (@lines) {
	chomp $line;
	if ($line =~ /^\s*#\s+(.+?)\s*$/ && !@body) {
		$title = $1;
		next;
	}
	push @body, $line;
}

# Trim leading/trailing blank lines
shift @body while @body && $body[0]  =~ /^\s*$/;
pop   @body while @body && $body[-1] =~ /^\s*$/;

my $content = join("\n", @body);

# Build trigger keys (falls back to title if none provided)
my @keys = $raw_keys
	? grep { length } map { s/^\s+|\s+$//gr } split /,/, $raw_keys
	: (lc $title);

# SillyTavern World Info / Lorebook schema
my $lorebook = {
	entries => {
		"0" => {
			uid              => 0,
			key              => \@keys,
			keysecondary     => [],
			comment          => "Clichepedia: $title",
			content          => "[Clichepedia Frame: $title]\n$content",
			constant         => JSON::false,
			selective        => JSON::false,
			order            => 100,
			position         => 0,     # 0 = Before Char Defs, 1 = After Char Defs
			disable          => JSON::false,
			excludeRecursion => JSON::true,
			probability      => 100,
			useProbability   => JSON::true,
			depth            => 4,
			group            => "",
			caseSensitive    => JSON::false,
			matchWholeWords  => JSON::true,
		}
	}
};

my $json = JSON->new->utf8->pretty->canonical;
print $json->encode($lorebook);

