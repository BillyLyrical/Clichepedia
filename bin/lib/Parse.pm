package Parse;
# Content parsers. Each returns a structured hashref; Render.pm turns those
# into HTML. Kind is chosen from the top-level tree name.

use strict;
use warnings;
use Util qw(slurp clean_line);

our @WARNINGS;

my %PARSER_FOR = (
    Playbooks   => \&parse_playbook,
    Bestiary    => \&parse_bestiary,
    Magic       => \&parse_grimoire,
    SparkTables => \&parse_spark,
    Adventures  => \&parse_spark,
);

my @KEYS = qw(Signature Caster Population Armour Heart Size Morale);

# Section breaks that end a cantrip block (canonical: bare "Spells" / "Tier I").
sub _is_section_break {
    my ($l) = @_;
    return 1 if $l =~ /^Spells?\s*:?\s*$/i;
    return 1 if $l =~ /^Tier\s+[IVX0-9]+\b/i;
    return 1 if $l =~ /^#{1,4}\s*(Spells?|Tier\s+[IVX0-9]+)\b/i;
    return 0;
}

# Canonical cantrip header: "Cantrips:" (optionally with a parenthetical note).
sub _is_cantrips_header {
    my ($l) = @_;
    return 1 if $l =~ /^#{1,4}\s*Cantrips\b/i;
    return 1 if $l =~ /^Cantrips\b/i;
    return 0;
}

sub parse_file {
    my ($path, $rel) = @_;
    my ($root) = split m{/}, $rel;
    my $text = slurp($path);
    my $parser = $PARSER_FOR{$root} || \&parse_loose;
    return $parser->($text, $rel);
}

sub warn_at {
    my ($rel, $ln, $msg) = @_;
    push @WARNINGS, "$rel:$ln: $msg";
    return;
}

sub warnings { \@WARNINGS }
sub reset_warnings { @WARNINGS = (); return; }

# ---------------------------------------------------------------- Playbook
#
# [II] Name | Heart: 3
# Caster: ...
# Signature: ...
# <description>
# Cantrips:
# - ...
# 1) Move Name (Category +STAT)
# <body>
#  WIN: ... / HIT: ... / MISS: ...

sub parse_playbook {
    my ($text, $rel) = @_;
    my @lines = split /\n/, $text;
    my %d = (
        type        => 'playbook',
        title       => '',
        tier        => '',
        stats       => [],
        meta        => [],
        description => '',
        cantrips    => [],
        moves       => [],
    );

    my $state   = 'header';
    my @desc;
    my $move;
    my $ln = 0;

    for my $raw (@lines) {
        $ln++;
        my $l = clean_line($raw);
        next if $l eq '' && $state ne 'desc';

        if ($state eq 'header') {
            if ($l =~ /^\[([^\]]+)\]\s*(.+)$/) {
                my ($tier, $rest) = ($1, $2);
                $d{tier} = $tier;
                my @parts = split /\s*\|\s*/, $rest;
                $d{title} = shift(@parts) // '';
                $d{stats} = \@parts;
                next;
            }
            if ($l =~ /^(Signature|Caster|Population|Gear|Look|Drive)\s*:\s*(.+)$/i) {
                push @{ $d{meta} }, { label => ucfirst lc $1, value => $2 };
                next;
            }
            if (_is_cantrips_header($l)) {
                $state = 'cantrips';
                my ($inline) = $l =~ /^.*Cantrips\b\s*:?\s*(.*)$/i;
                $inline =~ s/^\(.*?\)\s*:?\s*//;
                if ($inline =~ /\S/) {
                    warn_at($rel, $ln, "inline cantrips (want 6 bullets)");
                    push @{ $d{cantrips} }, _split_cantrips($inline);
                }
                next;
            }
            if ($l =~ /^1\)\s+(.+)$/) {
                $state = 'moves';
                $move = _start_move(1, $1);
                push @{ $d{moves} }, $move;
                next;
            }
            $state = 'desc';
            push @desc, $l;
            next;
        }

        if ($state eq 'desc') {
            if ($l eq '') {
                if (@desc) {
                    $d{description} = join ' ', @desc;
                    @desc = ();
                    $state = 'post-desc';
                }
                next;
            }
            if (_is_cantrips_header($l)) {
                $d{description} = join ' ', @desc;
                @desc = ();
                $state = 'cantrips';
                my ($inline) = $l =~ /^.*Cantrips\b\s*:?\s*(.*)$/i;
                $inline =~ s/^\(.*?\)\s*:?\s*//;
                if ($inline =~ /\S/) {
                    warn_at($rel, $ln, "inline cantrips (want 6 bullets)");
                    push @{ $d{cantrips} }, _split_cantrips($inline);
                }
                next;
            }
            if ($l =~ /^1\)\s+(.+)$/) {
                $d{description} = join ' ', @desc;
                @desc = ();
                $state = 'moves';
                $move = _start_move(1, $1);
                push @{ $d{moves} }, $move;
                next;
            }
            push @desc, $l;
            next;
        }

        if ($state eq 'post-desc') {
            if (_is_cantrips_header($l)) {
                $state = 'cantrips';
                my ($inline) = $l =~ /^.*Cantrips\b\s*:?\s*(.*)$/i;
                $inline =~ s/^\(.*?\)\s*:?\s*//;
                if ($inline =~ /\S/) {
                    warn_at($rel, $ln, "inline cantrips (want 6 bullets)");
                    push @{ $d{cantrips} }, _split_cantrips($inline);
                }
                next;
            }
            if ($l =~ /^1\)\s+(.+)$/) {
                $state = 'moves';
                $move = _start_move(1, $1);
                push @{ $d{moves} }, $move;
                next;
            }
            # stray prose between desc and moves - append to description
            $d{description} .= ($d{description} ? ' ' : '') . $l;
            next;
        }

        if ($state eq 'cantrips') {
            if ($l =~ /^1\)\s+(.+)$/) {
                $state = 'moves';
                $move = _start_move(1, $1);
                push @{ $d{moves} }, $move;
                next;
            }
            if (_is_section_break($l)) {
                $state = 'moves';    # section break; next line should be move 1
                next;
            }
            if ($l =~ /^-\s+(.+)$/) {
                push @{ $d{cantrips} }, $1;
                next;
            }
            if (_is_cantrips_header($l)) {
                my ($inline) = $l =~ /^.*Cantrips\b\s*:?\s*(.*)$/i;
                $inline =~ s/^\(.*?\)\s*:?\s*//;
                if ($inline =~ /\S/) {
                    warn_at($rel, $ln, "inline cantrips (want 6 bullets)");
                    push @{ $d{cantrips} }, _split_cantrips($inline);
                }
                next;
            }
            warn_at($rel, $ln, "stray line in cantrips: $l");
            next;
        }

        if ($state eq 'moves') {
            if ($l =~ /^([0-9]+)\)\s+(.+)$/) {
                $move = _start_move($1, $2);
                push @{ $d{moves} }, $move;
                next;
            }
            if ($move) {
                push @{ $move->{lines} }, $l;
                if ($l =~ /^(WIN|HIT|MISS)\s*:\s*(.+)$/i) {
                    push @{ $move->{outcomes} }, { label => uc $1, text => $2 };
                }
                next;
            }
            warn_at($rel, $ln, "text before move 1");
        }
    }

    if ($state eq 'desc' && @desc) {
        $d{description} = join ' ', @desc;
    }

    my $n = @{ $d{moves} };
    warn_at($rel, 0, "expected 6 moves, got $n") unless $n == 6;
    # Cantrip block is optional (Class-prompt); only lint a present block.
    my $c = @{ $d{cantrips} };
    warn_at($rel, 0, "expected 6 cantrips, got $c") if $c && $c != 6;

    return \%d;
}

sub _split_cantrips {
    my ($s) = @_;
    $s =~ s/^\s+|\s+$//g;
    return () if $s eq '';
    # one-liners are semicolon-separated
    my @parts = split /\s*;\s*/, $s;
    return grep { /\S/ } @parts;
}

sub _start_move {
    my ($num, $head) = @_;
    my ($name, $tag) = ($head, '');
    if ($head =~ /^(.+?)\s*\(([^()]+)\)\s*$/) {
        ($name, $tag) = ($1, $2);
    }
    return {
        num      => $num,
        name     => $name,
        tag      => $tag,
        lines    => [],
        outcomes => [],
    };
}

# ---------------------------------------------------------------- Bestiary
#
# NAME: Ogre
# HEART: 4
# ...
#
# ATTACKS:
# - item
# TACTICS:
# 1) item
# DESCRIPTION:
# prose

sub parse_bestiary {
    my ($text, $rel) = @_;
    my @lines = split /\n/, $text;
    my %d = (
        type     => 'bestiary',
        title    => '',
        fields   => [],
        sections => [],
    );

    my $sec;
    my $ln     = 0;
    my $in_desc = 0;

    for my $raw (@lines) {
        $ln++;
        my $l = clean_line($raw);

        if ($l eq '') {
            $in_desc = 0 if $in_desc && $sec && @{ $sec->{items} };
            next;
        }

        # Section header: all-caps word(s) ending in colon, alone on the line
        if ($l =~ /^([A-Z][A-Z0-9 \/\&\-]{1,40}):\s*$/) {
            $sec = { name => $1, items => [] };
            push @{ $d{sections} }, $sec;
            $in_desc = (uc $1 eq 'DESCRIPTION');
            next;
        }

        # Header field: KEY: value (before any section, or KEY: in the open)
        if (!$sec && $l =~ /^([A-Za-z][A-Za-z0-9 \/\&\-]{0,40}):\s*(.+)$/) {
            my ($k, $v) = ($1, $2);
            push @{ $d{fields} }, { key => uc $k, value => $v };
            $d{title} = $v if uc $k eq 'NAME' || $d{title} eq '';
            next;
        }

        # Same-line section header: KEY: value where key is a known section
        if (!$sec && $l =~ /^([A-Z][A-Z0-9 \/\&\-]{1,40}):\s*(.+)$/) {
            $sec = { name => $1, items => [ $2 ] };
            push @{ $d{sections} }, $sec;
            $in_desc = 0;
            next;
        }

        if ($sec) {
            if ($in_desc) {
                if (grep { $_->{kind} eq 'para' } @{ $sec->{items} }) {
                    $sec->{items}[-1]{text} .= ' ' . $l;
                }
                else {
                    push @{ $sec->{items} }, { kind => 'para', text => $l };
                }
                next;
            }
            if ($l =~ /^-\s+(.+)$/) {
                push @{ $sec->{items} }, { kind => 'bullet', text => $1 };
                next;
            }
            if ($l =~ /^\d+[\.\)]\s+(.+)$/) {
                push @{ $sec->{items} }, { kind => 'num', text => $1 };
                next;
            }
            push @{ $sec->{items} }, { kind => 'para', text => $l };
            next;
        }

        # prose before any section - not typical, stash as pseudo-section
        $sec = { name => 'DESCRIPTION', items => [ { kind => 'para', text => $l } ] };
        push @{ $d{sections} }, $sec;
        $in_desc = 1;
    }

    $d{title} ||= 'Bestiary entry';
    return \%d;
}

# ---------------------------------------------------------------- Grimoire
#
# # The Water Grimoire
# <prose>
# Cantrips
# - ...
# 1) Spell Name (I, Domain, STAT)
# When you ...
#  WIN: ... HIT: ... MISS: ...

sub parse_grimoire {
    my ($text, $rel) = @_;
    my @lines = split /\n/, $text;
    my %d = (
        type        => 'grimoire',
        title       => '',
        description => '',
        cantrips    => [],
        spells      => [],
    );

    my $state = 'head';
    my @desc;
    my $spell;
    my $ln = 0;

    for my $raw (@lines) {
        $ln++;
        my $l = clean_line($raw);

        if ($state eq 'head') {
            if ($l =~ /^#\s+(.+)$/) {
                $d{title} = $1;
                $state = 'desc';
                next;
            }
            if ($l eq '') {
                next;
            }
            $d{title} = $l;
            $state = 'desc';
            next;
        }

        if ($state eq 'desc') {
            if ($l eq '') {
                next if !@desc;
                if (@desc) {
                    # stay collecting; blank lines just separate
                    push @desc, '';
                    next;
                }
            }
            if (_is_cantrips_header($l)) {
                $state = 'cantrips';
                my ($inline) = $l =~ /^.*Cantrips\b\s*:?\s*(.*)$/i;
                $inline =~ s/^\(.*?\)\s*:?\s*//;
                if ($inline =~ /\S/) {
                    warn_at($rel, $ln, "inline cantrips (want 6 bullets)");
                    push @{ $d{cantrips} }, _split_cantrips($inline);
                }
                next;
            }
            if ($l =~ /^1\)\s+(.+)$/) {
                $state = 'spells';
                $spell = _start_spell(1, $1, $rel, $ln);
                push @{ $d{spells} }, $spell;
                next;
            }
            if ($l =~ /^#\s+(.+)$/) {
                $d{title} //= $1;
                next;
            }
            push @desc, $l;
            next;
        }

        if ($state eq 'cantrips') {
            if ($l =~ /^1\)\s+(.+)$/) {
                $state = 'spells';
                $spell = _start_spell(1, $1, $rel, $ln);
                push @{ $d{spells} }, $spell;
                next;
            }
            if (_is_section_break($l)) {
                $state = 'spells';    # "Spells" / "Tier I" heading; spells follow
                my $body = $l;
                $body =~ s/^#{1,4}\s*//;
                $body =~ s/:\s*$//;
                $d{current_section} = $body unless $body =~ /^Spells?$/i;
                next;
            }
            if ($l =~ /^-\s+(.+)$/) {
                push @{ $d{cantrips} }, $1;
                next;
            }
            if (_is_cantrips_header($l)) {
                my ($inline) = $l =~ /^.*Cantrips\b\s*:?\s*(.*)$/i;
                $inline =~ s/^\(.*?\)\s*:?\s*//;
                if ($inline =~ /\S/) {
                    warn_at($rel, $ln, "inline cantrips (want 6 bullets)");
                    push @{ $d{cantrips} }, _split_cantrips($inline);
                }
                next;
            }
            warn_at($rel, $ln, "stray line in cantrips: $l") if $l ne '';
            next;
        }

        if ($state eq 'spells') {
            if ($l =~ /^(\d+)\)\s+(.+)$/) {
                $spell = _start_spell($1, $2, $rel, $ln);
                $spell->{section} = $d{current_section} if defined $d{current_section};
                push @{ $d{spells} }, $spell;
                next;
            }
            if (_is_section_break($l)) {
                my $body = $l;
                $body =~ s/^#{1,4}\s*//;
                $body =~ s/:\s*$//;
                $d{current_section} = $body;
                next;
            }
            if ($spell) {
                push @{ $spell->{lines} }, $l;
                if ($l =~ /^\s*(WIN|HIT|MISS)\s*:\s*(.+)$/i) {
                    push @{ $spell->{outcomes} }, { label => uc $1, text => $2 };
                }
                next;
            }
        }
    }

    if ($state eq 'desc' && @desc) {
        $d{description} = join "\n", grep { /\S/ } @desc;
    }

    $d{title} ||= 'Grimoire';
    return \%d;
}

sub _start_spell {
    my ($num, $head, $rel, $ln) = @_;
    my ($name, $tag) = ($head, '');
    if ($head =~ /^(.+?)\s*\(([^()]+)\)\s*$/) {
        ($name, $tag) = ($1, $2);
    }
    return {
        num      => $num,
        name     => $name,
        tag      => $tag,
        lines    => [],
        outcomes => [],
    };
}

# ---------------------------------------------------------------- Spark / Adventures
#
# ===== Title =====   or   ====== Title ======
# <blurb>
# ===== Section =====  /  === SECTION ===  /  ===== Adventure 1 : Foo =====
# ### 1. Subsection
# 1. item
# A • B • C • D • E • F     (6x6 d66 list block)

sub parse_spark {
    my ($text, $rel) = @_;
    my @lines = split /\n/, $text;
    my %d = (
        type     => 'spark',
        title    => '',
        blurb    => '',
        sections => [],
    );

    my @blurb;
    my $sec;
    my $sub;
    my $grid_row;
    my $ln = 0;

    for my $raw (@lines) {
        $ln++;
        my $l = clean_line($raw);
        $l =~ s/\s*\/\/\s*$//;

        # Section / title rule
        if ($l =~ /^(={3,})\s*(.+?)\s*\1$/) {
            my $title = $2;
            next if $title eq '';

            if (!$d{title}) {
                $d{title} = $title;
                next;
            }
            $sec  = { title => $title, body => [] };
            $sub  = undef;
            push @{ $d{sections} }, $sec;
            next;
        }

        # subsection heading (keep source numbers, e.g. "1. Foundation")
        if ($l =~ /^(#{2,4})\s*(.+)$/) {
            my $t = $2;
            if ($sec) {
                $sub = { kind => 'sub', title => $t, items => [] };
                push @{ $sec->{body} }, $sub;
            }
            else {
                $sec = { title => $t, body => [] };
                push @{ $d{sections} }, $sec;
            }
            next;
        }

        # d66 bullet grid row: A • B • C • D • E • F
        if ($l =~ /•/ && $l =~ /•.*•/) {
            my @items = split /\s*•\s*/, $l;
            @items = grep { /\S/ } @items;
            if (@items) {
                my $host = $sub || $sec;
                if (!$host) {
                    $sec = { title => '', body => [] };
                    push @{ $d{sections} }, $sec;
                    $host = $sec;
                }
                # group consecutive grid rows together
                my $last = $host->{body}[-1];
                if ($last && $last->{kind} eq 'grid') {
                    push @{ $last->{rows} }, \@items;
                }
                elsif ($sub && $sub->{kind} eq 'sub') {
                    push @{ $sub->{grids} }, \@items;
                    push @{ $sub->{items} }, @items;
                }
                else {
                    push @{ $host->{body} }, { kind => 'grid', rows => [ \@items ] };
                }
            }
            next;
        }

        # numbered item
        if ($l =~ /^\d+[\.\)]\s+(.+)$/) {
            my $item = $1;
            if ($sub) {
                push @{ $sub->{items} }, $item;
            }
            elsif ($sec) {
                my $last = $sec->{body}[-1];
                if ($last && $last->{kind} eq 'items') {
                    push @{ $last->{items} }, $item;
                }
                else {
                    push @{ $sec->{body} }, { kind => 'items', items => [ $item ] };
                }
            }
            else {
                push @blurb, $item;
            }
            next;
        }

        # bullet item
        if ($l =~ /^[-*]\s+(.+)$/) {
            my $item = $1;
            if ($sub) {
                push @{ $sub->{items} }, $item;
            }
            elsif ($sec) {
                my $last = $sec->{body}[-1];
                if ($last && $last->{kind} eq 'items') {
                    push @{ $last->{items} }, $item;
                }
                else {
                    push @{ $sec->{body} }, { kind => 'items', items => [ $item ] };
                }
            }
            else {
                push @blurb, $item;
            }
            next;
        }

        # plain prose
        if ($l ne '') {
            if ($sub) {
                push @{ $sub->{items} }, $l;
            }
            elsif ($sec) {
                my $last = $sec->{body}[-1];
                if ($last && $last->{kind} eq 'para') {
                    $last->{text} .= ' ' . $l;
                }
                else {
                    push @{ $sec->{body} }, { kind => 'para', text => $l };
                }
            }
            else {
                push @blurb, $l;
            }
        }
    }

    $d{blurb} = join ' ', @blurb;
    $d{title} ||= 'Table';
    return \%d;
}

# ---------------------------------------------------------------- Loose fallback

sub parse_loose {
    my ($text, $rel) = @_;
    return {
        type  => 'loose',
        title => '',
        text  => $text,
    };
}

1;
