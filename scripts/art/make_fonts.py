#!/usr/bin/env python3
"""Cut the Band's two fonts out of Roboto: scripts/art/make_fonts.py <Roboto[wdth,wght].ttf>. Needs fontTools and skia-pathops.

The source is https://github.com/google/fonts/tree/main/ofl/roboto; its licence goes along as OFL.txt.
Only Latin and Vietnamese stay: not every Band has all Vietnamese letters, and a small file installs faster.
Afterwards run scripts/art/make_letters.py, which writes the same letters on the map.
"""
import os
import sys

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import OverlapMode, instantiateVariableFont

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "watch", "src", "common")
KEEP = [*range(0x20, 0x7F), *range(0xA0, 0x180), 0x1A0, 0x1A1, 0x1AF, 0x1B0, *range(0x1EA0, 0x1EFA), 0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2026, 0x20AB]

for weight, name, file in ((700, "Bold", "bold.ttf"), (500, "Medium", "text.ttf")):
    font = instantiateVariableFont(TTFont(sys.argv[1]), {"wght": weight, "wdth": 100}, overlap=OverlapMode.REMOVE)
    options = subset.Options()
    options.hinting = False
    options.layout_features = ["kern"]
    options.name_IDs = [0, 1, 2, 4, 6, 13, 14]
    cut = subset.Subsetter(options)
    cut.populate(unicodes=KEEP)
    cut.subset(font)
    # iOS finds a font by its PostScript name.
    for record in font["name"].names:
        text = {1: "Roboto " + name, 2: "Regular", 4: "Roboto " + name, 6: "Roboto-" + name}.get(record.nameID)
        if text:
            record.string = text
    font.save(os.path.join(OUT, file))
    print(file, len(font.getBestCmap()), "letters,", os.path.getsize(os.path.join(OUT, file)), "bytes")
