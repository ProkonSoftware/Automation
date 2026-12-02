# ---
# Example:  Limits - how big a call can be, and how long it may take
# Feature:  rectangular_column + continuous_beam (C11 + C01) - the transport
# Verified: yes - 2026-12-02 - every limit and refusal, and the envelope on ProkonError measured for all three failure states, on prokon-automation.exe with the 5.4.01 engines
# ---
# Three limits sit between your script and an engine, and they are
# different in kind:
#
#   1. THE ENGINE'S OWN LIMIT      C11 takes up to 5000 load cases; C01
#                                  takes 60 sections, 60 supports and
#                                  300 loads. Refused cleanly, by name,
#                                  with the number in the message.
#   2. WHAT JSON CANNOT CARRY      every input travels to the engine as
#                                  ONE JSON document on its standard
#                                  input. NaN, infinity and a Python set
#                                  have no JSON form, so they are refused
#                                  in YOUR process, before anything runs.
#   3. YOUR TIMEOUT                prokon.v5.timeout_seconds, PER CALL and
#                                  not per batch.
#
# ⚠ THERE IS NO SIZE LIMIT IN THE TRANSPORT ITSELF. Because the inputs go
# down standard input and not onto a command line, the engine's advertised
# limit is the one you actually reach: 5000 load cases run, and 5001 is
# refused by C11 itself. Measured below, both sides of the line.

import prokon.v5

CODE = "SABS 0100 - 2000"

COLUMN = dict(
    design_code=CODE, h=400.0, b=400.0, dc_x=40.0, dc_y=40.0,
    fcu=30.0, fy=450.0, lex=3000.0, ley=3000.0,
    bracing_x="Braced", bracing_y="Braced", betad=0.6, deltas=1.0,
)

print("LIMITS, TIMEOUTS AND BATCHING")

# ── 1. How many load cases fit in one call ─────────────────────────────
# C11 advertises 5000 load cases. Every input travels as one JSON document
# on the engine's standard input, so nothing in between runs out first:
# the 5000th case runs, and the 5001st is refused by C11 itself.
print(f"\n1. HOW MANY LOAD CASES FIT IN ONE CALL?")
print(f"   C11's documented engine limit: 5000")


def try_cases(count):
    """(True, note) or (False, the refusal)."""
    cases = [{"n": 1500.0 + index, "m2x": 100.0, "m1x": 50.0,
              "m2y": 60.0, "m1y": 30.0} for index in range(count)]
    try:
        result = prokon.v5.rectangular_column.analyse(**COLUMN,
                                                    load_cases=cases)["result"]
        return True, f"{len(result['options'])} arrangement(s)"
    except prokon.v5.ProkonError as refusal:
        return False, refusal


print(f"   {'cases':>7}  outcome")
for count in (1, 100, 1000, 5000, 5001):
    ok, note = try_cases(count)
    if ok:
        print(f"   {count:>7}  ok - {note}")
    else:
        print(f"   {count:>7}  REFUSED - {note.category}/{note.code}")
        print(f"   {'':>7}    {note.message.encode('ascii', 'replace').decode()[:66]}")
        print(f"   {'':>7}    from the engine: "
              f"{note.envelope is not None and note.envelope.get('module') is not None}")

print(f"\n   -> the limit that binds is the ENGINE's, exactly where it says")
print(f"      it is, and its refusal names the number. More than 5000 cases")
print(f"      is a batching job - which is section 2.")

# 1b. What cannot be written as JSON is refused before anything runs.
print(f"\n   AND WHAT JSON CANNOT CARRY:")
for label, bad in (("n = nan", float("nan")), ("n = inf", float("inf")),
                   ("n = {1500.0}", {1500.0})):
    try:
        prokon.v5.rectangular_column.analyse(
            **COLUMN, load_cases=[{"n": bad, "m2x": 100.0, "m1x": 50.0,
                                   "m2y": 60.0, "m1y": 30.0}])
        print(f"   {label:<14} accepted - unexpected")
    except prokon.v5.ProkonError as refusal:
        print(f"   {label:<14} {refusal.category}/{refusal.code}")
        print(f"   {'':<14} {refusal.message.encode('ascii', 'replace').decode()[:60]}")
print(f"   -> refused in YOUR process, naming the exact input, before any")
print(f"      engine starts. A NaN from an upstream calculation is the usual")
print(f"      way to meet this one.")

# ── 2. The batching pattern ────────────────────────────────────────────
# Batch when there are more cases than the engine's 5000, or to keep each
# call well inside the per-call timeout of section 4. Split, run, and
# recombine. The results are per-case, so recombining is concatenation -
# but the SUMMARY keys are per-call and have to be re-derived across the
# batches.
print(f"\n2. THE BATCHING PATTERN")

TOTAL = 900
BATCH = 200
all_cases = [{"n": 1000.0 + 5.0 * index, "m2x": 80.0 + 0.1 * index,
              "m1x": 40.0, "m2y": 50.0, "m1y": 25.0}
             for index in range(TOTAL)]

print(f"   {TOTAL} cases in batches of {BATCH}")
print(f"   {'batch':>6} {'cases':>6} {'arrangements':>13} "
      f"{'lightest %':>11} {'feasible':>9}")

lightest_overall = None
batches = 0
for start in range(0, TOTAL, BATCH):
    chunk = all_cases[start:start + BATCH]
    batches += 1
    result = prokon.v5.rectangular_column.analyse(**COLUMN, load_cases=chunk)["result"]
    passing = [option for option in result["options"] if option["all_pass"]]
    lightest = min((option["perc"] for option in passing), default=None)
    if lightest is not None:
        lightest_overall = (lightest if lightest_overall is None
                            else max(lightest_overall, lightest))
    print(f"   {batches:>6} {len(chunk):>6} {len(result['options']):>13} "
          f"{'-' if lightest is None else format(lightest, '.3f'):>11} "
          f"{str(result['has_feasible_design']):>9}")

print(f"\n   -> the steel that must be provided is the WORST of the batch")
print(f"      minima, {lightest_overall:.3f} % here - NOT the minimum of the")
print(f"      minima. Recombining a batch means re-deriving the summary,")
print(f"      and getting that direction wrong under-designs the column.")

# ── 3. C01's own table limits, which are the engine's and are clean ───
print(f"\n3. C01's TABLE LIMITS   these ARE the engine's, and they refuse "
      f"cleanly")

BEAM = dict(design_code="BS8110 - 1997", fcu=30.0, fy=450.0, fyv=250.0)


def try_spans(count):
    try:
        prokon.v5.continuous_beam.analyse(
            **BEAM,
            sections=[{"n": 1, "bw": 300.0, "d": 500.0}],
            segments=[{"span": index + 1, "length": 4.0, "sec_left": 1}
                      for index in range(count)],
            supports=[{"n": index + 1} for index in range(count + 1)],
            loads=[{"case": "Dead", "span": 1, "w_left": 20.0}])["result"]
        return True, ""
    except prokon.v5.ProkonError as refusal:
        return False, (f"{refusal.category}/{refusal.code}: "
                       f"{refusal.message.encode('ascii', 'replace').decode()[:70]}")


print(f"   {'spans':>7} {'supports':>9}  outcome")
for count in (1, 10, 30, 55, 59, 60, 61, 80):
    ok, reason = try_spans(count)
    print(f"   {count:>7} {count + 1:>9}  "
          f"{'ok' if ok else reason.splitlines()[0]}")
    if not ok:
        for line in reason.splitlines()[1:]:
            print(f"   {'':>7} {'':>9}  {line.strip()}")
print(f"   -> 59 spans is the most this model takes, and the refusal says")
print(f"      why: a beam has one more SUPPORT than it has spans, and")
print(f"      supports are capped at 60. The engine names the table and")
print(f"      the number, which is what a limit should look like.")
print(f"   -> compare that with the NaN refusal in section 1, which names")
print(f"      your input but nothing about your model - because no engine")
print(f"      had run yet.")

# ── 4. The timeout, which is per call ──────────────────────────────────
print(f"\n4. THE TIMEOUT IS PER CALL, NOT PER BATCH")
print(f"   prokon.v5.timeout_seconds = {prokon.v5.timeout_seconds} (the default)")

# A timeout so small that nothing can finish, to see the category.
saved = prokon.v5.timeout_seconds
try:
    prokon.v5.timeout_seconds = 0.001
    prokon.v5.rectangular_column.analyse(
        **COLUMN, load_cases=[{"n": 1500, "m2x": 100, "m1x": 50,
                               "m2y": 60, "m1y": 30}])["result"]
    print(f"   at 0.001 s the call SUCCEEDED - faster than the timeout")
except prokon.v5.ProkonError as refusal:
    print(f"   at 0.001 s: {refusal.category} / {refusal.code}")
    print(f"     {refusal.message.encode('ascii', 'replace').decode()[:100]}")
finally:
    prokon.v5.timeout_seconds = saved

print(f"   back to {prokon.v5.timeout_seconds} s")

# And what a bad timeout does, which is refuse before launching anything.
for value in (0, -5, "300", None):
    try:
        prokon.v5.timeout_seconds = value
        prokon.v5.rectangular_column.analyse(
            **COLUMN, load_cases=[{"n": 1500, "m2x": 100, "m1x": 50,
                                   "m2y": 60, "m1y": 30}])["result"]
        print(f"   timeout_seconds = {value!r:<8} accepted "
              f"({'waits indefinitely' if value is None else 'unexpected'})")
    except prokon.v5.ProkonError as refusal:
        print(f"   timeout_seconds = {value!r:<8} {refusal.category}/"
              f"{refusal.code}")
    finally:
        prokon.v5.timeout_seconds = saved

print(f"   -> None means WAIT FOREVER and is accepted deliberately; 0 and")
print(f"      a negative are refused, and so is a string. A batch that must")
print(f"      finish by a deadline needs its OWN clock: this setting bounds")
print(f"      each call, and a thousand calls at the limit is a thousand")
print(f"      times the limit.")

# -- 5. WHICH OF THESE THREE LIMITS LEAVES YOU A DOCUMENT --------------
# Every failure above raised prokon.v5.ProkonError. Only SOME of them
# left a document behind, and the difference is exactly whether the
# engine ever ran. The whole envelope rides the error as .envelope:
#
#   .envelope is None           nothing was launched, or nothing came
#                               back. There is no document. ASK THIS FIRST.
#   envelope, module is None    the HOST refused before it dispatched -
#                               an envelope, but no engine to name.
#   envelope, module is a name  an ENGINE ran and refused. The full record.
#
# For THIS file that split is the headline: two of the three limits never
# reach an engine, so two of them can tell you nothing about your model.

def diagnose(failure):
    """Everything worth recording about a failed analyse(), from the error alone."""
    record = {
        "category": failure.category,
        "code": failure.code,
        "hints": failure.hints,
        "warnings": failure.warnings,   # off the envelope; empty when there is none
        "logs": failure.logs,           # likewise
    }

    if failure.envelope is None:
        record["has_envelope"] = False
        return record                   # nothing else exists. Do not reach further.

    envelope = failure.envelope
    meta = envelope.get("meta") or {}

    record["has_envelope"] = True
    record["module"] = envelope.get("module")                  # None before dispatch
    record["module_version"] = envelope.get("module_version")  # None before dispatch
    record["elapsed_ms"] = meta.get("elapsed_milliseconds")
    return record


def diagnosed(label, call):
    try:
        call()
        print(f"   {label:<24} returned - unexpected")
    except prokon.v5.ProkonError as failure:
        record = diagnose(failure)
        print(f"   {label:<24} {record['category']}/{record['code']}")
        for key in ("has_envelope", "module", "module_version", "elapsed_ms"):
            if key in record:
                print(f"     {key:<20} {record[key]}")

print(f"\n5. WHICH FAILURES LEAVE A DOCUMENT BEHIND")

ONE_CASE = [{"n": 1500.0, "m2x": 100.0, "m1x": 50.0, "m2y": 60.0, "m1y": 30.0}]

# 5a. Limit 2 - what JSON cannot carry. Nothing was ever launched.
diagnosed("5a a NaN input", lambda: prokon.v5.rectangular_column.analyse(
    **COLUMN, load_cases=[{"n": float("nan"), "m2x": 100.0, "m1x": 50.0,
                           "m2y": 60.0, "m1y": 30.0}]))

# 5b. Limit 1 - the engine's own table. It ran, and it refused BY NAME,
#     so the record carries which engine and which version said so.
diagnosed("5b the engine's table", lambda: prokon.v5.continuous_beam.analyse(
    **BEAM,
    sections=[{"n": 1, "bw": 300.0, "d": 500.0}],
    segments=[{"span": index + 1, "length": 4.0, "sec_left": 1}
              for index in range(61)],
    supports=[{"n": index + 1} for index in range(62)],
    loads=[{"case": "Dead", "span": 1, "w_left": 20.0}]))

# 5c. Limit 3 - your timeout. It was launched and killed, so there is no
#     document either: a process that never answered wrote nothing.
saved_timeout = prokon.v5.timeout_seconds
try:
    prokon.v5.timeout_seconds = 0.001
    diagnosed("5c your timeout", lambda: prokon.v5.rectangular_column.analyse(
        **COLUMN, load_cases=ONE_CASE))
finally:
    prokon.v5.timeout_seconds = saved_timeout

print(f"   -> the NaN and the timeout leave NO envelope, because")
print(f"      in one case nothing ran and in the other nothing came back.")
print(f"      Only the engine's own table limit gives you a document, and")
print(f"      it is the only one of the three that knows your model.")
print(f"   -> so the batch log for a limit failure should record the")
print(f"      diagnosis, not the sentence. `failure.envelope is None` is")
print(f"      what tells you whether there was anything to record.")

print(f"\n{'-' * 72}")
print("The three limits, in the order you will meet them:")
print("  * what JSON cannot carry (NaN, infinity, a set) - refused before")
print("    anything runs, so check upstream values;")
print("  * the engine's own tables, refused by name - 5000 load cases on")
print("    C11, so batch past them;")
print("  * your timeout, per call - budget the batch yourself.")
print("And when you recombine a batch, re-derive the summary rather than")
print("summarising the summaries. That is the one that quietly")
print("under-designs.")
