package Render;
# Parsed data -> HTML body fragments.

use strict;
use warnings;
use Util qw(escape_html escape_attr title_from_filename);
use Markdown ();

sub title_of {
    my ($data, $rel) = @_;
    return $data->{title} if defined $data->{title} && $data->{title} ne '';
    return $data->{name}  if defined $data->{name}  && $data->{name}  ne '';
    my ($base) = (split m{/}, $rel)[-1];
    return title_from_filename($base // 'Page');
}

sub body {
    my ($data, $rel) = @_;
    my $type = $data->{type} // 'loose';
    my $fn   = {
        playbook => \&render_playbook,
        bestiary => \&render_bestiary,
        grimoire => \&render_grimoire,
        spark    => \&render_spark,
        loose    => \&render_loose,
    }->{$type} || \&render_loose;
    return $fn->($data, $rel);
}

# ---------------------------------------------------------------- playbook

sub render_playbook {
    my ($d) = @_;
    my $h = '<article class="playbook">';

    $h .= '<h1>' . escape_html($d->{title}) . '</h1>';

    my @stats;
    push @stats, 'Tier: ' . escape_html($d->{tier}) if $d->{tier};
    push @stats, map { escape_html($_) } @{ $d->{stats} };
    $h .= '<p class="statline"><b>' . join(' | ', @stats) . '</b></p>' if @stats;

    for my $m (@{ $d->{meta} }) {
        $h .= '<p class="meta"><b>' . escape_html($m->{label}) . ':</b> '
            . escape_html($m->{value}) . '</p>';
    }

    $h .= '<p class="desc">' . escape_html($d->{description}) . '</p>' if $d->{description};

    if (@{ $d->{cantrips} }) {
        $h .= '<h2>Cantrips</h2><ul class="cantrips">';
        $h .= "\n<li>" . escape_html($_) . "</li>" for @{ $d->{cantrips} };
        $h .= '</ul>';
    }

    for my $mv (@{ $d->{moves} }) {
        my $head = "$mv->{num}) " . $mv->{name};
        $head .= ' <span class="tag">(' . escape_html($mv->{tag}) . ')</span>' if $mv->{tag} ne '';
        $h .= '<section class="move"><h3>' . $head . '</h3>';
        $h .= '<p>' . move_lines($mv) . '</p>';
        $h .= '</section>';
    }

    $h .= '</article>';
    return $h;
}

sub move_lines {
    my ($mv) = @_;
    my @bits;
    for my $line (@{ $mv->{lines} }) {
        if ($line =~ /^(WIN|HIT|MISS)\s*:\s*(.+)$/i) {
            push @bits, '<b>' . uc($1) . ':</b> ' . escape_html($2);
        }
        else {
            push @bits, escape_html($line);
        }
    }
    return join "<br>\n", @bits;
}

# ---------------------------------------------------------------- bestiary

sub render_bestiary {
    my ($d) = @_;
    my $h = '<article class="bestiary">';
    $h .= '<h1>' . escape_html($d->{title}) . '</h1>';

    if (@{ $d->{fields} }) {
        $h .= '<dl class="fields">';
        for my $f (@{ $d->{fields} }) {
            $h .= '<dt>' . escape_html($f->{key}) . '</dt><dd>'
                . escape_html($f->{value}) . '</dd>';
        }
        $h .= '</dl>';
    }

    for my $sec (@{ $d->{sections} }) {
        $h .= '<h2>' . escape_html($sec->{name}) . '</h2>';
        my $has_num = grep { $_->{kind} eq 'num' } @{ $sec->{items} };
        my $has_bul = grep { $_->{kind} eq 'bullet' } @{ $sec->{items} };

        if ($has_num) {
            $h .= '<ol>';
            $h .= "\n<li>" . escape_html($_->{text}) . "</li>" for @{ $sec->{items} };
            $h .= '</ol>';
        }
        elsif ($has_bul) {
            $h .= '<ul>';
            for my $it (@{ $sec->{items} }) {
                my $t = escape_html($it->{text});
                $t = "<b>$1:</b> $2" if $it->{text} =~ /^([^:]+):\s*(.+)$/ && $it->{kind} eq 'bullet';
                $h .= "\n<li>" . $t . "</li>";
            }
            $h .= '</ul>';
        }
        else {
            $h .= '<p>' . join(' ', map { escape_html($_->{text}) } @{ $sec->{items} }) . '</p>';
        }
    }

    $h .= '</article>';
    return $h;
}

# ---------------------------------------------------------------- grimoire

sub render_grimoire {
    my ($d) = @_;
    my $h = '<article class="grimoire">';
    $h .= '<h1>' . escape_html($d->{title}) . '</h1>';
    $h .= '<p class="desc">' . _prose($d->{description}) . '</p>' if $d->{description};

    if (@{ $d->{cantrips} }) {
        $h .= '<h2>Cantrips</h2><ul class="cantrips">';
        $h .= "\n<li>" . escape_html($_) . "</li>" for @{ $d->{cantrips} };
        $h .= '</ul>';
    }

    my $last_section;
    for my $sp (@{ $d->{spells} }) {
        my $sec = $sp->{section};
        if (defined $sec && (!defined $last_section || $sec ne $last_section)) {
            $h .= '<h2 class="tier">' . escape_html($sec) . '</h2>';
            $last_section = $sec;
        }
        my $head = "$sp->{num}) " . $sp->{name};
        $head .= ' <span class="tag">(' . escape_html($sp->{tag}) . ')</span>' if $sp->{tag} ne '';
        $h .= '<section class="spell"><h3>' . $head . '</h3>';
        $h .= '<p>' . move_lines($sp) . '</p>';
        $h .= '</section>';
    }

    $h .= '</article>';
    return $h;
}

sub _prose {
    my ($text) = @_;
    return '' unless defined $text && length $text;
    my @paras = split /\n{2,}/, $text;
    return join '', map { '<p>' . escape_html($_) . '</p>' } @paras;
}

# ---------------------------------------------------------------- spark

sub render_spark {
    my ($d) = @_;
    my $h = '<article class="spark">';
    $h .= '<h1>' . escape_html($d->{title}) . '</h1>';
    $h .= '<p class="blurb">' . _prose_inline($d->{blurb}) . '</p>' if $d->{blurb};

    my @anchors;
    my $i = 0;
    for my $sec (@{ $d->{sections} }) {
        $i++;
        my $id = 's' . $i;
        push @anchors, { id => $id, title => $sec->{title} } if $sec->{title} ne '';
    }
    if (@anchors) {
        $h .= '<p class="toc">';
        $h .= join ' · ',
            map { '<a href="#' . $_->{id} . '">' . escape_html($_->{title}) . '</a>' } @anchors;
        $h .= '</p>';
    }

    $i = 0;
    for my $sec (@{ $d->{sections} }) {
        $i++;
        my $id = 's' . $i;
        if ($sec->{title} ne '') {
            $h .= '<h2 id="' . $id . '">' . escape_html($sec->{title}) . '</h2>';
        }
        $h .= render_spark_body($sec->{body});
    }

    $h .= '</article>';
    return $h;
}

sub render_spark_body {
    my ($body) = @_;
    my $h = '';
    for my $el (@$body) {
        my $kind = $el->{kind} // '';
        if ($kind eq 'sub') {
            $h .= '<h3>' . escape_html($el->{title}) . '</h3>';
            if ($el->{items} && @{ $el->{items} }) {
                $h .= '<ol>';
                $h .= "\n<li>" . inline_tokens($_) . "</li>" for @{ $el->{items} };
                $h .= '</ol>';
            }
        }
        elsif ($kind eq 'grid') {
            $h .= '<table class="d66"><tbody>';
            for my $row (@{ $el->{rows} }) {
                $h .= '<tr>' . join('', map { '<td>' . inline_tokens($_) . '</td>' } @$row) . '</tr>';
            }
            $h .= '</tbody></table>';
        }
        elsif ($kind eq 'items') {
            $h .= '<ol>';
            $h .= "\n<li>" . inline_tokens($_) . "</li>" for @{ $el->{items} };
            $h .= '</ol>';
        }
        elsif ($kind eq 'para') {
            $h .= '<p>' . _prose_inline($el->{text}) . '</p>';
        }
    }
    return $h;
}

sub _prose_inline {
    my ($text) = @_;
    return '' unless defined $text && length $text;
    return inline_tokens($text);
}

# colour [PLACEHOLDERS] used in adventure premises
sub inline_tokens {
    my ($s) = @_;
    $s = escape_html($s // '');
    $s =~ s/\[([^\]]+)\]/<span class="tok">[$1]<\/span>/g;
    return $s;
}

# ---------------------------------------------------------------- loose

sub render_loose {
    my ($d) = @_;
    my $text = $d->{text} // '';
    if ($text =~ /^\s*</) {
        return $text;    # already HTML-ish, leave it
    }
    return Markdown::to_html($text);
}

1;
