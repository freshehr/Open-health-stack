#!/usr/bin/env python3
"""Draws the front page of the stack: what each part does, as one clickable figure,
and an inventory of the addresses (`/#inventory`).

    python3 docs/architecture/build.py

It writes charts/health-stack/config/landing.html, which the chart (`landing.enabled`) and
docker compose (`FEDERATION=1`) both serve at `/`. Edit the addresses and texts below, run it,
bump the version in Chart.yaml and commit the page as well. The page is one file with the fonts
and logos in it. Its links to the stack have no host, so they work on any domain, but not when
the file is opened from disk. The look comes from health.syntaric.com. There are two figures: `wide` for landscape screens, with a card for
each component on hover, and `narrow` for phones.
"""
import base64
import re
from html import escape
from pathlib import Path

HERE = Path(__file__).resolve().parent
PAGE_FILE = HERE.parents[1] / "charts/health-stack/config/landing.html"
EHR = "https://nictiz-demo.freshehr.com"

# href: only for what runs on this stack and has a page to open; a part without one is not
# clickable. link: what that address is called in the figure. card: the text shown on hover (wide only).
PARTS = {
    "ehr": dict(
        name="Nictiz demo EHR", note=["Records care as organisation", "A, B or C, one at a time"],
        link="nictiz-demo.freshehr.com", href=f"{EHR}/", colour="#122e49",
        title="The clinician's workspace", account="A demo account",
        card="Register a patient, then fill in a European Patient Summary. The bar at the top says which organisation "
             "you work as. A patient's Region tab shows what the other organisations hold."),
    "openfhir": dict(
        name="openFHIR", note=["Translates each record", "from openEHR to FHIR"],
        colour="#c32a30", title="openEHR and FHIR bridge",
        card="Turns every saved record into a FHIR document, so that systems that only speak FHIR can read it too."),
    "unio": dict(
        name="Unio", note=["Asks every organisation", "and gives one answer"],
        link="Unio console", href="/unio/ui/", colour="#1b8a88",
        title="openEHR federation gateway", account="A Unio account",
        card="Takes one question about a patient, asks each repository at the same time and returns one result "
             "that names its sources. It stores no records itself."),
    "idem": dict(
        name="Idem", note=["Knows the patients", "of A and B"],
        link="Idem admin", href="/idem/ui/", colour="#5a4fcf",
        title="Identity registry of A and B", account="An Idem admin account",
        card="A and B tell it who their patients are, and which record is theirs. Unio asks it which "
             "records to look for. It keeps no clinical data."),
    "idem2": dict(
        name="Idem", note=["Knows the patients", "of C"],
        link="Idem admin", href="/idem2/ui/", colour="#5a4fcf",
        title="Identity registry of C", account="An Idem admin account",
        card="C tells it who its patients are. For a patient without a BSN, the Idem of community 1 asks this one by "
             "name, and keeps only the numbers it gets back."),
    "asker": dict(
        name="The whole picture", note=["One question about a patient,", "across all organisations"],
        link="Unio playground", href="/unio/ui/playground", colour="#1b8a88",
        title="Ask across organisations", account="A Unio account and an access token",
        card="For anyone who needs all records of a patient, wherever they were made. The demo EHR asks on a patient's "
             "Region tab. Or ask in the playground of Unio, or send the query to its API with Postman, curl or your "
             "own application. That takes only the token."),
}

# The organisations, and the CDR of each: its name, and its id in Unio. Each has a patient register
# and clinical records of its own, and a link that opens the EHR as that organisation. The lines of
# the EHR are drawn to A only.
ORGS = {"A": ("EHRbase", "ehrbase"), "B": ("EHRbase 2", "ehrbase2"), "C": ("Better CDR", "better")}
for o, (cdr, node) in ORGS.items():
    PARTS[f"register-{o.lower()}"] = dict(
        name="Patient register", org=o, note=[],
        link="HAPI FHIR", href=f"/fhir/org-{o.lower()}/Patient", colour="#fe933a",
        title=f"Patient register of {o}", account="A demo account",
        card=f"Knows the patients of organisation {o} by name, birth date and BSN, and keeps the FHIR version of "
             "their records. It registers each patient with Idem. HAPI FHIR keeps the register of each organisation "
             "apart. Opens the patients as FHIR data.")
    PARTS[f"records-{o.lower()}"] = dict(
        name="Clinical records", org=o, note=[],
        link=cdr, href=f"/unio/ui/sources/{node}", colour="#1b8a88",
        title=f"openEHR repository of {o}", account="A Unio account",
        card=f"Keeps every record of organisation {o}, in {cdr}. It holds no names, only a patient id. This opens "
             "its status page in Unio.")
    PARTS[f"as-{o.lower()}"] = dict(
        name=f"Nictiz demo EHR as organisation {o}", note=[],
        link=f"work as {o}", href=f"{EHR}/#/patients?org=org-{o.lower()}", colour="#122e49",
        title=f"Work as organisation {o}", account="A demo account",
        card=f"Opens the demo EHR as organisation {o}: its patients, and its records in {cdr}. "
             + ("The lines show where what it saves goes." if o == "A" else
                "What it saves goes the same way as the lines show for A."))

# The inventory: everything that can be reached from outside. The page is public and so is this
# repository, so NEVER put a password or a secret in it. Per service: what, address, how to sign
# in. An address that ends in "/", or is a page of the EHR, is a page to open and becomes a link.
TOKEN = "Access token"
INVENTORY = [
    ("Nictiz demo EHR", [(f"Application, as organisation {o}", PARTS[f"as-{o.lower()}"]["href"], "Account `demo`")
                         for o in ORGS]),
    ("Unio", [("Console", "/unio/ui/", "Account `admin@unio`"),
              ("Query API, all organisations", "/unio/v1/query/aql", TOKEN),
              ("Registry API", "/unio/admin", "Token of client `unio-registry`, realm `unio-operators`")]),
    ("EHRbase", [("openEHR API, organisation A", "/ehrbase/rest/openehr/v1", TOKEN)]),
    ("EHRbase 2", [("openEHR API, organisation B", "/ehrbase2/rest/openehr/v1", TOKEN)]),
    ("Better CDR", [("openEHR API, organisation C", "/better/rest/openehr/v1", TOKEN)]),
    ("Idem", [("Idem admin, community 1 (organisations A and B)", "/idem/ui/", "Account `admin@idem`"),
              ("Idem admin, community 2 (organisation C)", "/idem2/ui/", "Account `admin@idem`"),
              ("API of Idem admin", "/idem/admin", "Token of `admin@idem`, realm `idem-operators`")]),
    ("HAPI FHIR", [(f"FHIR API, patients of organisation {o}", f"/fhir/org-{o.lower()}", TOKEN + ", or account `demo` in a browser")
                   for o in ORGS]),
    ("openFHIR", [("Mapping API", "/openfhir", TOKEN + " with scopes, see below")]),
    ("hades", [("FHIR terminology API", "/terminology/fhir", TOKEN)]),
    ("Keycloak", [("Access tokens", "/auth/realms/freshehr/protocol/openid-connect/token", "Client `api-client`"),
                  ("Admin console", "/auth/admin/", "Account `admin`")]),
]

# A community is the organisations that share one Idem.
COMMUNITIES = [("Community 1", "A and B share one Idem"), ("Community 2", "C has an Idem of its own")]
BETWEEN = "asks for the same patient"      # what the Idem of community 1 does at that of community 2

DRAWN = "drawn here: working as A"         # below the EHR
REGION = "region tab"                      # on the line from the EHR to Unio

# Below the component "asker", outside its link so that the address can be copied.
API = ["or with Postman, curl, …", "POST /unio/v1/query/aql"]

INK, LINE, RULE, HAIR, PANEL, GROUND = "#122e49", "#9ba4ac", "#bdc2c5", "#dbdbda", "#ece9e3", "#f6f3ee"
AREA, AREA_RULE = "#eeebf5", "#c6c0e8"       # a community, in a tint of Idem's violet
FIRE_1, FIRE_3, TEAL, VIOLET = "#c32a30", "#fe933a", "#1b8a88", "#5a4fcf"

# The official "by Syntaric" logos: the viewBox of each file, and the bounds of its mark and of its
# name with the byline in it
LOGO = {
    "openfhir": ((0, 0, 528, 120), (0, 0, 106, 120), (130.5, 18, 377, 100)),
    "unio": ((0, 0, 357.6, 120), (0, 0, 122.2, 120), (142, 3, 214, 114)),
    "idem": ((0, 0, 371.1, 120), (0, 0, 118, 120), (145, 2, 225, 115)),
}
NAME = 0.42     # scale of the names; smaller makes "by Syntaric" hard to read
ICON = {
    "app": '<rect x="-17" y="-13" width="34" height="26" rx="5"/><path d="M-17,-5 H17"/>'
           f'<path d="M-11,2 H3 M-11,7.5 H9" stroke="{LINE}"/>',
    "people": '<circle cx="-6" cy="-6" r="5.5"/><path d="M-17,13 C-17,1 5,1 5,13 Z"/>'
              '<path d="M6,-11 A5.5,5.5 0 0 1 6,-1 M10,3 C15,4.5 17,8.5 17,13 H11"/>',
    "register": '<rect x="-17" y="-13" width="34" height="26" rx="4"/><circle cx="-8" cy="-3" r="3.5"/>'
                f'<path d="M-14,8 C-14,1 -2,1 -2,8"/><path d="M4,-4 H12 M4,2 H12 M4,8 H9" stroke="{LINE}"/>',
    "records": '<path d="M-14,-10 V10 C-14,16 14,16 14,10 V-10"/><ellipse cx="0" cy="-10" rx="14" ry="5"/>'
               f'<path d="M-14,0 C-14,6 14,6 14,0" stroke="{LINE}"/>',
}


def f(n):
    return f"{n:.1f}".rstrip("0").rstrip(".")


def data_uri(name, mime):
    return f"data:{mime};base64," + base64.b64encode((HERE / "assets" / name).read_bytes()).decode()


def logo(name, part, x, y, h=None, middle=False):
    vb, mark, word = LOGO[name]
    px, py, pw, ph = mark if part == "mark" else word
    h = h or ph * NAME
    w = h * pw / ph
    return (f'<svg x="{f(x - w / 2 if middle else x)}" y="{f(y)}" width="{f(w)}" height="{f(h)}" '
            f'viewBox="{px} {py} {pw} {ph}"><use href="#logo-{name}" x="{vb[0]}" y="{vb[1]}" '
            f'width="{vb[2]}" height="{vb[3]}"/></svg>')


def icon(name, x, y, scale=1.0):
    return f'<g class="icon" transform="translate({f(x)} {f(y)}) scale({scale})">{ICON[name]}</g>'


def text(cls, x, y, lines, anchor="start", step=20):
    return "".join(f'<text class="{cls}" x="{f(x)}" y="{f(y + i * step)}" text-anchor="{anchor}">{escape(t)}</text>'
                   for i, t in enumerate([lines] if isinstance(lines, str) else lines))


def link(key, x, y, anchor="start"):
    label = PARTS[key]["link"]
    w = len(label) * 7.95                    # the advance of one letter of the 12 px mono face, as spaced in the CSS
    left = x - (w + 15) / 2 if anchor == "middle" else x
    return (f'<text class="link" x="{f(left)}" y="{f(y)}" textLength="{f(w)}">{escape(label)}</text>'
            f'<path class="link-rule" d="M{f(left)},{f(y + 5)} H{f(left + w)}"/>'
            f'<path class="link-arrow" d="M{f(left + w + 6)},{f(y - 1)} l7.5,-7.5 m-6,0 h6 v6"/>')


def part(key, hit, inner):
    """A component. With an address, everything in `inner` is one link; `hit` is the area that
    takes the pointer."""
    p, (x, y, w, h) = PARTS[key], hit
    inner = f'<rect class="hit" x="{f(x)}" y="{f(y)}" width="{f(w)}" height="{f(h)}" rx="12"/>{inner}'
    if "href" not in p:
        return f'<g class="part part-{key}">{inner}</g>\n'
    label = p["name"] + (f" of organisation {p['org']}" if "org" in p else "")
    label = f"{label} ({p['link']})" + (f": {' '.join(p['note'])}" if p["note"] else "")
    return (f'<a class="part part-{key}" href="{escape(p["href"])}" target="_blank" rel="noopener" '
            f'aria-label="{escape(label)}">{inner}</a>\n')


def wrap(sentence, most):
    lines = [""]
    for word in sentence.split():
        if lines[-1] and len(lines[-1]) + 1 + len(word) > most:
            lines.append("")
        lines[-1] = f"{lines[-1]} {word}".strip()
    return lines


def card(key, x, y, side, at):
    """What shows on hover. (x, y) is its top left corner, or its bottom left one if `side`, where
    the notch points at the component, is 'bottom'; the notch is `at` from the left edge."""
    p, w, r, n = PARTS[key], 290, 6, 9
    more = wrap(p["card"], 38)
    h = (142 if "href" in p else 91) + (len(more) - 1) * 20
    top = y - h if side == "bottom" else y
    nx, tx, rule = x + at, x + 20, top + 87 + (len(more) - 1) * 20
    d = f"M{x + r},{top}"
    if side == "top":
        d += f" H{nx - n} L{nx},{top - n} L{nx + n},{top}"
    d += f" H{x + w - r} Q{x + w},{top} {x + w},{top + r} V{top + h - r} Q{x + w},{top + h} {x + w - r},{top + h}"
    if side == "bottom":
        d += f" H{nx + n} L{nx},{top + h + n} L{nx - n},{top + h}"
    d += f" H{x + r} Q{x},{top + h} {x},{top + h - r} V{top + r} Q{x},{top} {x + r},{top} Z"
    return (f'<g class="card card-{key}"><path class="card-shape" d="{d}"/>'
            f'<rect x="{tx}" y="{top + 20}" width="24" height="3" fill="{p["colour"]}"/>'
            + text("card-title", tx, top + 46, p["title"]) + text("card-text", tx, top + 71, more)
            + (f'<path d="M{tx},{rule} H{x + w - 20}" stroke="{HAIR}"/>' + text("label", tx, rule + 21, "to sign in")
               + text("card-value", tx, rule + 40, p["account"]) if "href" in p else "") + "</g>\n")


class Lines:
    """The lines of one figure. `of` names the components a line belongs to: it stays when one of
    them is under the pointer, and the others fade."""

    def __init__(self, prefix):
        self.prefix, self.defs, self.paths, self.dots = prefix, [], [], []

    def gradient(self, name, a, b, *stops):
        self.defs.append(
            f'<linearGradient id="{self.prefix}-{name}" gradientUnits="userSpaceOnUse" x1="{a[0]}" y1="{a[1]}" '
            f'x2="{b[0]}" y2="{b[1]}">' + "".join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in stops)
            + "</linearGradient>")
        return f"url(#{self.prefix}-{name})"

    def add(self, of, d, stroke, width=2, dot=None, dash=None):
        i = f"{self.prefix}-l{len(self.paths) + 1}"
        cls = " ".join("of-" + o for o in of.split())
        extra = f' stroke-dasharray="{dash}"' if dash else ""
        self.paths.append(f'<path id="{i}" class="{cls}" d="{d}" stroke="{stroke}" stroke-width="{width}"{extra}/>')
        if dot is not None:
            dur = 5 + len(self.paths) % 4 * 0.8
            when = f'dur="{f(dur)}s" begin="-{dot * dur:.2f}s" repeatCount="indefinite"'
            self.dots.append(
                f'<circle class="dot" r="4" opacity="0"><animateMotion {when}><mpath href="#{i}"/></animateMotion>'
                f'<animate attributeName="opacity" values="0;1;1;0" keyTimes="0;0.12;0.88;1" {when}/></circle>')

    def draw(self):
        return (f'<defs>{"".join(self.defs)}</defs>\n<g class="lines">\n' + "\n".join(self.paths)
                + f'\n</g>\n<g class="dots">{"".join(self.dots)}</g>\n')


def rings(x, y, radii):
    return "".join(f'<circle cx="{x}" cy="{y}" r="{r}" fill="none" stroke="{HAIR}"/>' for r in radii) + "\n"


def panel(x, y, w, h):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="28" fill="{PANEL}" stroke="{RULE}"/>\n'


def person(key, name, x, y):
    """A component without a logo that stands on its own: an icon in a circle, texts below."""
    p = PARTS[key]
    return part(key, (x - 125, y - 60, 250, 216),
                f'<circle cx="{x}" cy="{y}" r="50" fill="{PANEL}" stroke="{RULE}"/>' + icon(name, x, y, 1.5)
                + text("name", x, y + 78, p["name"], "middle") + text("note", x, y + 101, p["note"], "middle")
                + link(key, x, y + 145, "middle"))


ROW = 76        # from the patient register of an organisation down to its clinical records


def row(key, name, x, y, w):
    """A component in the panel of an organisation: an icon with the texts beside it."""
    tx = x + 90
    return part(key, (x + 8, y - ROW / 2, w - 16, ROW),
                icon(name, x + 48, y, 1.25) + text("name", tx, y - 6, PARTS[key]["name"]) + link(key, tx, y + 20))


def panels(x, w, ys):
    """The panels of the organisations, below the lines. y is the middle of the first row of each."""
    return "".join(panel(x, y - 42, w, ROW + 84) for y in ys)


def organisation(o, x, y, w):
    """What is in and above the panel of an organisation: its name, the link that opens the EHR as
    it, and its two rows. The name starts at x + 60 and the link ends at x + 305, clear of the
    lines that come into a panel from above."""
    k, top = o.lower(), y - 54
    left = x + 305 - len(PARTS[f"as-{k}"]["link"]) * 7.95 - 15
    return (text("label", x + 60, top, f"care organisation {o}")
            + part(f"as-{k}", (left - 8, top - 19, x + 321 - left, 30), link(f"as-{k}", left, top))
            + f'<path d="M{x + 24},{y + ROW / 2} H{x + w - 24}" stroke="{RULE}"/>\n'
            + row(f"register-{k}", "register", x, y, w) + row(f"records-{k}", "records", x, y + ROW, w))


def community(i, x, y, w, h, tx):
    """The area of a community. Its Idem and organisations are drawn on top."""
    name, note = COMMUNITIES[i]
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="36" fill="{AREA}" stroke="{AREA_RULE}"/>'
            + text("name", tx, y + 34, name) + text("note", tx, y + 55, note) + "\n")


def registry(key, x, y):
    """The Idem of a community. (x, y) is the middle of its mark."""
    tx = x + 52
    return part(key, (x - 46, y - 54, 232, 132),
                logo("idem", "mark", x, y - 39, 78, True) + logo("idem", "word", tx, y - 48)
                + text("note", tx, y + 20, PARTS[key]["note"]) + link(key, tx, y + 64))


def wide():
    ux, uy, r = 520, 550, 92
    ax, aw, ix = 790, 636, 850                              # the communities, and the marks of their Idems
    px, pw = 1090, 318                                      # the panels of the organisations
    a, idem, b, c, idem2 = 164, 336, 420, 670, 816          # the first row of each organisation, and the Idems
    s = Lines("w")
    fire = s.gradient("fire", (222, 0), (385, 0), (0, INK), (0.45, FIRE_3), (1, FIRE_1))
    cool = s.gradient("cool", (655, 0), (ax + 60, 0), (0, FIRE_1), (1, INK))
    ask = s.gradient("ask", (222, 0), (ux - r, 0), (0, INK), (1, TEAL))
    region = s.gradient("region", (0, 239), (0, uy - 63), (0, INK), (1, TEAL))
    out = s.gradient("out", (ux + r, 0), (px, 0), (0, TEAL), (0.8, INK))
    who = s.gradient("who", (ux + r, 0), (ix - 44, 0), (0, TEAL), (0.6, VIOLET))
    s.add("ehr register-a", f"M216,178 C330,60 600,{a - 14} {ax},{a - 14} H{px}", INK, 2, 0.6)
    s.add("ehr openfhir", "M224,205 C280,205 330,205 385,205", fire, 2.5, 0.45)
    s.add("openfhir register-a", f"M655,205 C720,205 720,{a + 14} {ax},{a + 14} H{px}", cool, 2.5, 0.35)
    # Below the texts of openFHIR, and only then up to the records
    s.add("ehr records-a", f"M219,226 C340,340 560,290 660,272 S{ax - 40},{a + ROW - 10} {ax},{a + ROW - 10} H{px}", INK, 2, 0.5)
    s.add("ehr unio", f"M210,239 C330,290 345,380 {ux - 65},{uy - 63}", region, 2.5, 0.2)
    s.add("asker unio", f"M224,{uy} C290,{uy} 350,{uy} {ux - r - 5},{uy}", ask, 2.5, 0.5)
    x = ux + r + 5

    # Level before they reach Idem, so that they pass above and below it
    def to(y, end):
        return f"M{x},{uy} C{x + 100},{uy} {ax - 110},{y} {ax},{y} H{end}"
    s.add("unio records-a", to(a + ROW + 12, px), out, 2, 0.6)
    s.add("unio idem", to(idem, ix - 44), who, 2.5, 0.4)
    s.add("unio records-b", to(b + ROW, px), out, 2, 0.5)
    s.add("unio records-c", to(c + ROW, px), out, 2, 0.7)
    s.add("unio idem2", to(idem2, ix - 44), who, 2.5, 0.3)

    # From the edge of a panel to its Idem, which is below or above it
    def registers(of, edge, i):
        y, bend = (edge + 4, i - 10) if edge < i else (edge - 4, i + 12)
        s.add(of, f"M{px + 34},{y} C{px + 34},{bend} {px + 10},{i} {px - 46},{i}", VIOLET, 2, None, "1 7")
    registers("idem register-a", a + ROW + 42, idem)
    registers("idem register-b", b - 42, idem)
    registers("idem2 register-c", c + ROW + 42, idem2)
    s.add("idem idem2", f"M{ix},{idem + 46} V{idem2 - 46}", VIOLET, 2.5, None, "1 7")
    o = rings(ux, uy, (165, 250)) + community(0, ax, 56, aw, 500, ix + 52) + community(1, ax, 588, aw, 318, ix + 52)
    o += panels(px, pw, (a, b, c)) + s.draw()
    o += text("label halo", 430, 123, "patients", "middle") + text("label", 770, 222, "FHIR version", "end")
    o += text("label halo", 520, 313, "clinical records", "middle") + text("label halo", 368, 388, REGION, "middle")
    o += text("label", px + 50, idem + 4, "registers patients") + text("label", px + 50, idem2 + 4, "registers patients")
    o += text("label", ix + 14, 576, BETWEEN)
    o += person("ehr", "app", 170, 205) + text("label", 170, 380, DRAWN, "middle") + person("asker", "people", 170, uy)
    o += text("label", 170, uy + 178, API, "middle", 18)
    o += part("openfhir", (390, 155, 260, 100),
              logo("openfhir", "mark", 430, 166, 78, True) + logo("openfhir", "word", 478, 160)
              + text("note", 478, 223, PARTS["openfhir"]["note"]))
    o += part("unio", (ux - 120, uy - r - 8, 240, 2 * r + 160),
              logo("unio", "mark", ux, uy - r, 2 * r, True) + logo("unio", "word", ux, uy + r + 16, middle=True)
              + text("note", ux, uy + r + 87, PARTS["unio"]["note"], "middle") + link("unio", ux, uy + r + 133, "middle"))
    o += organisation("A", px, a, pw) + organisation("B", px, b, pw) + organisation("C", px, c, pw)
    o += registry("idem", ix, idem) + registry("idem2", ix, idem2)
    o += card("ehr", 25, 396, "top", 145) + card("asker", 25, uy - 66, "bottom", 145)
    o += card("openfhir", 380, 270, "top", 145) + card("unio", ux - 145, uy - r - 16, "bottom", 145)
    for k, y in zip("abc", (a, b, c)):
        below = y < 300                                     # where there is room for the cards of an organisation
        side, up = ("top", 46) if below else ("bottom", -44)
        o += card(f"register-{k}", px + 14, y + up, side, 145) + card(f"records-{k}", px + 14, y + ROW + up, side, 145)
        o += card(f"as-{k}", px + 22, y - 36 if below else y - 76, side, 240)
    o += card("idem", ix - 46, idem + 88, "top", 116) + card("idem2", ix - 46, idem2 - 64, "bottom", 116)
    return "0 34 1440 888", o


def narrow():
    ax, aw, px, pw, ix = 46, 384, 60, 346, 108
    ehr, of, a, b, idem, idem2, c, uy, asker = 74, 354, 592, 794, 984, 1272, 1420, 1708, 1970
    ux, r = 160, 78
    s = Lines("n")
    fire = s.gradient("fire", (0, ehr + 184), (0, of - 44), (0, INK), (0.45, FIRE_3), (1, FIRE_1))
    cool = s.gradient("cool", (0, of + 40), (0, a - 40), (0, FIRE_1), (1, INK))
    ask = s.gradient("ask", (0, asker - 50), (0, uy + r), (0, INK), (1, TEAL))
    region = s.gradient("region", (0, uy - 320), (0, uy - 57), (0, INK), (1, TEAL))
    s.add("ehr openfhir", f"M210,{ehr + 188} C210,{of - 70} 132,{of - 90} 132,{of - 46}", fire, 2.5, 0.5)
    s.add("openfhir register-a", f"M132,{of + 46} C132,{of + 90} {ix},{of + 90} {ix},{of + 130} V{a - 42}", cool, 2.5, 0.5)
    s.add("ehr register-a", f"M262,{ehr} C400,{ehr} 384,{of - 60} 384,{of} V{a - 42}", INK, 2, 0.6)
    s.add("ehr records-a", f"M158,{ehr} C32,{ehr} 32,{ehr + 120} 32,{of - 60} V{a + ROW - 40} "
          f"C32,{a + ROW - 18} 40,{a + ROW - 10} {px},{a + ROW - 10}", INK, 2, 0.4)
    # Outside the communities on the right, all the way down
    s.add("ehr unio", f"M253,{ehr - 25} C340,{ehr - 52} 440,{ehr - 24} 440,{ehr + 96} V{uy - 200} "
          f"C440,{uy - 110} 330,{uy - 96} {ux + 57},{uy - 57}", region, 2.5, 0.5)
    y = uy - r - 5

    # Outside the communities on the left, and into each from the side
    def to(lane, t, end):
        return (f"M{ux},{y} C{ux},{y - 30} {lane},{y - 20} {lane},{y - 70} V{t + 26} "
                f"C{lane},{t + 8} {lane + 6},{t} {lane + 20},{t} H{end}")
    s.add("unio records-a", to(10, a + ROW + 10, px), TEAL, 2, 0.6)
    s.add("unio records-b", to(19, b + ROW, px), TEAL, 2)
    s.add("unio idem", to(28, idem, ix - 42), VIOLET, 2.5, 0.5)
    s.add("unio idem2", to(37, idem2, ix - 42), VIOLET, 2.5)
    s.add("unio records-c", f"M{ux},{y} V{c + ROW + 45}", TEAL, 2)
    s.add("asker unio", f"M210,{asker - 54} C210,{asker - 84} {ux},{asker - 90} {ux},{uy + r + 5}", ask, 2.5, 0.5)
    right = px + pw
    s.add("idem register-a", f"M{right + 2},{a} C{right + 16},{a + 4} {right + 12},{a + 30} {right + 12},{a + 60} "
          f"V{idem - 30} C{right + 12},{idem - 8} {right - 10},{idem} {right - 40},{idem} H{ix + 190}", VIOLET, 2, None, "1 7")
    s.add("idem register-b", f"M{ix},{b + ROW + 46} V{idem - 46}", VIOLET, 2, None, "1 7")
    s.add("idem2 register-c", f"M{ix},{idem2 + 46} V{c - 46}", VIOLET, 2, None, "1 7")
    s.add("idem idem2", f"M{ix},{idem + 46} V{idem2 - 46}", VIOLET, 2.5, None, "1 7")
    o = rings(ux, uy, (130,)) + f'<rect x="{ux + r + 8}" y="{uy - 66}" width="60" height="134" fill="{GROUND}"/>\n'
    o += community(0, ax, 454, aw, 626, ix + 52) + community(1, ax, 1132, aw, 424, ix + 52)
    o += panels(px, pw, (a, b, c)) + s.draw()
    o += text("label", ix + 14, 1110, BETWEEN) + text("label halo", 372, uy - 105, REGION, "middle")
    o += person("ehr", "app", 210, ehr) + text("label", 210, ehr + 172, DRAWN, "middle") + person("asker", "people", 210, asker)
    o += text("label", 210, asker + 178, API, "middle", 18)
    o += part("openfhir", (94, of - 46, 278, 92),
              logo("openfhir", "mark", 132, of - 36, 72, True) + logo("openfhir", "word", 182, of - 44)
              + text("note", 182, of + 18, PARTS["openfhir"]["note"]))
    o += organisation("A", px, a, pw) + organisation("B", px, b, pw) + organisation("C", px, c, pw)
    o += registry("idem", ix, idem) + registry("idem2", ix, idem2)
    o += part("unio", (ux - r - 8, uy - r - 6, 330, 2 * r + 12),
              logo("unio", "mark", ux, uy - r, 2 * r, True) + logo("unio", "word", ux + r + 14, uy - 58)
              + text("note", ux + r + 14, uy + 12, PARTS["unio"]["note"]) + link("unio", ux + r + 14, uy + 58))
    return "2 10 446 2178", o


def figure(name, drawing):
    box, inner = drawing
    return (f'<svg class="fig fig-{name}" viewBox="{box}" role="group" aria-label="The components of the stack '
            f'and how they work together" xmlns="http://www.w3.org/2000/svg">\n{inner}</svg>')


def address(url):
    """The script on the page puts the host in front of an address that has none."""
    own = "" if url.startswith("http") else ' class="own"'
    if url.endswith("/") or "#/" in url:
        return f'<a href="{escape(url)}" target="_blank" rel="noopener"><code{own}>{escape(url)}</code></a>'
    return f"<code{own}>{escape(url)}</code>"


def inventory():
    rows = ""
    for service, entries in INVENTORY:
        rows += "<tbody>"
        for i, (what, url, sign_in) in enumerate(entries):
            head = f'<th scope="rowgroup" rowspan="{len(entries)}">{escape(service)}</th>' if i == 0 else ""
            sign_in = re.sub(r"`([^`]+)`", r"<code>\1</code>", escape(sign_in))
            rows += f"<tr>{head}<td>{escape(what)}</td><td>{address(url)}</td><td>{sign_in}</td></tr>"
        rows += "</tbody>\n"
    return INVENTORY_PAGE.replace("ROWS", rows)


def symbols():
    out = []
    for name, (vb, _, _) in LOGO.items():
        svg = (HERE / "assets" / f"{name}-by-syntaric.svg").read_text()
        body = re.search(r"<svg[^>]*>(.*)</svg>", svg, re.S).group(1)
        body = re.sub(r"<!--.*?-->", "", body, flags=re.S)
        # ids and classes are shared by the whole page here, so give each logo its own
        for i in set(re.findall(r'id="([^"]+)"', body)):
            body = re.sub(rf'(id="|#){re.escape(i)}(?=["\)])', rf"\g<1>{name}-{i}", body)
        body = body.replace("cls-", f"{name}-cls-")
        out.append(f'<symbol id="logo-{name}" viewBox="{" ".join(map(str, vb))}">{body}</symbol>')
    return ('<svg width="0" height="0" style="position:absolute" aria-hidden="true">' + "".join(out) + "</svg>")


CSS = """
:root { --ground: #f6f3ee; --ink: #122e49; --ink-2: #40556a; --ink-3: #56697a; --rule: #bdc2c5;
  --font: 'Atkinson Hyperlegible Next', Arial, sans-serif; --mono: 'Atkinson Hyperlegible Mono', 'Courier New', monospace; }
* { margin: 0; box-sizing: border-box; }
body { background: var(--ground); color: var(--ink); font-family: var(--font); -webkit-font-smoothing: antialiased; }
main { position: relative; }
.home { position: absolute; top: 21px; left: 28px; z-index: 1; display: flex; align-items: center; gap: 12px; color: var(--ink); font-size: 17px; font-weight: 700;
  line-height: 1.35; }
.hidden { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
.fig { display: block; }
.fig-wide { display: none; }
.fig-narrow { width: 100%; max-width: 30rem; height: auto; margin: 0 auto; padding: 104px 8px 24px; }
@media (min-width: 1000px) and (min-aspect-ratio: 1/1) {
  .fig-narrow { display: none; }
  .fig-wide { display: block; width: 100%; height: 100vh; height: 100svh; min-height: 34rem;
    padding-top: 36px; }  /* below the toggle */
}
.fig .name { font-size: 17px; font-weight: 700; fill: var(--ink); }
.fig .note { font-size: 15px; fill: var(--ink-2); }
.fig .label { font-family: var(--mono); font-size: 11px; letter-spacing: 0.06em; fill: var(--ink-3); }
.fig .link { font-family: var(--mono); font-size: 12px; fill: var(--ink); }
.fig .halo { paint-order: stroke; stroke: var(--ground); stroke-width: 8px; stroke-linejoin: round; }
.icon { fill: var(--ground); stroke: var(--ink); stroke-width: 1.6; stroke-linecap: round; stroke-linejoin: round; }
.link-rule { stroke: var(--rule); transition: stroke 200ms; }
.link-arrow { fill: none; stroke: var(--ink); stroke-width: 1.5; stroke-linecap: round; stroke-linejoin: round; }
.lines path { fill: none; stroke-linecap: round; transition: opacity 200ms; }
.dot { fill: var(--ink); }
.part { cursor: default; }
a.part { cursor: pointer; }
.part:focus-visible { outline: none; }
.part:focus-visible .hit { stroke: var(--ink); stroke-width: 2; }
.part:hover .link-rule, .part:focus-visible .link-rule { stroke: var(--ink); }
.hit { fill: transparent; }
.card { opacity: 0; pointer-events: none; transition: opacity 200ms; }
.card-shape { fill: var(--ground); stroke: var(--ink); filter: drop-shadow(0 8px 12px rgba(18, 46, 73, 0.1)); }
.fig .card-title { font-size: 16px; font-weight: 700; fill: var(--ink); }
.fig .card-text { font-size: 14px; fill: var(--ink-2); }
.fig .card-value { font-size: 14px; fill: var(--ink); }
.fig:has(.part:hover, .part:focus-visible) .dots { opacity: 0; }
.views { position: absolute; top: 18px; right: 28px; z-index: 1; display: flex; border: 1px solid var(--rule);
  border-radius: 8px; padding: 2px; background: var(--ground); }
.views a { padding: 5px 12px; border-radius: 6px; color: var(--ink-2); font-size: 14px; text-decoration: none; }
.views a:hover { color: var(--ink); }
main:not(:has(#inventory:target)) .to-map, main:has(#inventory:target) .to-inventory { background: var(--ink); color: var(--ground); }
a:focus-visible { outline: 2px solid var(--ink); outline-offset: 2px; }
a.part:focus-visible { outline: none; }
.inventory { display: none; max-width: 76rem; margin: 0 auto; padding: 96px 28px 48px; color: var(--ink-2); font-size: 15px; line-height: 1.5; }
.inventory:target { display: block; }
main:has(#inventory:target) .fig { display: none; }
.inventory h2 { color: var(--ink); font-size: 24px; line-height: 1.3; }
.inventory h3 { margin-top: 40px; color: var(--ink); font-size: 17px; }
.inventory p { max-width: 44rem; margin-top: 8px; }
.inventory code, .inventory pre { font-family: var(--mono); font-size: 13px; color: var(--ink); }
.inventory td code { overflow-wrap: anywhere; user-select: all; }
.inventory a { color: var(--ink); text-underline-offset: 3px; }
.inventory table { width: 100%; margin-top: 24px; border-collapse: collapse; }
.inventory th, .inventory td { padding: 9px 20px 9px 0; text-align: left; vertical-align: top; }
.inventory thead th { color: var(--ink-3); font-size: 13px; font-weight: 400; }
.inventory tbody { border-top: 1px solid var(--rule); }
.inventory tbody th { color: var(--ink); white-space: nowrap; }
.inventory pre { max-width: 100%; margin-top: 12px; padding: 14px 16px; border-radius: 8px; background: #ece9e3; overflow-x: auto; }
@media (max-width: 860px) {
  .views { top: 58px; right: auto; left: 28px; }
  .inventory { padding-top: 120px; }
  .inventory thead { display: none; }
  .inventory table, .inventory tbody, .inventory tr, .inventory th, .inventory td { display: block; }
  .inventory tbody { padding: 14px 0; }
  .inventory tr + tr { margin-top: 12px; }
  .inventory th, .inventory td { padding: 1px 0; }
}
@media (prefers-reduced-motion: reduce) { .dots { display: none; } * { transition: none !important; } }
"""


def css():
    on = lambda k: f".fig:has(.part-{k}:hover, .part-{k}:focus-visible)"
    rules = [f"{on(k)} .card-{k} {{ opacity: 1; }}\n{on(k)} .lines path:not(.of-{k}) {{ opacity: 0.2; }}" for k in PARTS]
    return CSS + "\n".join(rules) + "\n"


def fonts():
    face = "@font-face {{ font-family: 'Atkinson Hyperlegible {0}'; font-weight: {1}; font-display: swap; src: url({2}) format('woff2'); }}"
    return "\n".join(face.format(n, w, data_uri(f"atkinson-hyperlegible-{n.lower()}.woff2", "font/woff2"))
                     for n, w in (("Next", "200 800"), ("Mono", "400")))


INVENTORY_PAGE = """<section class="inventory" id="inventory">
<h2>Inventory</h2>
<p>Every address of this stack that can be reached from outside, and what you need to get in. Passwords and secrets are
not on this page: ask the freshEHR team.</p>
<table>
<thead><tr><th scope="col">Service</th><th scope="col">What</th><th scope="col">Address</th><th scope="col">Sign in with</th></tr></thead>
ROWS</table>
<h3>Getting an access token</h3>
<p>Ask Keycloak for one with the secret of <code>api-client</code>, and send it along as
<code>Authorization: Bearer &lt;token&gt;</code>. It works for 5 minutes. In Postman: authorization type OAuth 2.0, grant
type Client Credentials.</p>
<pre>curl <span class="own">/auth/realms/freshehr/protocol/openid-connect/token</span> \\
  -d grant_type=client_credentials \\
  -d client_id=api-client \\
  -d client_secret=&lt;secret&gt;</pre>
<p>For openFHIR, also name the scopes you need, for example <code>-d "scope=fc.r opt.r openfhir.map"</code>.</p>
</section>
<script>for (const e of document.querySelectorAll('.own')) e.textContent = location.origin + e.textContent;</script>"""

PAGE = """<!DOCTYPE html>
<!-- Written by docs/architecture/build.py. Edit that file, not this one.
     Fonts: Atkinson Hyperlegible, SIL Open Font License 1.1 (docs/architecture/assets/OFL.txt). -->
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>How the freshEHR Open Health Stack works</title>
<meta name="description" content="What each part of the freshEHR Open Health Stack does, with a link to each running component.">
<link rel="icon" type="image/png" href="{favicon}">
<style>{css}</style>
<style>
{fonts}
</style>
</head>
<body>
{symbols}
<main>
<h1 class="home"><img src="{mark}" alt="" width="64" height="28">freshEHR Open Health Stack</h1>
<nav class="views" aria-label="View"><a class="to-map" href="#">Map</a><a class="to-inventory" href="#inventory">Inventory</a></nav>
<p class="hidden">A clinician works in the Nictiz demo EHR as organisation A, B or C. Patients go to the patient register
of that organisation, records to its clinical records, and openFHIR makes a FHIR version of each record. The lines show
this for organisation A. Organisations A and B are one community and share an Idem, which knows which records belong to
the same person. Organisation C is a second community, with an Idem of its own. Unio asks both communities and gives one
answer, which the EHR shows on the Region tab of a patient. The components below with an address are links.</p>
{wide}
{narrow}
{inventory}
</main>
</body>
</html>
"""

if __name__ == "__main__":
    page = PAGE.format(css=css(), fonts=fonts(), symbols=symbols(), favicon=data_uri("freshehr-favicon.png", "image/png"),
                       mark=data_uri("freshehr.png", "image/png"), inventory=inventory(),
                       wide=figure("wide", wide()), narrow=figure("narrow", narrow()))
    PAGE_FILE.write_text(page)
    print(f"{PAGE_FILE}: {len(page) // 1024} KB")
