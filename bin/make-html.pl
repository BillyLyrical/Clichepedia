#!/usr/bin/env perl
#
# make-html.pl - turn the Clichepedia content tree into an HTML site.
#
# USAGE: make-html.pl [options]
#
#   --out DIR       output directory (default: <repo>/_HTML)
#   --only ROOT     build a single content root (Playbooks, Magic, ...)
#   --templates DIR personal template dir; files here override bin/templates/
#   --clean         wipe the output directory first
#   --strict        exit non-zero on parse warnings
#   --quiet         only print the summary line
#   -h, --help
#
# Content roots: Playbooks Bestiary Magic SparkTables Adventures Lands Trappings Rules
# Source root is the repo root (this script lives at <repo>/bin/make-html.pl).
#
# A directory's INDEX.md is merged into that directory's index.html
# (content above the Contents listing, or at an <INSERT INDEX HERE> marker).

use strict;
use warnings;
use FindBin;
use File::Spec;
use Getopt::Long;

use lib File::Spec->catdir($FindBin::Bin, 'lib');
use Build;

my $out;
my $only;
my $templates;
my $clean  = 0;
my $strict = 0;
my $quiet  = 0;
my $help   = 0;

GetOptions(
    'out=s'       => \$out,
    'only=s'      => \$only,
    'templates=s' => \$templates,
    'clean!'      => \$clean,
    'strict!'     => \$strict,
    'quiet!'      => \$quiet,
    'help|h'      => \$help,
) or die "Bad options; try --help\n";

if ($help) {
    print <<"USAGE";
  $0 --out DIR [--only ROOT] [--templates DIR] [--clean] [--strict] [--quiet]

  Walk the Clichepedia content trees and render them to HTML,
  with an index.html in every directory.

  --out DIR       output directory (default: <repo>/_HTML)
  --only ROOT     build one content root only
  --templates DIR personal templates; files here override bin/templates/
                  (page.html, index.html, style.css - missing files fall
                  back to the built-in defaults)
  --clean         remove the output directory first
  --strict        non-zero exit if any parse warnings
  --quiet         summary line only
USAGE
    exit 0;
}

my $src = File::Spec->rel2abs(File::Spec->catdir($FindBin::Bin, '..'));
$out = File::Spec->catdir($src, '_HTML') unless defined $out;
$out = File::Spec->rel2abs($out);
$templates = File::Spec->rel2abs($templates) if defined $templates;

die "Source root '$src' does not look like the repo (no Playbooks/)\n"
    unless -d File::Spec->catdir($src, 'Playbooks');
die "--templates '$templates' is not a directory\n"
    if defined $templates && !-d $templates;

print "make-html.pl: $src -> $out\n" unless $quiet;

my $res = Build::build(
    src       => $src,
    dest      => $out,
    only      => $only,
    templates => $templates,
    clean     => $clean,
    strict    => $strict,
);

my $n_warn = @{ $res->{warnings} };
my $n_skip = $res->{skipped};

unless ($quiet) {
    for my $w (@{ $res->{warnings} }) {
        print "  warn: $w\n";
    }
}

printf "  %d pages, %d skipped, %d warnings (%s)\n",
    $res->{pages}, $n_skip, $n_warn, join(' ', @{ $res->{roots} });

exit(($strict && $n_warn) ? 1 : 0);
