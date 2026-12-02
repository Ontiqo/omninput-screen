# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""Samsung Seller Office's App Description File for Omninput Screen (Verification Info), from Samsung's own template
(App_Description_template_eng_v.1.42.pptx, linked from that page) and the screenshots in tizen/store.

python tools/make-samsung-description.py TEMPLATE.pptx tizen/store/Omninput_Screen_App_Description.pptx
"""
import copy
import sys
from pathlib import Path

from pptx import Presentation
from pptx.dml.color import RGBColor
from pptx.util import Emu, Pt

ROOT = Path(__file__).resolve().parent.parent
STORE = ROOT / "tizen" / "store"

UI = [
    "Resting screen (when the app starts)",
    "    This TV's name, the PIN to type on the computer, and the two steps",
    "    Down: This screen (settings)",
    "        Rename this screen... (the TV's on-screen keyboard)",
    "        Make this a meeting room's screen / Stop being a meeting room's screen",
    "        Forget the computers paired here",
    "        Back: close the settings",
    "    Back: leave the app",
    "A computer showing (full screen; up to four computers side by side)",
    "    The remote's keys go to the computer (see Key Policy)",
    "    The computer stops showing: back to the resting screen",
]

SCENARIO = [
    "What the test needs: a Windows 10/11, macOS 13 or later, or Linux computer on the same network as the TV, "
    "with Omninput 2.0 installed from https://omninput.app/get (free trial; no account or sign-in).",
    "1. Start Omninput Screen on the TV. It shows the TV's name and a six-digit PIN.",
    "2. On the computer, open Omninput, then Screens, then Add a screen. The TV is listed by its name: choose it and "
    "type the PIN shown on the TV.",
    "3. Choose Show on it. The computer's screen appears on the TV with its sound.",
    "4. Use the remote: arrows and OK reach the computer (OK is Enter), Back is Escape on the computer, numbers type.",
    "5. On the computer, choose Stop showing: the TV returns to its resting screen.",
    "Several computers: repeat steps 2-3 on a second computer; the TV shows both side by side. Hold OK to move the "
    "remote's keys to the other computer.",
    "Meeting room: on the resting screen press Down, choose Make this a meeting room's screen. The PIN stays on screen "
    "and any computer in the room can show with it; each is forgotten when it stops.",
    "No login, no payment and no personal data: the app talks only to computers on the TV's own network.",
]

KEYS = [
    ("Button", "Action", "Remarks"),
    ("ENTER (OK)", "Resting: hold to turn meeting room on or off. Showing: Enter on the computer; hold to move "
     "the keys to the next computer side by side", ""),
    ("UP/DOWN/LEFT/RIGHT", "Resting: Down opens this screen's settings. Showing: arrow keys on the computer", ""),
    ("RETURN (Back)", "Resting: leaves the app. Settings: closes them. Showing: Escape on the computer; in a "
     "meeting room, hold to end the focused presenter", "Samsung Mandatory"),
    ("EXIT", "Leaves the app", "Samsung Mandatory"),
    ("0-9", "Showing: digits on the computer", ""),
    ("PLAY/PAUSE", "Showing: Space on the computer", ""),
    ("CH UP/DOWN", "Showing: Page Up / Page Down on the computer", ""),
]


def set_lines(shape, lines, size=14):
    tf = shape.text_frame
    first = tf.paragraphs[0]
    for p in list(tf.paragraphs)[1:]:
        p._p.getparent().remove(p._p)
    for r in list(first.runs)[1:]:
        r._r.getparent().remove(r._r)
    if not first.runs:
        first.add_run()
    first.runs[0].text = lines[0]
    first.runs[0].font.size = Pt(size)
    for line in lines[1:]:
        p = copy.deepcopy(first._p)
        tf._txBody.append(p)
        tf.paragraphs[-1].runs[0].text = line
    for p in tf.paragraphs:
        for r in p.runs:
            r.font.italic = False
            r.font.size = Pt(size)
            # The template's green italic marks its own guidance: the answers are in plain dark text.
            r.font.color.rgb = RGBColor(0x22, 0x22, 0x22)


def drop_slide(prs, slide):
    ids = prs.slides._sldIdLst
    for sid in list(ids):
        if prs.slides.get(int(sid.get("id"))) is slide or prs.part.related_part(sid.rId) is slide.part:
            prs.part.drop_rel(sid.rId)
            ids.remove(sid)
            return


def main(template: str, out: str) -> None:
    prs = Presentation(template)
    s = list(prs.slides)
    # 2: title
    title = [sh for sh in s[1].shapes if sh.has_text_frame]
    set_lines(title[0], ["Omninput Screen Description"], 32)
    set_lines(title[1], ["Ontiqo Pty Ltd"], 20)
    # 3: revision history
    table = next(sh for sh in s[2].shapes if sh.has_table).table
    for c, v in zip(table.rows[1].cells, ["1.0", "2026-12-02", "First version", "Ben Harrow"]):
        c.text = v
    # 5: UI structure
    body = [sh for sh in s[4].shapes if sh.has_text_frame][1]
    set_lines(body, UI, 13)
    # 8: usage scenario
    body = [sh for sh in s[7].shapes if sh.has_text_frame][1]
    set_lines(body, SCENARIO, 11)
    # 10: menus: the three screenshots in place of the sample
    sl = s[9]
    for sh in list(sl.shapes):
        if sh.shape_type == 13:
            sh._element.getparent().remove(sh._element)
    texts = [sh for sh in sl.shapes if sh.has_text_frame]
    set_lines(texts[1], ["Resting screen (PIN), a computer showing, and this screen's settings (Down)"], 12)
    left, top, w = Emu(prs.slide_width * 0.04), Emu(prs.slide_height * 0.32), Emu(prs.slide_width * 0.30)
    for i, name in enumerate(["screenshot-resting.jpg", "screenshot-computer.jpg", "screenshot-settings.jpg"]):
        sl.shapes.add_picture(str(STORE / name), Emu(left + i * (w + prs.slide_width * 0.02)), top, width=w)
    # 11: key policy
    sl = s[10]
    heads = [sh for sh in sl.shapes if sh.has_text_frame]
    set_lines(heads[0], ["Key Policy"], 24)
    set_lines(heads[1], ["The remote's keys in Omninput Screen (a keyboard plugged into the TV types on the computer)."], 12)
    table = next(sh for sh in sl.shapes if sh.has_table).table
    rows = list(table.rows)
    for r, vals in zip(rows, KEYS):
        for c, v in zip(r.cells, vals):
            c.text = v
    for r in rows[len(KEYS):]:
        for c in r.cells:
            c.text = ""
    # 12: languages
    table = next(sh for sh in s[11].shapes if sh.has_table).table
    table.rows[1].cells[1].text = "English only."
    # Samsung's guide page and the samples go.
    for i in (8, 6, 5, 0):
        drop_slide(prs, s[i])
    prs.save(out)
    print("wrote", out)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
