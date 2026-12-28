package Markdown;
# Minimal markdown to HTML. Handles the shapes actually present in this repo:
# headings, paragraphs, lists, fenced code, blockquotes, pipe tables, inline marks.

use strict;
use warnings;
use Util qw(escape_html escape_attr);

sub to_html {
    my ($text) = @_;
    return '' unless defined $text && length $text;
    $text =~ s/\r\n/\n/g;
    $text =~ s/\r/\n/g;

    my @lines = split /\n/, $text, -1;
    my @out;
    my @para;
    my $in_list  = '';
    my $in_code  = 0;
    my $code_buf = '';
    my $code_lang = '';

    my $flush_para = sub {
        return unless @para;
        my $body = inline(join(' ', @para));
        push @out, "<p>$body</p>";
        @para = ();
    };

    my $close_list = sub {
        return unless $in_list;
        push @out, "</$in_list>";
        $in_list = '';
    };

    my $flush_code = sub {
        return unless $in_code;
        my $cls = $code_lang ne '' ? ' class="language-' . escape_attr($code_lang) . '"' : '';
        push @out, "<pre><code$cls>" . escape_html($code_buf) . "</code></pre>";
        $in_code   = 0;
        $code_lang = '';
        $code_buf  = '';
    };

    my @table_buf;
    my $flush_table = sub {
        return unless @table_buf;
        push @out, render_table(@table_buf);
        @table_buf = ();
    };

    for my $line (@lines) {
        if ($line =~ /^```(.*)$/) {
            $flush_table->();
            $flush_para->();
            $close_list->();
            if (!$in_code) {
                $in_code   = 1;
                $code_lang = _trim($1);
                $code_buf  = '';
            }
            else {
                $flush_code->();
            }
            next;
        }

        if ($in_code) {
            $code_buf .= $line . "\n";
            next;
        }

        # Pipe table rows
        if ($line =~ /^\s*\|/) {
            $flush_para->();
            $close_list->();
            push @table_buf, $line;
            next;
        }
        $flush_table->();

        if ($line =~ /^\s*$/) {
            $flush_para->();
            $close_list->();
            next;
        }

        if ($line =~ /^(#{1,6})\s+(.*?)\s*#*\s*$/) {
            $flush_para->();
            $close_list->();
            my $level = length($1);
            push @out, "<h$level>" . inline($2) . "</h$level>";
            next;
        }

        if ($line =~ /^(?:-\s*-+\s*|\*\s*\*+\s*|_\s*_+\s*)$/) {
            $flush_para->();
            $close_list->();
            push @out, "<hr>";
            next;
        }

        if ($line =~ /^>\s?(.*)$/) {
            $flush_para->();
            $close_list->();
            push @out, "<blockquote><p>" . inline($1) . "</p></blockquote>";
            next;
        }

        if ($line =~ /^\s*[-*+]\s+(.*)$/) {
            $flush_para->();
            if ($in_list ne 'ul') {
                $close_list->();
                push @out, "<ul>";
                $in_list = 'ul';
            }
            push @out, "  <li>" . inline($1) . "</li>";
            next;
        }

        if ($line =~ /^\s*(\d+)[\.\)]\s+(.*)$/) {
            $flush_para->();
            if ($in_list ne 'ol') {
                $close_list->();
                push @out, "<ol start=\"$1\">";
                $in_list = 'ol';
            }
            push @out, "  <li>" . inline($2) . "</li>";
            next;
        }

        $close_list->();
        push @para, _trim($line);
    }

    $flush_code->();
    $flush_table->();
    $flush_para->();
    $close_list->();

    return join("\n", @out) . "\n";
}

sub render_table {
    my (@rows) = @_;
    return '' unless @rows;

    my @parsed;
    for my $raw (@rows) {
        my $r = $raw;
        $r =~ s/^\s*\|\s*//;
        $r =~ s/\s*\|\s*$//;
        push @parsed, [ split /\s*\|\s*/, $r, -1 ];
    }

    my $has_head = 0;
    if (@parsed > 1 && @{ $parsed[1] } && !grep { $_ !~ /^:?-{3,}:?$/ } @{ $parsed[1] }) {
        $has_head = 1;
    }

    my $html = '<table>';
    my $row  = 0;
    if ($has_head) {
        $html .= '<thead><tr>'
            . join('', map { '<th>' . inline($_) . '</th>' } @{ $parsed[0] })
            . '</tr></thead>';
        $row = 2;
    }
    $html .= '<tbody>';
    for (; $row < @parsed; $row++) {
        my $cells = $parsed[$row];
        next if @$cells && !grep { $_ !~ /^:?-{3,}:?$/ } @$cells;    # stray separator
        $html .= '<tr>' . join('', map { '<td>' . inline($_) . '</td>' } @$cells) . '</tr>';
    }
    $html .= '</tbody></table>';
    return $html;
}

sub inline {
    my ($s) = @_;
    $s = '' unless defined $s;

    my @spans;
    $s =~ s{`([^`]+)`}{
        push @spans, '<code>' . escape_html($1) . '</code>';
        "\x00SPAN" . $#spans . "\x00";
    }ge;

    $s = escape_html($s);

    $s =~ s{!\[([^\]]*)\]\(([^)\s]+)\)}{'<img src="' . escape_attr($2) . '" alt="' . escape_attr($1) . '">'}ge;
    $s =~ s{\[([^\]]+)\]\(([^)\s]+)\)}{'<a href="' . escape_attr($2) . '">' . $1 . '</a>'}ge;

    $s =~ s{\*\*\*(.+?)\*\*\*}{<strong><em>$1</em></strong>}g;
    $s =~ s{___(.+?)___}{<strong><em>$1</em></strong>}g;
    $s =~ s{\*\*(.+?)\*\*}{<strong>$1</strong>}g;
    $s =~ s{__(.+?)__}{<strong>$1</strong>}g;
    $s =~ s{\*([^*]+)\*}{<em>$1</em>}g;
    $s =~ s{\b_([^_]+)_\b}{<em>$1</em>}g;
    $s =~ s{~~(.+?)~~}{<del>$1</del>}g;

    $s =~ s{\x00SPAN(\d+)\x00}{$spans[$1]}ge;
    return $s;
}

sub _trim {
    my ($s) = @_;
    $s =~ s/^\s+//;
    $s =~ s/\s+$//;
    return $s;
}

1;
