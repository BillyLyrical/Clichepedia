#!/usr/bin/env python3
"""Normalise cantrip blocks to canonical form.

Canonical (per user decision):
  Cantrips:
  - effect sentence one
  - ... exactly 6 bullets
  Named cantrips have the name stripped: 'Name: text' / 'Name - text' / 'Name (text)' -> 'text'
  Section markers after cantrips become bare 'Spells' / 'Tier I' etc.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]  # bin/tools -> repo root

APPLY = "--apply" in sys.argv

HEADER_RE = re.compile(r"^#{0,3}\s*Cantrips\b(.*)$", re.I)
MOVE_RE = re.compile(r"^(\d+)\)\s+(.+)$")
SECTION_RE = re.compile(r"^#{0,3}\s*(Spells?|Tier\s+[IVX0-9].*)$", re.I)


def split_inline(text: str) -> list[str]:
    """Split an inline cantrip run on separators at paren depth 0."""
    text = text.strip()
    if not text:
        return []
    # normalise the separators we recognise, keeping content intact
    parts: list[str] = []
    buf: list[str] = []
    depth = 0
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == "(":
            depth += 1
            buf.append(ch)
            i += 1
            continue
        if ch == ")":
            depth = max(0, depth - 1)
            buf.append(ch)
            i += 1
            continue
        if depth == 0:
            # ' / ' or ';' or ', ' or '. ' as split points when next is Capital
            if text.startswith(" / ", i):
                parts.append("".join(buf))
                buf = []
                i += 3
                continue
            if ch == ";":
                parts.append("".join(buf))
                buf = []
                i += 1
                continue
            if ch == "," and re.match(r",\s+[A-Z]", text[i:]):
                parts.append("".join(buf))
                buf = []
                i += 1
                continue
            if ch == "." and re.match(r"\.\s+[A-Z]", text[i:]):
                # keep the period with the current part
                buf.append(ch)
                parts.append("".join(buf))
                buf = []
                i += 1
                continue
        buf.append(ch)
        i += 1
    if "".join(buf).strip():
        parts.append("".join(buf))
    parts = [p.strip() for p in parts if p.strip()]
    # Fallback: a single run of lowercase comma clauses (6 imperatives).
    if len(parts) == 1 and text.count(",") == 5:
        alt = [x.strip() for x in text.split(",") if x.strip()]
        if len(alt) == 6:
            return alt
    return parts


def strip_name(item: str) -> str:
    """Drop a leading Name: / Name - / Name (desc) label, keep the effect text."""
    s = item.strip().rstrip(".")
    # Name (desc) -> desc   (whole item is one parenthetical)
    m = re.match(r"^[^()]{2,48}\s*\((.+)\)\s*$", item.strip())
    if m:
        s = m.group(1).strip()
    else:
        # Name: desc  or  Name - desc  (short name side)
        m = re.match(r"^([A-Za-z0-9'’&.\- ]{2,48}?)\s*[:–—-]\s+(.+)$", item.strip())
        if m and len(m.group(1).split()) <= 6:
            s = m.group(2).strip()
        else:
            s = item.strip()
    s = s.strip().rstrip(".")
    if s:
        s = s[0].upper() + s[1:]
    if s and not s.endswith((".", "!", "?")):
        s += "."
    return s


def parse_cantrip_items(lines: list[str], hdr_rest: str, start: int) -> tuple[list[str], int, str]:
    """Return (items, next_index, kind). kind in bullet|naked|numbered|inline|empty."""
    inline = hdr_rest.strip()
    inline = re.sub(r"^\(.*?\)", "", inline)  # drop '(learn 1 per level)'
    inline = re.sub(r"^:\s*", "", inline).strip()  # drop leading colon
    items: list[str] = []
    kind = "empty"
    if inline:
        items = [strip_name(p) for p in split_inline(inline)]
        kind = "inline"
        return items, start, kind

    # Move headers look like:  1) Name (COMBAT +WIS)  /  1) Name (STEALTH)
    MOVE_TAG_RE = re.compile(
        r"^(\d+)\)\s+(.+?)\s*\(([A-Za-z]+)(\s*\+\s*[A-Z]{3})?\)\s*$"
    )

    i = start
    naked: list[str] = []
    numbered: list[str] = []
    bullets: list[str] = []
    while i < len(lines):
        raw = lines[i]
        s = raw.strip()
        if s == "":
            j = i + 1
            while j < len(lines) and lines[j].strip() == "":
                j += 1
            if j >= len(lines):
                break
            nxt = lines[j].strip()
            if HEADER_RE.match(nxt) or SECTION_RE.match(nxt) or MOVE_RE.match(nxt):
                break
            i = j
            continue
        if MOVE_RE.match(s):
            num = int(MOVE_RE.match(s).group(1))
            # a restart at 1 after we already have numbered cantrips = real moves
            if numbered and num == 1:
                break
            # real move tag: (Category +STAT) or (Category)
            if MOVE_TAG_RE.match(s) and not re.search(r"\s[-–—:]\s+", MOVE_TAG_RE.match(s).group(2)):
                break
            if MOVE_TAG_RE.match(s):
                # 'Name - text (Something)' style cantrip with trailing note
                pass
            # numbered cantrip: 'N) Name - text' or 'N) Name: text' or 'N) Name (desc)'
            head = MOVE_RE.match(s).group(2)
            if re.search(r"\s[-–—:]\s+", head) or re.search(r"\([^)]{3,}\)\s*$", head):
                numbered.append(strip_name(head))
                i += 1
                continue
            break
        if SECTION_RE.match(s):
            break
        if s.startswith("- "):
            bullets.append(strip_name(s[2:]))
            i += 1
            continue
        if HEADER_RE.match(s):
            break
        naked.append(strip_name(s))
        i += 1

    if bullets:
        items, kind = bullets, "bullet"
    elif numbered:
        items, kind = numbered, "numbered"
    elif naked:
        items, kind = naked, "naked"
    return items, i, kind


def normalise_section_line(s: str) -> str | None:
    """Return canonical bare label for section markers, else None.

    Canonical (no markdown # marks):
      Spells
      Tier I
      Tier II - Standard Magic (Once per Scene OR Cost)   # useful tail kept
    """
    s = s.strip()
    m = re.match(r"^#{0,3}\s*(.+)$", s)
    if not m:
        return None
    body = m.group(1).strip()
    if re.match(r"^Spells?\s*:?$", body, re.I):
        return "Spells"
    m = re.match(r"^Tier\s+([IVX0-9]+)\b\s*(.*)$", body, re.I)
    if m:
        tier = m.group(1).upper()
        rest = m.group(2).strip()
        rest = re.sub(r"^[-\u2013\u2014:]\s*", "", rest)
        rest = re.sub(r"^Spells?\s*:?\s*", "", rest, flags=re.I).strip()
        rest = re.sub(r"^[-\u2013\u2014:]\s*", "", rest).strip()
        if rest and not re.match(r"^Spells?$", rest, re.I):
            return f"Tier {tier} - {rest}"
        return f"Tier {tier}"
    return None

def process_file(path: Path) -> tuple[bool, list[str]]:
    text = path.read_text(encoding="utf-8")
    lines = text.splitlines()
    notes: list[str] = []

    # locate cantrip header
    hdr_i = None
    for i, l in enumerate(lines):
        if HEADER_RE.match(l.strip()):
            hdr_i = i
            break

    out: list[str] = []
    changed = False

    if hdr_i is None:
        # still normalise any section markers that appear (Magic files)
        for l in lines:
            canon = normalise_section_line(l) if re.match(r"^#{0,3}\s*(Spells?|Tier\b)", l.strip(), re.I) else None
            if canon and l.strip() != canon:
                out.append(canon)
                changed = True
                notes.append(f"section: {l.strip()!r} -> {canon!r}")
            else:
                out.append(l)
        return changed, notes

    items, next_i, kind = parse_cantrip_items(lines, HEADER_RE.match(lines[hdr_i]).group(1), hdr_i + 1)
    # detect section marker immediately after the block (parse stops before it)
    # scan forward from hdr_i+1 to next_i for section lines that ended the block
    rest_hdr = HEADER_RE.match(lines[hdr_i]).group(1)
    rest_hdr_clean = re.sub(r"^\(.*?\)", "", rest_hdr)
    rest_hdr_clean = re.sub(r"^:\s*", "", rest_hdr_clean).strip()

    if kind == "empty" and not items:
        # no cantrip body at all - leave header as 'Cantrips:' if it had junk, else keep
        new_hdr = "Cantrips:"
        out.extend(lines[:hdr_i])
        out.append(new_hdr)
        out.extend(lines[hdr_i + 1 :])
        if lines[hdr_i].strip() != new_hdr:
            changed = True
            notes.append(f"header: {lines[hdr_i].strip()!r} -> 'Cantrips:'")
        return changed, notes

    if kind == "inline":
        notes.append(f"inline -> {len(items)} bullets")
    elif kind == "naked":
        notes.append(f"naked x{len(items)} -> bullets")
    elif kind == "numbered":
        notes.append(f"numbered x{len(items)} -> bullets")
    elif kind == "bullet" and rest_hdr_clean:
        notes.append(f"header junk {rest_hdr_clean!r} dropped")

    if len(items) > 6:
        notes.append(f"trim {len(items)} -> 6 cantrips (dropped: {items[6:]})")
        items = items[:6]
    elif 0 < len(items) < 6:
        notes.append(f"KEEP {len(items)} cantrips (not padded)")

    out.extend(lines[:hdr_i])
    out.append("Cantrips:")
    for it in items:
        out.append(f"- {it}")
    # consume following blank lines then emit the rest (with section normalisation)
    i = next_i
    while i < len(lines) and lines[i].strip() == "":
        i += 1
    if i < len(lines):
        out.append("")
    while i < len(lines):
        l = lines[i]
        if re.match(r"^#{0,3}\s*(Spells?|Tier\b)", l.strip(), re.I):
            canon = normalise_section_line(l)
            if canon:
                if l.strip() != canon:
                    out.append(canon)
                    changed = True
                    notes.append(f"section: {l.strip()!r} -> {canon!r}")
                else:
                    out.append(canon)
                i += 1
                continue
        out.append(l)
        i += 1

    # preserve trailing newline
    new_text = "\n".join(out)
    if text.endswith("\n") and not new_text.endswith("\n"):
        new_text += "\n"
    if not text.endswith("\n") and new_text.endswith("\n"):
        new_text = new_text[:-1]

    if new_text != text:
        changed = True
        if APPLY:
            path.write_text(new_text, encoding="utf-8")

    # report header rewrite even if only that changed
    if lines[hdr_i].strip() != "Cantrips:" and "Cantrips:" in out[hdr_i : hdr_i + 1]:
        pass

    return changed, notes


def main() -> None:
    roots = [ROOT / "Playbooks", ROOT / "Magic"]
    files: list[Path] = []
    for r in roots:
        files.extend(sorted(r.rglob("*.txt")))

    n_changed = 0
    for f in files:
        changed, notes = process_file(f)
        if changed:
            n_changed += 1
            rel = f.relative_to(ROOT)
            print(f"{'APPLY' if APPLY else 'PLAN'} {rel}")
            for n in notes:
                print(f"    {n}")
    print(f"\n{n_changed} files {'rewritten' if APPLY else 'would change'} / {len(files)} scanned")


if __name__ == "__main__":
    main()
