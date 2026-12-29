package Build;
# Walk the source tree, render pages and per-directory indexes.

use strict;
use warnings;
use File::Find;
use File::Basename qw(basename dirname);
use File::Path qw(make_path remove_tree);
use File::Spec;
use Util qw(slurp subsplat escape_html escape_attr title_from_filename);
use Parse ();
use Render ();
use Markdown ();

my @CONTENT_ROOTS = qw(
    Playbooks Bestiary Magic SparkTables Adventures Lands Trappings Rules
);

our $DEST;
my $TEMPLATES;
my $TEMPLATE_DIR;

my @SKIP_DIRS = qw(.git _REF _HTML REF .mimocode docs node_modules);
my %SKIP_FILE = map { $_ => 1 } qw(CONTRIBUTING.md LICENSE.md);

sub build {
    my (%opt) = @_;
    my $src    = File::Spec->rel2abs($opt{src}  // die 'src required');
    my $dest   = File::Spec->rel2abs($opt{dest} // die 'dest required');
    my $only   = $opt{only};
    my $clean  = $opt{clean};
    my $strict = $opt{strict} // 0;

    $TEMPLATE_DIR = $opt{templates};
    $TEMPLATES    = undef;

    Parse::reset_warnings();
    $DEST = $dest;

    if ($clean && -d $dest) {
        remove_tree($dest);
    }
    make_path($dest);

    my @roots = @CONTENT_ROOTS;
    if ($only) {
        @roots = grep { lc $_ eq lc $only } @CONTENT_ROOTS;
        die "Unknown --only '$only' (want: @CONTENT_ROOTS)\n" unless @roots;
    }

    # outdir -> [ {name,label,href,kind}, ... ]
    my %dir_entries;
    $dir_entries{$dest} = [];

    my $pages   = 0;
    my $skipped = 0;

    for my $root (@roots) {
        my $in_root = File::Spec->catdir($src, $root);
        unless (-d $in_root) {
            warn "skip missing tree: $root\n";
            next;
        }
        _register_dir(\%dir_entries, $dest, $root, $root);

        find(
            {
                wanted => sub {
                    my $in_path = $File::Find::name;
                    return if $in_path eq $in_root;

                    my $base = basename($in_path);

                    if (-d $in_path) {
                        if (grep { $_ eq $base } @SKIP_DIRS) {
                            $File::Find::prune = 1;
                            return;
                        }
                        my $rel     = File::Spec->abs2rel($in_path, $src);
                        my $out_dir = File::Spec->catdir($dest, split m{/}, $rel);
                        make_path($out_dir);
                        $dir_entries{$out_dir} ||= [];
                        _register_dir(\%dir_entries, $dest, $rel, $base);
                        return;
                    }

                    return unless -f $in_path;
                    return if $base =~ /^\./;
                    return if $SKIP_FILE{$base};
                    # INDEX.md is merged into the dir index, not its own page
                    return if $base eq 'INDEX.md';

                    my ($ext) = $base =~ /(\.[^.]+)$/;
                    $ext = lc($ext // '');
                    unless ($ext eq '.txt' || $ext eq '.md') {
                        $skipped++;
                        return;
                    }

                    my $rel      = File::Spec->abs2rel($in_path, $src);
                    my $out_rel  = $rel;
                    $out_rel =~ s/\.[^.]+$/.html/;
                    my $out_file = File::Spec->catfile($dest, split m{/}, $out_rel);

                    my $ok = eval {
                        _render_file($in_path, $rel, $out_file, \%dir_entries);
                        1;
                    };
                    if (!$ok) {
                        warn "FAIL $rel: $@";
                        return;
                    }
                    $pages++;
                },
                no_chdir => 1,
            },
            $in_root
        );
    }

    # Top-level .md at the repo root (e.g. README.md). INDEX.md is merged instead.
    for my $in_path (sort glob(File::Spec->catfile($src, '*.md'))) {
        my $base = basename($in_path);
        next if $SKIP_FILE{$base} || $base eq 'INDEX.md';
        my $out_rel = $base;
        $out_rel =~ s/\.md$/.html/;
        my $out_file = File::Spec->catfile($dest, $out_rel);
        my $ok = eval {
            _render_file($in_path, $base, $out_file, \%dir_entries);
            1;
        };
        if (!$ok) {
            warn "FAIL $base: $@";
            next;
        }
        $pages++;
    }

    # Root landing page: INDEX.md merged with a pure listing.
    _write_root_index($src, $dest, \%dir_entries);

    # Per-directory indexes (two-phase: all entries now known).
    for my $out_dir (sort keys %dir_entries) {
        my $idx = File::Spec->catfile($out_dir, 'index.html');
        next if -e $idx;
        _write_dir_index($src, $dest, $out_dir, $dir_entries{$out_dir});
    }

    # Shared stylesheet
    my $css_src = _template_file('style.css');
    if (-e $css_src) {
        subsplat(File::Spec->catfile($dest, 'style.css'), slurp($css_src));
    }

    return {
        pages    => $pages,
        skipped  => $skipped,
        warnings => Parse::warnings(),
        roots    => \@roots,
    };
}

# ---------------------------------------------------------------- files

sub _render_file {
    my ($in_path, $rel, $out_file, $dir_entries) = @_;

    my ($ext) = $rel =~ /(\.[^.]+)$/;
    $ext = lc($ext // '');

    my ($body, $title);
    if ($ext eq '.md') {
        $title = _title_from_md($in_path);
        $body  = Markdown::to_html(slurp($in_path));
    }
    else {
        my $data = Parse::parse_file($in_path, $rel);
        $title = Render::title_of($data, $rel);
        $body  = Render::body($data, $rel);
    }

    my $html = _wrap($out_file, $title, $body);
    subsplat($out_file, $html);

    my $parent = dirname($out_file);
    $dir_entries->{$parent} ||= [];
    my ($out_name) = (File::Spec->splitpath($out_file))[2];
    # .md files are listed by filename (README.md); .txt by their page title
    my $label = $ext eq '.md' ? basename($rel) : $title;
    push @{ $dir_entries->{$parent} }, {
        name  => $out_name,
        label => $label,
        href  => $out_name,
        kind  => 'file',
    };
    return 1;
}

sub _title_from_md {
    my ($path) = @_;
    my $text = slurp($path);
    return $1 if $text =~ /^#{1,2}\s+(.+)$/m;
    return title_from_filename(basename($path));
}

sub _register_dir {
    my ($dir_entries, $dest, $rel, $base) = @_;
    my $parent_rel = dirname($rel);
    my $parent_out = $dest;
    if ($parent_rel ne '.' && $parent_rel ne '') {
        $parent_out = File::Spec->catdir($dest, split m{/}, $parent_rel);
    }
    $dir_entries->{$parent_out} ||= [];
    push @{ $dir_entries->{$parent_out} }, {
        name  => $base,
        label => $base,
        href  => "$base/index.html",
        kind  => 'dir',
    };
}

# ---------------------------------------------------------------- templates

sub _default_template_dir {
    return File::Spec->catdir(dirname(__FILE__), '..', 'templates');
}

# Personal template dir first, built-in defaults for anything missing.
sub _template_file {
    my ($name) = @_;
    if (defined $TEMPLATE_DIR) {
        my $p = File::Spec->catfile($TEMPLATE_DIR, $name);
        return $p if -f $p;
    }
    return File::Spec->catfile(_default_template_dir(), $name);
}

sub _templates {
    return {
        page  => slurp(_template_file('page.html')),
        index => slurp(_template_file('index.html')),
    };
}

sub _wrap {
    my ($out_file, $title, $body) = @_;
    $TEMPLATES ||= _templates();

    my $depth = _depth_of($out_file);
    my $root  = '../' x $depth;
    $root = './' if $root eq '';

    my $crumbs = _breadcrumbs($out_file, $title);
    my $page   = $TEMPLATES->{page};
    my $t      = escape_html($title);
    $page =~ s/\{\{root\}\}/$root/g;
    $page =~ s/\{\{title\}\}/$t/g;
    $page =~ s/\{\{breadcrumbs\}\}/$crumbs/g;
    $page =~ s/\{\{content\}\}/$body/g;
    return $page;
}

sub _depth_of {
    my ($file) = @_;
    my $rel = File::Spec->abs2rel($file, $DEST);
    my @parts = split m{/}, $rel;
    return scalar(@parts) - 1;
}

sub _breadcrumbs {
    my ($out_file, $title) = @_;
    my $rel   = File::Spec->abs2rel($out_file, $DEST);
    my @parts = split m{/}, $rel;
    pop @parts;
    my $depth = scalar @parts;

    my @bits;
    my $root = '../' x $depth;
    $root = './' if $root eq '';
    push @bits, qq{<a href="${root}index.html">Home</a>};

    for my $i (0 .. $#parts) {
        my $up = '../' x ($depth - $i - 1);
        $up = './' if $up eq '';
        my $label = escape_html($parts[$i]);
        if ($i == $#parts) {
            push @bits, "<span>$label</span>";
        }
        else {
            # $up already ascends to the directory that parts[$i] names
            push @bits, qq{<a href="${up}index.html">$label</a>};
        }
    }
    return join(' <span class="sep">/</span> ', @bits);
}

# ---------------------------------------------------------------- indexes

sub _write_root_index {
    my ($src, $dest, $dir_entries) = @_;
    $DEST = $dest;
    my $idx = File::Spec->catfile($dest, 'index.html');

    my $body = '<h1>Clichepedia</h1>';
    $body .= _with_index_md($src, _listing_block($dir_entries->{$dest} || []));

    subsplat($idx, _wrap($idx, 'Clichepedia', $body));
    return 1;
}

sub _write_dir_index {
    my ($src, $dest, $out_dir, $entries) = @_;
    $DEST = $dest;
    my $idx = File::Spec->catfile($out_dir, 'index.html');

    my $title = basename($out_dir);
    my $body  = '<h1>' . escape_html($title) . '</h1>';

    # README/ABOUT stay as their own pages, listed like any other file
    my $src_rel = File::Spec->abs2rel($out_dir, $dest);
    my $src_dir = ($src_rel eq '.' || $src_rel eq '') ? $src : File::Spec->catdir($src, split m{/}, $src_rel);
    $body .= _with_index_md($src_dir, _listing_block($entries));

    subsplat($idx, _wrap($idx, $title, $body));
}

# Generated Contents listing: heading + entry list ('' if nothing to list).
sub _listing_block {
    my ($entries) = @_;
    my $list = _entry_list($entries);
    return '' if $list eq '';
    return "\n<h2>Contents</h2>\n" . $list;
}

# Merge a directory's INDEX.md (if any) with the generated listing.
# Marker form: <INSERT INDEX HERE> is replaced by the listing; otherwise
# the listing is appended below the INDEX.md content.
# A leading '# heading' in INDEX.md is dropped: the page h1 is the dir name.
sub _with_index_md {
    my ($src_dir, $listing) = @_;
    my $p = File::Spec->catfile($src_dir, 'INDEX.md');
    return $listing unless -e $p;

    my $text = slurp($p);
    $text =~ s/^#[^\n]*\n//;

    # Split on the marker in the source: Markdown would escape the literal.
    my $marker = '<INSERT INDEX HERE>';
    if (index($text, $marker) >= 0) {
        my ($pre, $post) = split /\Q$marker\E/, $text, 2;
        my $html = "\n" . Markdown::to_html($pre);
        $html .= $listing;
        my $post_html = Markdown::to_html($post);
        $html .= "\n" . $post_html if $post_html ne '';
        return $html;
    }
    return "\n" . Markdown::to_html($text) . $listing;
}

sub _entry_list {
    my ($entries) = @_;
    return '' unless $entries && @$entries;

    my @dirs  = sort { lc $a->{label} cmp lc $b->{label} } grep { $_->{kind} eq 'dir' }  @$entries;
    my @files = sort { lc $a->{label} cmp lc $b->{label} } grep { $_->{kind} eq 'file' } @$entries;

    my $h = '<ul class="entries">';
    for my $d (@dirs) {
        $h .= "\n<li class=\"dir\"><a href=\"" . escape_attr($d->{href}) . '">'
            . escape_html($d->{label}) . '/</a></li>';
    }
    for my $f (@files) {
        $h .= "\n<li class=\"file\"><a href=\"" . escape_attr($f->{href}) . '">'
            . escape_html($f->{label}) . '</a></li>';
    }
    $h .= '</ul>';
    return $h;
}

1;
