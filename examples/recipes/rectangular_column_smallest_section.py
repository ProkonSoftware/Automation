# ---
# Example:  Rectangular column — goal-seek the smallest column that works
# Feature:  rectangular_column (C11 Rectangular Column)
# Verified: yes — 2026-12-02 — every figure quoted in the comments is what the sweep prints on the 5.4.01 engines; the 400 mm row reproduces the reference column's 4520.8 mm2 / 2.825 %
# ---
# The desktop program designs ONE section at a time. A script can search:
# here we sweep a square column from 300 mm to 600 mm, then pick the
# smallest size whose reinforcement is still buildable.
#
# The interesting part is WHY the obvious answer is wrong. C11's
# has_feasible_design reports "the engine produced an arrangement", not
# "this column is adequate" — and pushed hard enough the engine simply
# fills the section with steel (the 5.4.01 engine goes all the way to
# 100 %) and still says True. A search that trusts that flag picks a
# 300 mm column needing 8.892 % steel. So the acceptance test here is the STEEL PERCENTAGE,
# which is what an engineer reads off the desktop's own output.

import prokon.v5

DESIGN_CODE = "SABS 0100 - 2000"
COVER = 40.0                  # cover to bar centroid, both faces [mm]
FCU, FY = 30.0, 450.0         # materials [MPa]
LE = 4000.0                   # effective length, both axes [mm]

LOAD_CASES = [
    {"n": 1500, "m2x": 250, "m1x": 150, "m2y": 150, "m1y": 90},
    {"n": 2000, "m2x": 125, "m1x":  75, "m2y":  90, "m1y": 55},
]

# Your acceptance policy, not the engine's — set it from your design
# code's maximum-steel clause and your own detailing limits.
MAX_STEEL_PERCENT = 4.0

# The engine's own ceiling. When it reaches this the section is too small
# and the "design" it returns is not one. The 5.4.01 engine saturates at
# 100 % (a 400 x 400 column under 100000 kN reports perc = 100 and
# has_feasible_design True); before 5.4.01 it stopped at 15.4 %. No size
# in this sweep reaches it - the 4 % policy rejects the small ones first.
ENGINE_STEEL_CEILING = 100.0


print(f"{'size':>6} {'Ast [mm2]':>10} {'steel %':>8}  {'bars':>8}  verdict")

first_feasible = None      # what the has_feasible_design flag alone would pick
chosen = None              # what the steel-percentage policy picks

for size in range(300, 625, 25):
    result = prokon.v5.rectangular_column.analyse(
        design_code=DESIGN_CODE,
        h=float(size), b=float(size),
        dc_x=COVER, dc_y=COVER,
        fcu=FCU, fy=FY,
        lex=LE, ley=LE,
        bracing_x="Braced", bracing_y="Braced",
        betad=0.6, deltas=1.0,
        load_cases=LOAD_CASES,
    )["result"]

    # No arrangement at all: a well-formed request the engine could not
    # answer. The call still SUCCEEDS — the reasons are in sweep_errors,
    # one per attempted diameter. A normal outcome in a search.
    if not result["options"]:
        reason = result["sweep_errors"][0] if result["sweep_errors"] else "no reason given"
        print(f"{size:>6} {'-- no arrangement: ' + reason:>40}")
        continue

    best = result["options"][0]
    perc = best["perc"]

    if first_feasible is None and result["has_feasible_design"]:
        first_feasible = (size, perc)

    if perc >= ENGINE_STEEL_CEILING:
        verdict = "engine ran out of section"
    elif perc > MAX_STEEL_PERCENT:
        verdict = f"over the {MAX_STEEL_PERCENT:.0f} % limit"
    else:
        verdict = "ok"
        if chosen is None:
            chosen = (size, perc, result)

    print(f"{size:>6} {best['ast']:>10.1f} {perc:>8.3f}  "
          f"{best['bar_description']:>8}  {verdict}")

# Measured with this load set on the 5.4.01 engine: 300 needs 8.892 %
# and 325 needs 6.743 % (both reported feasible, neither buildable); 350
# needs 5.093 %; 375 is the first size inside a 4 % policy at 3.817 %;
# the 400 mm row's 4520.8 mm2 / 2.825 % is the reference column pinned
# elsewhere in these examples (it was 4521.0 mm2, the desktop's figure,
# before 5.4.01 refined the steel search). From 550 mm up the answer
# flattens onto the code's MINIMUM steel, 0.400 %.

size, perc = first_feasible
print(f"\nTrusting has_feasible_design alone would pick: {size} mm "
      f"at {perc:.3f} % steel  <- not a column you would build")

size, perc, result = chosen
best = result["options"][0]
print(f"Smallest section within {MAX_STEEL_PERCENT:.0f} % steel:        "
      f"{size} x {size} mm  (Ast = {best['ast']:.0f} mm2, {perc:.3f} %)")
print("Bar arrangements offered there (same Ast, your choice of detailing): "
      + ", ".join(option["bar_description"] for option in result["options"]))
# 375 x 375: Ast = 5369 mm2 at 3.817 % -> 48Y12, 28Y16, 20Y20, 12Y25
