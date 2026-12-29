"""Makes Keyboard/Emoji.txt from Unicode's emoji-test.txt. Run: python3 emoji.py path/to/emoji-test.txt"""
import re, sys
from pathlib import Path

GROUPS = {"Smileys & Emotion": "Smileys and people", "People & Body": "Smileys and people", "Animals & Nature": "Animals and nature", "Food & Drink": "Food and drink",
          "Activities": "Activities", "Travel & Places": "Travel and places", "Objects": "Objects", "Symbols": "Symbols", "Flags": "Flags"}
TONES = [chr(c) for c in range(0x1F3FB, 0x1F400)]
bare = lambda e: "".join(c for c in e if c not in TONES and c != "\ufe0f")
# Newer than the 2023 list this was made from: each goes in after the one before it.
NEW = {"😴": "🫩", "🤯": "🫪", "💥": "🫯", "👣": "🫆", "🧌": "🫈", "🐋": "🫍", "🍁": "🪾", "🥕": "🫜", "🎺": "🪊", "🪕": "🪉", "💰": "🪎", "🪓": "🪏", "🌋": "🛘", "💯": "🫟", "🇨🇵": "🇨🇶"}
out, group, big = {}, None, None
for line in Path(sys.argv[1]).read_text().splitlines():
    if line.startswith("# group:"): group = big = GROUPS.get(line[8:].strip())
    # Hearts sit at the front of Symbols, where the iPhone's own keyboard has them.
    if line.startswith("# subgroup:"): group = "Symbols" if line[11:].strip() == "heart" else big
    m = re.match(r"([0-9A-F ]+?)\s*; fully-qualified\s*# \S+ E(\d+)\.(\d+)", line)
    if not m or not group: continue
    e = "".join(chr(int(x, 16)) for x in m[1].split()); used = {c for c in e if c in TONES}
    items = out.setdefault(group, {})
    if not used:
        items[bare(e)] = [False, e]
        if e in NEW: n = NEW.pop(e); items[n] = [True, n]
    # Two people can have two tones. Only the ones where both match are offered.
    elif len(used) == 1 and bare(e) in items: items[bare(e)].append(e)
assert not NEW, NEW
lines = ["# Made by emoji.py from Unicode's emoji-test.txt. © Unicode, Inc. See Support/Unicode-License.txt.",
         "# One group on each line. Skin tones follow a comma. A plus means the newest set, shown only if this iPhone can draw it."]
ORDER = ["Smileys and people", "Animals and nature", "Food and drink", "Activities", "Travel and places", "Objects", "Symbols", "Flags"]
for g in ORDER:
    items, words = out[g], []
    for new, *all in items.values():
        # Keep the plain one, then its five tones if there are exactly five.
        words.append(("+" if new else "") + ",".join(all if len(all) == 6 else all[:1]))
    lines.append(g + "\t" + " ".join(words))
Path(__file__).with_name("Keyboard").joinpath("Emoji.txt").write_text("\n".join(lines) + "\n")
for g, i in out.items(): print(g, len(i), "with tones", sum(len(x) == 7 for x in i.values()), "odd", [x[1] for x in i.values() if len(x) not in (2, 7)], "new", sum(x[0] for x in i.values()))
