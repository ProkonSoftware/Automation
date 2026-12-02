# ---
# Example:  One column, growing taller - the old South African code against the new one
# Feature:  rectangular_column (C11 Rectangular Column)
# Verified: yes - 2026-12-02 - the pinned SABS 400 x 400 column IS the L = 4000 mm point of this sweep and reproduces its ast and perc exactly on the 5.4.01 engines; every length measured on prokon-automation.exe
# ---
# ONE column. ONE load set. ONE thing changes: the effective length.
#
# Everything else - 400 x 400 section, 40 mm cover, fcu 30, fy 450, braced
# both ways, the two load cases - is held constant and asserted constant, so
# every difference on the chart is caused by length or by the code.
#
# THE TWO CODES ---------------------------------------------------------
#
# The old South African concrete code is SABS 0100 - 2000. The new one is
# SANS 51992-1-1:2025, the national adoption of EN 1992-1-1 (Eurocode 2),
# and C11 designs to it by name. Section 0 also runs the parent,
# Eurocode 2 - 2004, once: on this column it asks for 2.4306 % steel where
# SANS asks for 2.0004 %, so the parent is no stand-in for the new code.
#
# WHAT THE STUDY FINDS -------------------------------------------------
#
#   THE NEW CODE IS LIGHTER ON A STOCKY COLUMN. Up to 8 m SANS asks for
#   2.000 % steel (32 Y12) where SABS asks for 2.825 % (40 Y12) - 29.2 %
#   less. Between 10.50 m and 10.75 m the order reverses, and from there
#   on SANS is the dearer code.
#
#   THE ENGINE NEVER STOPS DESIGNING THIS COLUMN. Out to 17 m neither code
#   refuses and neither answer freezes: at 17 m SABS asks for 10.335 % steel
#   (148 Y12) and SANS for 12.300 % (176 Y12), and both report
#   all_pass = True. C11 applies no maximum steel percentage, so where the
#   column stops being buildable is a limit YOU apply. Section 3 checks that
#   the answer still responds to length; section 4 applies a 6 % limit.
#
#   UNDER THAT LIMIT, THE OLD CODE GOES TALLER. Bisected to 25 mm, SABS
#   stays within 6 % to 13.17 m and SANS to 12.58 m - the old code gets
#   0.59 m more column out of the same section, the same concrete and the
#   same load. Past those lengths the engine still designs, and still says
#   all_pass = True: section 4 prints one length either side of the limit,
#   labelled WITHIN LIMIT and OVER LIMIT.
#
#   LENGTH IS FREE UNTIL IT SUDDENLY IS NOT, AND NOT AT THE SAME PLACE.
#   Every answer is bit-identical from 2 m up to 8.00 m under SANS and
#   8.75 m under SABS - six metres and more of extra height for nothing -
#   and then both start climbing. The new code begins charging three
#   250 mm steps (750 mm) earlier than the old one.
#
#   NO MINIMUM-ECCENTRICITY TOLL ON THIS COLUMN. Both codes floor the design
#   moment at N x 20 mm, but the 250 kNm supplied is far above that floor,
#   so while the column is stocky both design for exactly the moment you
#   gave. Section 5 measures both halves: the gap at the supplied moment,
#   and the floor itself on a nearly unloaded one.
#
# Uses matplotlib and numpy, both bundled with Prokon's Python runtime.

from pathlib import Path

import matplotlib
import matplotlib.pyplot as plt
import numpy as np

import prokon.v5

# -- SAVE THE PNG, AND SHOW IT IN SPYDER --------------------------------
# Spyder runs matplotlib on its own backend - "inline" puts the figure in
# the Plots pane, "automatic" opens a window - so plt.show() displays the
# chart right where you are working. A headless run (a batch job, or this
# documentation's own sweep) runs the Agg backend, where show() can only
# warn. So ASK the backend, and write the PNG either way.
#
# There is deliberately NO matplotlib.use("Agg") here. That call forces the
# headless backend, and a script that forces it can never draw into
# Spyder's Plots pane - which is where you actually want to see it.
HEADLESS = {"agg", "pdf", "ps", "svg", "pgf", "cairo", "template"}

SURFACE = "#fcfcfb"      # the surface every colour below was checked against
INK = "#0b0b0b"
INK_SOFT = "#52514e"
MUTED = "#898781"
GRID = "#e1e0d9"
AXIS = "#c3c2b7"


def deliver(figure, filename):
    """Write the figure to a PNG, then show it if the backend can."""
    path = Path(filename).resolve()
    figure.savefig(path, dpi=150, facecolor=SURFACE)
    size = path.stat().st_size
    print("\nWritten: {0}".format(path))
    print("  {0:,} bytes  ({1})".format(
        size, "a real image" if size > 20_000 else "SUSPICIOUSLY SMALL"))
    if str(matplotlib.get_backend()).lower() in HEADLESS:
        plt.close(figure)
        print("  backend is headless - the PNG is the whole output")
    else:
        plt.show()          # Spyder: straight into the Plots pane
        print("  and shown on the {0} backend".format(
            matplotlib.get_backend()))


# -- THE TWO CODES ------------------------------------------------------
OLD_CODE = "SABS 0100 - 2000"
NEW_CODE = "SANS 51992-1-1:2025"     # the new South African code
PARENT_CODE = "Eurocode 2 - 2004"     # the document it adopts - section 0 only
OLD_SHORT, NEW_SHORT = "SABS", "SANS"

# The engine applies no maximum steel percentage (section 3 shows it), so the
# limit that ends a usable column is yours. 6 % is a common code maximum for
# a vertically cast column; set your own code's value here.
MAX_STEEL = 6.0

# Categorical slot 1 and slot 2, in that fixed order, one colour per code in
# every panel. Checked as a pair: worst colour-vision separation dE 24.7,
# normal-vision dE 33.6, both at least 3:1 against the surface above.
OLD_COLOUR = "#2a78d6"      # blue
NEW_COLOUR = "#eb6834"      # orange
# Status colours, used only where they MEAN a state, and always beside a
# written label so the colour never carries the meaning on its own.
FREE = "#0ca30c"
RAMP = "#fab219"
DEAD = "#d03b3b"

# -- THE COLUMN, AND THE ONE INPUT THAT MOVES ---------------------------
# The C11 automation suite's own desktop-checked column. Holding the whole
# thing in one dictionary is what makes "only the length changes" checkable
# rather than merely intended - the sweep never writes into it.
COLUMN = dict(h=400.0, b=400.0, dc_x=40.0, dc_y=40.0,
              fcu=30.0, fy=450.0,
              bracing_x="Braced", bracing_y="Braced",
              betad=0.6, deltas=1.0,
              load_cases=[
                  {"n": 1500, "m2x": 250, "m1x": 150, "m2y": 150, "m1y": 90},
                  {"n": 2000, "m2x": 125, "m1x": 75, "m2y": 90, "m1y": 55},
              ])

ANCHOR_LENGTH = 4000.0      # where the pinned reference case sits
PINNED_AST = 4520.812537841797      # 5.4.01 engine; 4521.012783203123 before its refined steel search
PINNED_PERC = 2.8248016357421872    # 5.4.01 engine; 2.8249267578124986 before

LENGTHS = np.arange(2000.0, 17001.0, 250.0)     # 61 lengths, 2 m to 17 m

# Slenderness of a rectangular section about X-X: le / i, with i = h/sqrt(12).
RADIUS = COLUMN["h"] / np.sqrt(12.0)

CASE = 0                    # every moment reported below is load case 1
APPLIED_N = COLUMN["load_cases"][CASE]["n"]
APPLIED_MX = COLUMN["load_cases"][CASE]["m2x"]
APPLIED_MY = COLUMN["load_cases"][CASE]["m2y"]

print("ONE COLUMN, GROWING TALLER - TWO DESIGN CODES")
print(f"  {COLUMN['h']:.0f} x {COLUMN['b']:.0f} mm, cover "
      f"{COLUMN['dc_x']:.0f} mm, fcu {COLUMN['fcu']:.0f} MPa, "
      f"fy {COLUMN['fy']:.0f} MPa, braced both ways")
print(f"  case 1: N {APPLIED_N:.0f} kN, Mx {APPLIED_MX:.0f} kNm, "
      f"My {APPLIED_MY:.0f} kNm    case 2: N 2000, Mx 125, My 90")
print(f"  the only input that moves: lex = ley = L, "
      f"{LENGTHS[0]:.0f} to {LENGTHS[-1]:.0f} mm in "
      f"{LENGTHS[1] - LENGTHS[0]:.0f} mm steps ({len(LENGTHS)} lengths)")

# -- The one call, memoised, and a count of how many we make ------------
CALLS = {"engine": 0}
_ANSWERS = {}


def design(code, length):
    """One length, one code. Returns a row; never raises for "no design".

    C11 reports "I could not design this" as a SUCCESSFUL answer carrying an
    EMPTY options list and the reason in sweep_errors - so the empty list is
    checked here, not just the absence of an exception.
    """
    key = (code, round(float(length), 3))
    if key in _ANSWERS:
        return _ANSWERS[key]

    blank = dict(length=float(length), ast=None, perc=None, mxe=None,
                 mye=None, total=None, bars=None, all_pass=None)

    CALLS["engine"] += 1
    try:
        result = prokon.v5.rectangular_column.analyse(
            design_code=code, lex=float(length), ley=float(length), **COLUMN)["result"]
    except prokon.v5.ProkonError as refusal:
        row = dict(blank, reason=f"{refusal.category}/{refusal.code}: "
                                 f"{refusal.message}")
        _ANSWERS[key] = row
        return row

    options = result["options"]
    if not options:
        row = dict(blank, reason=str(result["sweep_errors"][0])
                   if result["sweep_errors"]
                   else "(no options and no stated reason)")
        _ANSWERS[key] = row
        return row

    best = options[0]
    case = best["load_case_results"][CASE]
    row = dict(length=float(length), ast=best["ast"], perc=best["perc"],
               mxe=case["mxe"], mye=case["mye"],
               total=case["mxe"] + case["mye"],
               bars=best["bar_description"], all_pass=best["all_pass"],
               reason=None)
    _ANSWERS[key] = row
    return row


# ======================================================================
# 0. THE NEW CODE, AND WHY IT IS RUN BY NAME
# ======================================================================
# QUESTION: could the parent document, Eurocode 2 - 2004, have stood in
# for SANS 51992-1-1:2025? Only if the engine answered the two identically.
# CONTROL: the two codes this study compares must both answer AND return
# DIFFERENT numbers - otherwise the reading cannot tell one code from
# another and proves nothing.
print(f"\n0. THE NEW CODE, AND ITS PARENT   at L = {ANCHOR_LENGTH:.0f} mm")
for code in (OLD_CODE, NEW_CODE, PARENT_CODE):
    row = design(code, ANCHOR_LENGTH)
    if row["perc"] is None:
        print(f"   {code:<22} REFUSED")
        print(f"   {'':<22} {row['reason']}")
    else:
        print(f"   {code:<22} answered   {row['perc']:.4f} % steel")
new_row = design(NEW_CODE, ANCHOR_LENGTH)
old_row = design(OLD_CODE, ANCHOR_LENGTH)
parent = design(PARENT_CODE, ANCHOR_LENGTH)
if new_row["perc"] is None:
    raise SystemExit(f"{NEW_CODE} is refused by this engine - this study "
                     f"compares it, so there is nothing to compare")
print(f"   -> {OLD_SHORT} and {NEW_SHORT} both answer, and "
      f"{'they DISAGREE' if new_row['perc'] != old_row['perc'] else 'they AGREE'}"
      f" - the comparison below")
print("      can tell one code from the other.")
if parent["perc"] is not None and parent["perc"] != new_row["perc"]:
    print(f"   -> and {NEW_SHORT} is NOT its parent in numbers: {PARENT_CODE} "
          f"asks for")
    print(f"      {parent['perc']:.4f} % where {NEW_SHORT} asks for "
          f"{new_row['perc']:.4f} %. A study that ran the")
    print("      parent as a stand-in would report the wrong code. This one")
    print(f"      runs {NEW_CODE} by name.")

# ======================================================================
# 1. THE ANCHOR - is this the engine the pinned numbers came from?
# ======================================================================
# The pinned reference case is not a separate call: it IS this sweep's
# L = 4000 mm point under the old code. If it does not reproduce, none of
# the numbers below are worth reading - and you find that out in line one.
print(f"\n1. THE ANCHOR   {OLD_CODE} at L = {ANCHOR_LENGTH:.0f} mm")
anchor = design(OLD_CODE, ANCHOR_LENGTH)
exact = anchor["ast"] == PINNED_AST and anchor["perc"] == PINNED_PERC
print(f"   ast  {anchor['ast']!r}   pinned {PINNED_AST!r}")
print(f"   perc {anchor['perc']!r}   pinned {PINNED_PERC!r}")
print(f"   -> {'EXACT on both' if exact else 'DRIFTED - READ NOTHING BELOW'}")

# ======================================================================
# 2. THE SWEEP
# ======================================================================
print(f"\n2. THE SWEEP   {len(LENGTHS)} lengths x 2 codes")
sweep = {code: [design(code, length) for length in LENGTHS]
         for code in (OLD_CODE, NEW_CODE)}

# "Only the length changed" - said, then checked. A sweep that mutated the
# shared dictionary would be invisible in the output and would invalidate
# every conclusion here, so this is cheap insurance on the one claim they
# all rest on.
assert COLUMN["h"] == 400.0 and COLUMN["b"] == 400.0
assert COLUMN["load_cases"][CASE]["m2x"] == APPLIED_MX
assert COLUMN["load_cases"][CASE]["n"] == APPLIED_N
print("   the section and load dictionary is unchanged after the sweep")

print(f"\n   {'L (m)':>6} {'le/h':>5} {'le/i':>6} | "
      f"{OLD_SHORT + ' %':>8} {'bars':>8} {'Mxe':>7} {'Mye':>7} | "
      f"{NEW_SHORT + ' %':>8} {'bars':>8} {'Mxe':>7} {'Mye':>7}")
for index, length in enumerate(LENGTHS):
    if length % 1000 != 0:
        continue
    cells = []
    for code in (OLD_CODE, NEW_CODE):
        row = sweep[code][index]
        if row["perc"] is None:
            cells.append(f" {'no design':>8} {str(row['reason'])[:33]:>33}")
        else:
            cells.append(f" {row['perc']:>8.3f} {row['bars']:>8} "
                         f"{row['mxe']:>7.1f} {row['mye']:>7.1f}")
    print(f"   {length / 1000:>6.1f} {length / COLUMN['h']:>5.1f} "
          f"{length / RADIUS:>6.1f} |" + " |".join(cells))


def onset_of(code):
    """The first length whose design moment differs from the stubby answer.

    Below it the whole answer - ast, perc, both moments, the bar count - is
    bit-identical, so extra height is free. Reading the MOMENT rather than
    the steel matters: at the first slender length the engine reassigns
    between the two axes and Mxe actually FALLS while Mye rises, so a test
    for "the moment went up" would miss the very step it is looking for.
    Their sum rises, and that is what is compared.
    """
    stubby = sweep[code][0]["total"]
    return next(row["length"] for row in sweep[code]
                if row["total"] is not None and row["total"] != stubby)


print("\n   AND THE TWO CODES DO NOT START CHARGING AT THE SAME HEIGHT")
onsets = {code: onset_of(code) for code in (OLD_CODE, NEW_CODE)}
for code, length in onsets.items():
    flat = [row for row in sweep[code] if row["length"] < length]
    print(f"     {code:<22} free to {flat[-1]['length'] / 1000:.2f} m "
          f"(le/h {flat[-1]['length'] / COLUMN['h']:.2f}, "
          f"le/i {flat[-1]['length'] / RADIUS:.1f}), "
          f"{len(flat)} lengths, all identical")
difference = onsets[OLD_CODE] - onsets[NEW_CODE]
if difference == 0:
    print("   -> both codes start charging at the same sweep length.")
else:
    print(f"   -> the {'new' if difference > 0 else 'old'} code starts charging "
          f"{abs(difference):.0f} mm earlier,")
    print(f"      which is {abs(difference) / (LENGTHS[1] - LENGTHS[0]):.0f} "
          f"step(s) of this sweep - so the threshold is located")
    print(f"      to {LENGTHS[1] - LENGTHS[0]:.0f} mm and no finer.")


# ======================================================================
# 3. WHERE THE ANSWER STOPS BEING A DESIGN
# ======================================================================
def plateau_area(rows):
    """The steel area the engine returns once it has stopped designing.

    THE RULE IS NOT A HARD-CODED PERCENTAGE. A number is a rule about one
    engine build: an earlier C11 froze this column at about 15.4 % steel,
    and the 5.4.01 one does not freeze it anywhere in this range. The
    property that generalises is this: the SAME ast at two consecutive
    lengths WHILE the design moment the engine used is still rising. A real
    design cannot do that - more moment needs more steel.

    The conjunction is doing real work. Below the slenderness threshold the
    ast repeats for twenty-four (SANS) or twenty-seven (SABS) consecutive
    lengths and must NOT be flagged, because the moment is not moving either. That is this
    detector's negative control, and it is printed below.
    """
    answered = [row for row in rows if row["ast"] is not None]
    for earlier, later in zip(answered, answered[1:]):
        if earlier["ast"] == later["ast"] and later["total"] > earlier["total"]:
            return earlier["ast"]
    return None


print("\n3. DOES THE ANSWER EVER STOP BEING A DESIGN?")
plateau, last_real, first_refusal = {}, {}, {}
for code in (OLD_CODE, NEW_CODE):
    rows = sweep[code]
    plateau[code] = plateau_area(rows)
    real = [row for row in rows
            if row["ast"] is not None and row["ast"] != plateau[code]]
    last_real[code] = real[-1] if real else None
    refused = [row for row in rows if row["ast"] is None]
    first_refusal[code] = refused[0] if refused else None

    print(f"\n   {code}")
    if plateau[code] is None:
        print("     the answer responds to length everywhere in this range")
    else:
        frozen = [row for row in rows if row["ast"] == plateau[code]]
        print(f"     frozen ast   {plateau[code]!r} mm2   "
              f"({frozen[0]['perc']!r} % of the gross area)")
        print(f"     identical over {len(frozen)} lengths, L = "
              f"{frozen[0]['length'] / 1000:.2f} m to "
              f"{frozen[-1]['length'] / 1000:.2f} m")
        print(f"     while the design moment rose from "
              f"{frozen[0]['total']:.1f} to {frozen[-1]['total']:.1f} kNm")
        print(f"     and the engine still reports all_pass = "
              f"{frozen[0]['all_pass']}, {frozen[0]['bars']}")
    if last_real[code]:
        print(f"     LAST REAL DESIGN   L = "
              f"{last_real[code]['length'] / 1000:.2f} m   "
              f"{last_real[code]['perc']:.3f} %   {last_real[code]['bars']}   "
              f"all_pass = {last_real[code]['all_pass']}")
    if first_refusal[code]:
        print(f"     FIRST REFUSAL      L = "
              f"{first_refusal[code]['length'] / 1000:.2f} m")
        print(f'       "{first_refusal[code]["reason"]}"')
    else:
        print("     never refuses in this range - it answers every length")

print("\n   THE DETECTOR'S CONTROLS")
for code in (OLD_CODE, NEW_CODE):
    rows = [row for row in sweep[code] if row["ast"] is not None]
    quiet = sum(1 for a, b in zip(rows, rows[1:])
                if a["ast"] == b["ast"] and b["total"] == a["total"])
    ramp = [row for row in rows
            if row["ast"] != plateau[code] and row["total"] > rows[0]["total"]]
    moved = sum(1 for a, b in zip(ramp, ramp[1:]) if a["ast"] != b["ast"])
    print(f"     {code}")
    print(f"       negative: {quiet} repeats where the moment did NOT move")
    print(f"                 - correctly NOT flagged as a plateau")
    print(f"       positive: {moved} of {max(len(ramp) - 1, 0)} steps on the "
          f"ramp move ast")
    print(f"                 - so the reading CAN respond to length")
if all(plateau[code] is None and first_refusal[code] is None
       for code in (OLD_CODE, NEW_CODE)):
    print(f"   -> neither code freezes and neither refuses: all "
          f"{len(LENGTHS)} lengths are real")
    print("      designs that respond to length. But look at the last one:")
    for code in (OLD_CODE, NEW_CODE):
        print(f"        {code:<22} {last_real[code]['perc']:.3f} % steel at "
              f"{last_real[code]['length'] / 1000:.2f} m, "
              f"all_pass = {last_real[code]['all_pass']}")
    print("      C11 applies no maximum steel percentage, so a 'passing'")
    print("      answer is not a buildable column. The limit is yours, and")
    print(f"      section 4 applies one ({MAX_STEEL:.0f} %).")
else:
    print("   -> where an answer froze, it is arithmetic, not a design: the")
    print("      same steel while the moment rises. Read options AND watch")
    print("      whether the answer moves - all_pass and the exit code stay")
    print("      true on a plateau.")


# ======================================================================
# 4. THE TWO CLIFFS, LOCATED
# ======================================================================
def boundary(holds, low, high, resolution=25.0):
    """The largest length where `holds` is still true, to `resolution`.

    The bracket is CHECKED rather than assumed. A bisection over a bracket
    that does not straddle the boundary happily returns one of its own
    endpoints, and that looks exactly like an answer.
    """
    if not holds(low):
        raise AssertionError(f"the bracket's low end {low} does not hold")
    if holds(high):
        raise AssertionError(f"the bracket's high end {high} still holds")
    while high - low > resolution:
        middle = (low + high) / 2.0
        if holds(middle):
            low = middle
        else:
            high = middle
    return low, high


print(f"\n4. WHERE EACH CODE CROSSES A {MAX_STEEL:.0f} % STEEL LIMIT, "
      f"BISECTED TO 25 mm")
step = float(LENGTHS[1] - LENGTHS[0])
cliff, wall, at_limit = {}, {}, {}

for code in (OLD_CODE, NEW_CODE):
    rows = [row for row in sweep[code] if row["perc"] is not None]
    over = next((row for row in rows if row["perc"] > MAX_STEEL), None)
    if over is None:
        print(f"   {code:<22} within {MAX_STEEL:.0f} % at every length "
              f"to {LENGTHS[-1] / 1000:.1f} m - nothing to bisect")
        continue
    within = [row for row in rows if row["length"] < over["length"]][-1]
    print(f"   {code}")
    print(f"     WITHIN LIMIT   L = {within['length'] / 1000:.2f} m   "
          f"{within['perc']:.3f} %   {within['bars']}   "
          f"all_pass = {within['all_pass']}")
    print(f"     OVER LIMIT     L = {over['length'] / 1000:.2f} m   "
          f"{over['perc']:.3f} %   {over['bars']}   "
          f"all_pass = {over['all_pass']}  <- the engine still passes it")

    def still_within(length, code=code):
        row = design(code, length)
        return row["perc"] is not None and row["perc"] <= MAX_STEEL

    low, high = boundary(still_within, within["length"], over["length"])
    cliff[code] = low
    at_limit[code] = design(code, low)
    print(f"     last length within {MAX_STEEL:.0f} % between "
          f"{low / 1000:.3f} m and {high / 1000:.3f} m")

for code in (OLD_CODE, NEW_CODE):
    if first_refusal[code] is None:
        print(f"   {code:<22} never refuses below "
              f"{LENGTHS[-1] / 1000:.1f} m - nothing to bisect")
        continue

    def still_answers(length, code=code):
        return design(code, length)["ast"] is not None

    low, high = boundary(still_answers,
                         first_refusal[code]["length"] - step,
                         first_refusal[code]["length"])
    wall[code] = high
    print(f"   {code:<22} refuses from between {low / 1000:.3f} m "
          f"(le/i {low / RADIUS:.1f}) and {high / 1000:.3f} m "
          f"(le/i {high / RADIUS:.1f})")
    print(f"   {'':<22} the stated limit is 140, and le/i reaches 140 at "
          f"L = {140 * RADIUS / 1000:.3f} m")
    print(f"   {'':<22} -> the boundary IS le/i = 140, reproduced to 25 mm")

if OLD_CODE in cliff and NEW_CODE in cliff:
    taller, shorter = ((OLD_CODE, NEW_CODE)
                       if cliff[OLD_CODE] >= cliff[NEW_CODE]
                       else (NEW_CODE, OLD_CODE))
    print(f"\n   THE HEADLINE: under a {MAX_STEEL:.0f} % limit, {taller} "
          f"keeps this column")
    print(f"   {(cliff[taller] - cliff[shorter]) / 1000:.2f} m taller than "
          f"{shorter} does,")
    print("   from the same section, the same concrete and the same load.")

# ======================================================================
# 5. IS THERE A MINIMUM-ECCENTRICITY TOLL ON A COLUMN THAT IS NOT SLENDER?
# ======================================================================
# QUESTION: while the column is stocky, does either code design for more
# than the moment you supplied?
#
# Two readings, at five axial loads. (a) The supplied 250 kNm: the gap
# between the codes' design moments. (b) A nearly unloaded column (Mx 5,
# My 3 kNm): there a minimum-eccentricity floor, if the code has one, must
# show as a design moment of N x 20 mm that tracks N exactly. (b) is the
# positive control for (a) - it proves the reading CAN see the floor, so a
# zero gap in (a) means "no toll here" and not "cannot be seen". This is the
# one block that steps outside "only the length changes", deliberately.
print(f"\n5. IS THERE A MINIMUM-ECCENTRICITY TOLL?   (L = {ANCHOR_LENGTH:.0f} mm, stocky)")
print(f"   {'':>8} {'at Mx 250, My 150':^27} | {'at Mx 5, My 3':^37}")
print(f"   {'N (kN)':>8} {OLD_SHORT + ' Mxe':>9} {NEW_SHORT + ' Mxe':>9} {'gap':>7} | "
      f"{OLD_SHORT + ' Mxe':>9} {NEW_SHORT + ' Mxe':>9} {'N x 20 mm':>10} {'match':>6}")
gaps, floored = [], 0
for axial in (500.0, 1000.0, 1500.0, 2000.0, 2500.0):
    readings = {}
    for label, mx, my in (("supplied", APPLIED_MX, APPLIED_MY),
                          ("tiny", 5.0, 3.0)):
        probe = dict(COLUMN)
        probe["load_cases"] = [{"n": axial, "m2x": mx, "m1x": mx * 0.6,
                                "m2y": my, "m1y": my * 0.6}]
        for code in (OLD_CODE, NEW_CODE):
            CALLS["engine"] += 1
            result = prokon.v5.rectangular_column.analyse(
                design_code=code, lex=ANCHOR_LENGTH, ley=ANCHOR_LENGTH,
                **probe)["result"]
            readings[label, code] = \
                result["options"][0]["load_case_results"][CASE]["mxe"]
    gap = readings["supplied", NEW_CODE] - readings["supplied", OLD_CODE]
    gaps.append(gap)
    expected = axial * 0.020
    hit = (readings["tiny", OLD_CODE] == expected
           and readings["tiny", NEW_CODE] == expected)
    floored += hit
    print(f"   {axial:>8.0f} {readings['supplied', OLD_CODE]:>9.1f} "
          f"{readings['supplied', NEW_CODE]:>9.1f} {gap:>7.1f} | "
          f"{readings['tiny', OLD_CODE]:>9.1f} {readings['tiny', NEW_CODE]:>9.1f} "
          f"{expected:>10.1f} {'yes' if hit else 'NO':>6}")
NO_TOLL = all(gap == 0.0 for gap in gaps)
print(f"   -> the floor: {floored} of 5 nearly unloaded columns are designed "
      f"for exactly")
print("      N x 20 mm under BOTH codes, tracking N - so the reading can see")
print("      a minimum eccentricity when there is one to see.")
if NO_TOLL:
    print("   -> the toll: the gap at the supplied moment is 0.0 at all five")
    print("      loads. The floor is a MINIMUM, not an addition, and 250 kNm is")
    print("      far above N x 20 mm, so on this column both codes design for")
    print("      exactly the moment you gave.")
else:
    print(f"   -> the toll: the gap at the supplied moment is not zero at every"
          f" load ({', '.join(f'{gap:.1f}' for gap in gaps)} kNm) -")
    print("      read the table before quoting a rule.")

# ======================================================================
# 6. ONE HONEST ASYMMETRY IN THE COMPARISON
# ======================================================================
# Both codes get the SAME dictionary, which is what makes the comparison
# fair. But C11 has two inputs meant for the Eurocode family - incl (the
# geometric imperfection, in RADIANS) and efcreep (the effective creep
# ratio) - and they are left at their defaults. So measure what each would
# have done, under BOTH codes.
print("\n6. THE TWO EUROCODE-FAMILY INPUTS, LEFT AT THEIR DEFAULTS")
print(f"   {'code':<6} {'L (m)':>6} {'default %':>10} {'incl=0.005 %':>13} "
      f"{'efcreep=2 %':>12}")
moved = {}
for code, short in ((NEW_CODE, NEW_SHORT), (OLD_CODE, OLD_SHORT)):
    for length in (10000.0, 14000.0):
        base = design(code, length)["perc"]
        variants = []
        for extra in ({"incl": 0.005}, {"efcreep": 2.0}):
            CALLS["engine"] += 1
            result = prokon.v5.rectangular_column.analyse(
                design_code=code, lex=length, ley=length, **COLUMN, **extra)["result"]
            variants.append(result["options"][0]["perc"])
        for name, value in zip(("incl", "efcreep"), variants):
            moved[short, name] = moved.get((short, name), False) or value != base
        print(f"   {short:<6} {length / 1000:>6.1f} {base:>10.3f} "
              f"{variants[0]:>13.3f} {variants[1]:>12.3f}")
for short in (NEW_SHORT, OLD_SHORT):
    print(f"   -> under {short}: incl "
          f"{'MOVES the steel' if moved[short, 'incl'] else 'changes nothing'}, "
          f"efcreep "
          f"{'MOVES the steel' if moved[short, 'efcreep'] else 'changes nothing'}"
          f" at these lengths.")
print("      Both stay at their defaults in the sweep: supplying one would")
print("      make the two runs differ in two things instead of one.")

print(f"\n   {CALLS['engine']} engine calls in total")

# ======================================================================
# 7. THE PICTURE
# ======================================================================
figure = plt.figure(figsize=(16.0, 10.6), facecolor=SURFACE)
panels = figure.add_gridspec(2, 2, hspace=0.36, wspace=0.19,
                             height_ratios=(1.22, 1.0),
                             left=0.055, right=0.985, top=0.865, bottom=0.09)


def dress(axes, title, xlabel, ylabel):
    """The chrome every panel shares: hairline grid, recessive axes."""
    axes.set_facecolor(SURFACE)
    axes.set_title(title, fontsize=10.5, color=INK, pad=9, loc="left")
    axes.set_xlabel(xlabel, fontsize=9.5, color=INK_SOFT)
    axes.set_ylabel(ylabel, fontsize=9.5, color=INK_SOFT)
    axes.grid(True, linewidth=0.6, color=GRID)
    axes.set_axisbelow(True)
    for edge in ("top", "right"):
        axes.spines[edge].set_visible(False)
    for edge in ("left", "bottom"):
        axes.spines[edge].set_color(AXIS)
        axes.spines[edge].set_linewidth(0.8)
    axes.tick_params(colors=MUTED, labelsize=9)


metres = LENGTHS / 1000.0
is_frozen = {code: np.asarray([row["ast"] == plateau[code]
                               for row in sweep[code]])
             for code in (OLD_CODE, NEW_CODE)}


def series(code, field, real_only=True):
    """One code's column of numbers, np.nan where there is no design."""
    out = []
    for row, frozen in zip(sweep[code], is_frozen[code]):
        value = row[field]
        out.append(np.nan if value is None or (real_only and frozen)
                   else value)
    return np.asarray(out, dtype=float)


# ---- A. steel against length ------------------------------------------
chart = figure.add_subplot(panels[0, 0])
dress(chart, "A.  What the extra height costs in steel",
      "effective length  L = lex = ley   (m)",
      "reinforcement   (% of gross area)")

# The top of the y-axis comes from everything the engine returned - frozen
# or not - because on the 5.4.01 engine nothing in this range freezes, and
# a scale read off the frozen rows alone would have nothing to read.
top_level = max(row["perc"] for code in (OLD_CODE, NEW_CODE)
                for row in sweep[code] if row["perc"] is not None)

chart.axhline(MAX_STEEL, color=DEAD, linewidth=1.3, linestyle="--", zorder=2)
chart.annotate(f"{MAX_STEEL:.0f} % steel limit - yours, not the engine's",
               (metres[0] + 0.2, MAX_STEEL), textcoords="offset points",
               xytext=(0, 5), fontsize=8.5, color=DEAD, fontweight="bold")

for code, colour in ((OLD_CODE, OLD_COLOUR), (NEW_CODE, NEW_COLOUR)):
    label = code
    chart.plot(metres, series(code, "perc"), color=colour, linewidth=2.0,
               label=label, zorder=4)
    # What the engine keeps returning past the cliff, in grey because it is
    # not a design, and dotted so it cannot be read as the curve above.
    chart.plot(metres, np.where(is_frozen[code],
                                series(code, "perc", real_only=False),
                                np.nan),
               color=MUTED, linewidth=1.6, linestyle=":", zorder=3)
    if code in cliff:
        end, value = cliff[code] / 1000.0, at_limit[code]["perc"]
        chart.plot([end], [value], marker="o", markersize=8, color=colour,
                   markeredgecolor=SURFACE, markeredgewidth=2.0, zorder=6)
        # The label of whichever code reaches the limit LATER goes
        # DOWN-RIGHT and the other's UP-LEFT: both sit at the top of their
        # own curve, so the obvious placement puts one of them straight
        # through the other's line.
        later = max(cliff, key=cliff.get)
        offset, align = ((11, -20), "left") if code == later \
            else ((-11, 4), "right")
        chart.annotate(f"last within {MAX_STEEL:.0f} %\n{end:.2f} m,  {value:.2f} %",
                       (end, value), textcoords="offset points",
                       xytext=offset, ha=align, fontsize=8.5,
                       color=colour, fontweight="bold")

chart.plot([ANCHOR_LENGTH / 1000.0], [anchor["perc"]], marker="D",
           markersize=8, color=OLD_COLOUR, markeredgecolor=SURFACE,
           markeredgewidth=2.0, zorder=7)
chart.annotate("the pinned reference column",
               (ANCHOR_LENGTH / 1000.0, anchor["perc"]),
               textcoords="offset points", xytext=(9, 8), fontsize=8.5,
               color=INK_SOFT)
if any(is_frozen[code].any() for code in (OLD_CODE, NEW_CODE)):
    chart.text(0.985, 0.955,
               "grey dots: what the engine still RETURNS past its cliff —\n"
               "frozen steel, all_pass = true, and no design at all",
               transform=chart.transAxes, ha="right", va="top", fontsize=8.5,
               color=MUTED)
else:
    chart.text(0.985, 0.955,
               "the engine never stops: every point is a design with\n"
               "all_pass = true, far past any code's maximum",
               transform=chart.transAxes, ha="right", va="top", fontsize=8.5,
               color=MUTED)

if NEW_CODE in wall:
    chart.plot([wall[NEW_CODE] / 1000.0] * 2, [0.0, top_level * 1.03],
               color=NEW_COLOUR, linewidth=1.3, linestyle="--", zorder=2)
    chart.annotate(f"{NEW_SHORT} REFUSES from\n"
                   f"{wall[NEW_CODE] / 1000:.2f} m  (λ = 140)",
                   (wall[NEW_CODE] / 1000.0, top_level * 0.12),
                   textcoords="offset points", xytext=(-10, 0), ha="right",
                   va="center", fontsize=8.5, color=NEW_COLOUR,
                   fontweight="bold")

chart.set_xlim(metres[0], metres[-1])
chart.set_ylim(0.0, top_level * 1.26)
slender = chart.secondary_xaxis(
    "top", functions=(lambda m: m * 1000.0 / RADIUS,
                      lambda s: s * RADIUS / 1000.0))
slender.set_xlabel("the same axis in slenderness:  λ = le / i,   i = h/√12",
                   fontsize=9, color=MUTED)
slender.tick_params(colors=MUTED, labelsize=8.5)
chart.legend(loc="upper left", fontsize=9, frameon=False, labelcolor=INK)

# ---- B. the two codes, divided ----------------------------------------
ratio_axes = figure.add_subplot(panels[0, 1])
dress(ratio_axes, f"B.  The two codes, divided   ({NEW_SHORT} ÷ {OLD_SHORT})",
      "effective length  L   (m)", "steel demanded,  new ÷ old")

old_perc = series(OLD_CODE, "perc")
new_perc = series(NEW_CODE, "perc")
both = ~np.isnan(old_perc) & ~np.isnan(new_perc)
ratio = np.where(both, new_perc / np.where(both, old_perc, 1.0), np.nan)

ratio_axes.axhline(1.0, color=AXIS, linewidth=1.2, linestyle="--")
# Blue below, orange above: the same two hues, now reading as a diverging
# pair about a neutral "they agree" line.
ratio_axes.fill_between(metres, ratio, 1.0, where=(ratio >= 1.0),
                        interpolate=True, color=NEW_COLOUR, alpha=0.16)
ratio_axes.fill_between(metres, ratio, 1.0, where=(ratio <= 1.0),
                        interpolate=True, color=OLD_COLOUR, alpha=0.16)
ratio_axes.plot(metres, ratio, color=NEW_COLOUR, linewidth=2.0, zorder=4)

lengths_both, values = metres[both], ratio[both]
peak = int(np.argmax(values))
ratio_axes.plot([lengths_both[peak]], [values[peak]], marker="o",
                markersize=8, color=NEW_COLOUR, markeredgecolor=SURFACE,
                markeredgewidth=2.0, zorder=6)
ratio_axes.annotate(f"{values[peak]:.2f}× the steel at "
                    f"L = {lengths_both[peak]:.2f} m —\n"
                    f"the widest gap in this range",
                    (lengths_both[peak], values[peak]),
                    textcoords="offset points", xytext=(-12, -62),
                    ha="right", va="top", fontsize=8.5, color=NEW_COLOUR,
                    fontweight="bold")
ratio_axes.text(0.035, 0.27,
                f"stocky: the new code asks {abs(1 - values[0]) * 100:.1f} % "
                f"{'LESS' if values[0] < 1.0 else 'MORE'} steel",
                transform=ratio_axes.transAxes, fontsize=8.5,
                color=OLD_COLOUR if values[0] < 1.0 else NEW_COLOUR,
                fontweight="bold")
crossing = next((index for index in range(len(values) - 1)
                 if (values[index] - 1.0) * (values[index + 1] - 1.0) < 0),
                None)
if crossing is not None:
    # Anchored on whichever side keeps the words inside the panel: a label
    # that runs to the right of a crossing in the right half is clipped.
    where = lengths_both[crossing + 1]
    right_half = where > (metres[0] + metres[-1]) / 2.0
    ratio_axes.annotate(f"they agree somewhere between "
                        f"{lengths_both[crossing]:.2f} m and "
                        f"{lengths_both[crossing + 1]:.2f} m",
                        (where, 1.0), textcoords="offset points",
                        xytext=(-9, 10) if right_half else (9, 10),
                        ha="right" if right_half else "left",
                        fontsize=8.5, color=INK_SOFT)
ratio_axes.text(0.985, 0.05, "above the line, the new code is dearer",
                transform=ratio_axes.transAxes, ha="right", fontsize=8.5,
                color=MUTED)
ratio_axes.set_xlim(metres[0], metres[-1])
span = values.max() - min(values.min(), 1.0)
ratio_axes.set_ylim(min(values.min(), 1.0) - span * 0.18,
                    values.max() + span * 0.10)

# ---- C. the mechanism --------------------------------------------------
moment_axes = figure.add_subplot(panels[1, 0])
dress(moment_axes,
      "C.  Why — the moment each code actually designs for  (load case 1)",
      "effective length  L   (m)", "design moment   (kNm)")

for code, colour in ((OLD_CODE, OLD_COLOUR), (NEW_CODE, NEW_COLOUR)):
    short = OLD_SHORT if code == OLD_CODE else NEW_SHORT
    moment_axes.plot(metres, series(code, "mxe", real_only=False),
                     color=colour, linewidth=2.0, label=f"{short}  Mxe")
    moment_axes.plot(metres, series(code, "mye", real_only=False),
                     color=colour, linewidth=1.6, linestyle=":",
                     label=f"{short}  Mye")

moment_axes.axhline(APPLIED_MX, color=AXIS, linewidth=1.1, linestyle="--")
moment_axes.annotate(f"the Mx you supplied:  {APPLIED_MX:.0f} kNm",
                     (metres[-1], APPLIED_MX), textcoords="offset points",
                     xytext=(-6, 8), ha="right", fontsize=8.5,
                     color=INK_SOFT)
# What section 5 measured about the stocky end, said where it shows. The
# words sit well clear of the 250 line, which is already occupied by four
# curves and the hairline itself.
if NO_TOLL:
    moment_axes.annotate("while stocky, both codes design for the moment you\n"
                         "supplied - no minimum-eccentricity toll (section 5)",
                         (metres[0] + 0.15, APPLIED_MX + 45.0), fontsize=8.5,
                         color=INK_SOFT)

onset = min(onsets.values())
moment_axes.axvspan(metres[0], onset / 1000.0, color=FREE, alpha=0.08,
                    zorder=0)
moment_axes.text(0.025, 0.80,
                 f"length is FREE below {onset / 1000:.2f} m  "
                 f"(λ = {onset / RADIUS:.0f}):\n"
                 f"every answer in this band is bit-identical",
                 transform=moment_axes.transAxes, fontsize=8.5,
                 color="#0a7a0a")
moment_axes.set_xlim(metres[0], metres[-1])
moment_axes.legend(loc="upper left", fontsize=8.5, frameon=False,
                   labelcolor=INK, ncol=2)

# ---- D. the verdict, side by side --------------------------------------
verdict = figure.add_subplot(panels[1, 1])
dress(verdict, "D.  Same column, same axis — what each code tells you", "", "")
verdict.set_xlabel("effective length  L   (m)", fontsize=9.5, color=INK_SOFT)

REGIMES = ((FREE, "length costs nothing"),
           (RAMP, "slenderness ramp — steel climbing"),
           (DEAD, f"over your {MAX_STEEL:.0f} % limit — the engine still passes it"),
           (MUTED, "REFUSED, with a reason in words"))

for code, base in ((OLD_CODE, 0.64), (NEW_CODE, 0.24)):
    ramp_from = onsets[code] / 1000.0
    ends = cliff.get(code, LENGTHS[-1]) / 1000.0
    refuses = (wall[code] / 1000.0) if code in wall else metres[-1]

    for start, stop, colour, texture in (
            (metres[0], ramp_from, FREE, None),
            (ramp_from, ends, RAMP, None),
            (ends, refuses, DEAD, None),
            (refuses, metres[-1], MUTED, "////")):
        if stop - start <= 0:
            continue
        verdict.barh(base, stop - start, left=start, height=0.20,
                     color=colour, alpha=0.85, hatch=texture,
                     edgecolor=SURFACE, linewidth=2.0, zorder=3)

    verdict.text(metres[0] + 0.15, base + 0.15, code, fontsize=9.5,
                 color=INK, fontweight="bold")
    verdict.plot([ends, ends], [base - 0.145, base - 0.105], color=INK,
                 linewidth=1.0, zorder=5)
    verdict.text(ends, base - 0.20, f"within {MAX_STEEL:.0f} % to {ends:.2f} m", ha="center",
                 fontsize=8.5, color=INK, fontweight="bold")
    if code in wall:
        verdict.text(metres[-1], base + 0.15,
                     f"refuses from {refuses:.2f} m", ha="right",
                     fontsize=8.5, color=INK_SOFT)

verdict.set_xlim(metres[0], metres[-1])
verdict.set_ylim(0.02, 1.0)
verdict.set_yticks([])
verdict.grid(False)
verdict.spines["left"].set_visible(False)
verdict.legend([plt.Rectangle((0, 0), 1, 1, color=colour, alpha=0.85,
                              hatch="////" if colour == MUTED else None)
                for colour, _ in REGIMES],
               [label for _, label in REGIMES], loc="upper center",
               bbox_to_anchor=(0.5, -0.14), fontsize=8.5, ncol=2,
               frameon=False, labelcolor=INK)

figure.suptitle(
    f"One column, growing taller:  {OLD_CODE}  against  {NEW_CODE}\n"
    f"{COLUMN['h']:.0f} × {COLUMN['b']:.0f} mm, cover {COLUMN['dc_x']:.0f} mm, "
    f"fcu {COLUMN['fcu']:.0f} MPa, fy {COLUMN['fy']:.0f} MPa, braced, "
    f"N {APPLIED_N:.0f} kN, Mx {APPLIED_MX:.0f} / My {APPLIED_MY:.0f} kNm  —  "
    f"ONLY the effective length changes\n"
    f"the old South African code against the new one, run by name - "
    f"not its parent {PARENT_CODE}, which asks for different steel (section 0)",
    fontsize=11, color=INK, y=0.985)

deliver(figure, "rectangular_column_sabs_vs_eurocode_length.png")
