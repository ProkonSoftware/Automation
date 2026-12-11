# PROKON automation from PowerShell

These scripts solve real civil-engineering design problems by driving the PROKON
engines from **PowerShell**, through the `prokon-automation` command-line tool.
No Python is involved: PowerShell builds the inputs, runs the engine, reads the
JSON answer, and makes the engineering decision.

There is one script for each of the 12 PROKON design programs. Each script states its problem in its
help (`Get-Help .\scripts\<name>.ps1 -Full`), runs with no arguments using realistic
default values, prints a table and a green `ANSWER:` line, and writes every trial
to a CSV file in `output\`.

## Requirements

- PowerShell 7 (`pwsh`). Windows PowerShell 5.1 will not load `Prokon.psm1`.
- The PROKON Automation Host ([installation guide](https://prokonsoftware.github.io/Automation/guide/installing-prokon-automation-host.html)),
  and a PROKON licence for the programs you run. The scripts look for `prokon-automation.exe` in this
  order: `$env:PROKON_AUTOMATION_EXE`, then `PATH`, then
  `%USERPROFILE%\.prokon\automation-host\`.

## The command line, with no helper

Each engine is one command. It prints one JSON envelope to standard output:

```powershell
$exe = "$env:USERPROFILE\.prokon\automation-host\prokon-automation.exe"

# A beam section: steel for M = 200 kNm, V = 100 kN on a 300 x 500 beam
$r = & $exe beam_section analyse --design_code="BS8110 - 1997" --m=200 --v=100 `
        --bw=300 --h=500 --dc_t=40 --dc_b=40 --dc_s=40 --fcu=30 --fy=450 --fyv=450 | ConvertFrom-Json
$r.result.ast          # bottom steel required, mm2

# Table inputs are passed as JSON text
$r = & $exe punching_shear analyse --design_code="BS8110 - 1997" --col_width=400 --col_breadth=400 `
        --effective_depth=200 --nearest_edge_x=5000 --nearest_edge_y=5000 --fcu=30 --fy=450 --fyv=450 `
        --load_cases='[{"v":600}]' | ConvertFrom-Json
```

- **Exit codes:** 0 ok, 2 invalid input, 3 no solution, 4 environment, 5 licence,
  6 timeout, 1 internal error.
- **Engine contracts:** `prokon-automation describe <folder>` writes one
  `<module>.describe.json` per engine. Each lists every input and its units, and
  says how to judge the result.
- **`ok: true` is not a pass.** It means the engine ran. Whether the member passes
  depends on fields that differ from engine to engine; the contract names them, and
  every script here applies those checks.

## `Prokon.psm1`: the small helper the scripts share

```powershell
Import-Module .\Prokon.psm1
$r = Invoke-Prokon pad_footing analyse @{ design_code = 'BS8110 - 1997'; a = 2.4; ...
                                          load_cases = @(@{ name = 'G'; pa = 600; lf = 1.4 }) }
```

`Invoke-Prokon` does four things:

- turns a hashtable into `--name=value` arguments, with numbers always written with
  a `.` decimal point and lists or tables written as JSON;
- runs the program;
- parses the envelope it returns;
- throws an error with the engine's code, message and hints when `ok` is false.

Add `-Verbose` to see the exact command line it ran.

## The scripts

| Engine | Script | Problem it solves |
|---|---|---|
| Beam section | `BeamSection-SizeDepth.ps1` | Shallowest simply supported beam that needs no compression steel and passes shear, with the bars it needs |
| Continuous beam | `ContinuousBeam-SizeDepth.ps1` | Shallowest depth of a 3-span floor beam that passes shear, steel limits, deflection and crack width along its whole length |
| Prestressed concrete | `PrestressedConcrete-SizeSlab.ps1` | Thinnest post-tensioned one-way slab: how many strands, how much load they balance, and the mesh it needs |
| Rectangular slab | `RectangularSlab-SizeThickness.ps1` | Thinnest flat-slab panel for a 7.5 m bay that meets the steel and long-term deflection limits |
| Punching shear | `PunchingShear-ColumnSize.ps1` | Smallest internal, edge and corner columns that need no punching-shear links in that slab |
| Rectangular column | `RectangularColumn-ScheduleStack.ps1` | Sizes every lift of an 8-storey column from the roof down and writes a column schedule |
| Circular column | `CircularColumn-CompareCodes.ps1` | Smallest round column under 5 design codes, each with its own load factors; the size that satisfies all of them |
| General column | `GeneralColumn-LShapedCornerColumn.ps1` | Thinnest L-shaped corner column and bar size under biaxial load cases |
| Crack widths | `CrackWidths-WaterTankWall.ps1` | Thinnest water-tank wall, and its lightest bars, that keep cracks within 0.2 mm under water pressure and early thermal effects |
| Retaining wall | `RetainingWall-HeightSchedule.ps1` | A standard cantilever wall for each height from 2 to 5 m, using `find_base_depth` and then a full `analyse` check |
| Pad footing | `PadFooting-SizeForBearing.ps1` | Smallest square footing, and its thickness and steel, for a range of column loads on 200 kPa soil |
| Pile cap | `PileCap-ChoosePileLayout.ps1` | Fewest piles, which pile size, and how thick a cap for a heavy column |

## Running

Run the commands from this `powershell` folder.

```powershell
pwsh -File .\scripts\PadFooting-SizeForBearing.ps1
pwsh -File .\scripts\PadFooting-SizeForBearing.ps1 -AllowableBearing 300 -ServiceLoads 400,1600
pwsh -File .\Run-AllDemos.ps1          # runs every script and reports pass/fail and each ANSWER
```

List parameters such as `-ServiceLoads 400,1600` work both from a PowerShell prompt
and through `pwsh -File`. Through `-File` the list arrives as one string, so the
scripts take lists as text and split them with `ConvertTo-ProkonNumberList`. A
plain `[double[]]` parameter would quietly read `400,1600` as the number 4001600.

## Limits

These scripts demonstrate automation. They are not a substitute for the engineer
of record. Each script's help says what it does not check.
