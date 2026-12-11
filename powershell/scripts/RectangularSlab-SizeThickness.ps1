<#
.SYNOPSIS
Rectangular Slab (C04) - find the thinnest flat-slab thickness for an interior
bay that passes strength, maximum steel and long-term deflection.

.DESCRIPTION
Real problem: an office floor is a flat slab on a regular column grid of
Lx by Ly. What is the thinnest slab that
  * needs no compression steel anywhere in the bay,
  * needs no more steel than the code's maximum (BS8110: 4 % of the section),
  * deflects no more than span / 250 in the long term,
and how much top steel does it need over the columns (the input to the
punching-shear check in PunchingShear-ColumnSize.ps1)?

The interior bay is modelled as one panel whose four corners are the columns
(the engine always holds the corners against vertical movement) and whose four
edges are lines of symmetry of a continuous slab: rotation held, free to move
vertically (FixedAgainstRotation). The columns are points in this model, so the
hogging moment at a corner node is a peak value - conservative for the top steel.

PowerShell builds the load table and sweeps h, calling the PROKON
rectangular-slab engine once per thickness through the CLI:

    prokon-automation rectangular_slab analyse --design_code="BS8110 - 1997" --h=... --load_cases=[...]

Every run is written to a CSV, and the chosen thickness is printed.

.EXAMPLE
pwsh -File .\scripts\RectangularSlab-SizeThickness.ps1
.EXAMPLE
pwsh -File .\scripts\RectangularSlab-SizeThickness.ps1 -Lx 9 -Ly 8 -LiveLoad 5
.EXAMPLE
pwsh -File .\scripts\RectangularSlab-SizeThickness.ps1 -Thicknesses 150,200,250
#>
[CmdletBinding()]
param(
    [double] $Lx = 7.5,                 # m, column spacing along x
    [double] $Ly = 7.5,                 # m, column spacing along y
    [string[]] $Thicknesses = (175..350 | Where-Object { $_ % 25 -eq 0 }),  # mm, tried in order
    [double] $SuperimposedDead = 1.5,   # kN/m2, finishes + services (self weight is added by the engine)
    [double] $LiveLoad = 3.0,           # kN/m2, office
    [double] $DeadFactor = 1.4, [double] $LiveFactor = 1.6,
    [string] $DesignCode = 'BS8110 - 1997',
    [double] $Fcu = 35, [double] $Fy = 450,   # MPa (fcu = cube strength under BS8110)
    [double] $Cover = 25,               # mm, nominal cover to the outer bars
    [double] $BarDiameter = 12,         # mm, main bars (x bars outer, y bars inner)
    [ValidateSet('Free', 'FixedAgainstVerticalDisplacement', 'FixedAgainstRotation',
                 'FixedAgainstVerticalDisplacementAndRotation')]
    [string] $EdgeCondition = 'FixedAgainstRotation',  # all four edges; corners are always held
    [double] $DeflectionRatio = 250,    # long-term limit = longer span / this
    [double] $MaxSteelPercent = 4.0,    # BS8110 3.12.6.1
    [double] $MinSteelPercent = 0.13,   # BS8110 table 3.25, high-yield bars
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# List parameters arrive as text (see ConvertTo-ProkonNumberList in Prokon.psm1).
# The [double[]]/[int[]] cast re-types the variable; without it the numbers turn back into text.
[double[]] $Thicknesses = @(ConvertTo-ProkonNumberList $Thicknesses)

# One load case, two rows of udl: dead at 1.4, live at 1.6. Self weight is added by
# the engine (density x h x self_weight_lf), so it is not in the table.
# A case with only udl rows also gives an exact short_term deflection.
$loadCases = @(
    [ordered]@{ number = 1; lf = $DeadFactor; udl = $SuperimposedDead; description = 'Superimposed dead' },
    [ordered]@{ lf = $LiveFactor; udl = $LiveLoad; description = 'Live' })
$deflLimit = [math]::Max($Lx, $Ly) * 1000 / $DeflectionRatio
Write-Host ("Bay {0} x {1} m, SDL {2} kN/m2, live {3} kN/m2  ->  long-term deflection limit {4:N1} mm" -f
    $Lx, $Ly, $SuperimposedDead, $LiveLoad, $deflLimit)

$layers = 'x_top', 'x_bot', 'y_top', 'y_bot'
$rows = foreach ($h in $Thicknesses) {
    $dx = $h - $Cover - $BarDiameter / 2            # outer layer
    $dy = $h - $Cover - $BarDiameter * 1.5          # inner layer
    $r = (Invoke-Prokon rectangular_slab analyse @{
        design_code = $DesignCode
        lx = $Lx; ly = $Ly; h = $h; dx = $dx; dy = $dy
        fcu = $Fcu; fy = $Fy
        self_weight_lf = $DeadFactor
        edge_top = $EdgeCondition; edge_bottom = $EdgeCondition
        edge_left = $EdgeCondition; edge_right = $EdgeCondition
        load_cases = $loadCases
    }).result

    # Verdicts as the engine's contract defines them (ok=true is NOT a pass).
    # 1. A point whose layer has moment but ast 0 needs compression steel: FAILED.
    #    result.ast hides this, so every one of the 133 nodes is checked.
    $noSteelPoints = @(foreach ($n in $r.nodes) {
        foreach ($k in $layers) { if ($n.moment_max.$k -gt 0 -and $n.ast.$k -eq 0) { $k } }
    }).Count
    # 2. Steel is not capped: compare with the code maximum.
    $asMax  = $MaxSteelPercent / 100 * 1000 * $h      # mm2/m
    $asWorst = ($layers | ForEach-Object { $r.ast.$_ } | Measure-Object -Maximum).Maximum
    # 3. ast is strength only: provide at least the code minimum.
    $asMin  = $MinSteelPercent / 100 * 1000 * $h
    # 4. Deflection against our own limit.
    $longTerm = $r.deflection.long_term_max

    $strengthOk = $noSteelPoints -eq 0
    $maxSteelOk = $asWorst -le $asMax
    $deflOk     = $longTerm -le $deflLimit
    [pscustomobject]@{
        h_mm          = [int]$h
        dx_mm         = $dx
        dy_mm         = $dy
        # Steel, mm2/m, each at least the code minimum: top over the columns, bottom mid-bay.
        top_x         = Format-Prokon ([math]::Max($r.ast.x_top, $asMin)) 0
        top_y         = Format-Prokon ([math]::Max($r.ast.y_top, $asMin)) 0
        bot_x         = Format-Prokon ([math]::Max($r.ast.x_bot, $asMin)) 0
        bot_y         = Format-Prokon ([math]::Max($r.ast.y_bot, $asMin)) 0
        as_max        = Format-Prokon $asMax 0
        hog_kNm_per_m = Format-Prokon ([math]::Max($r.moment_max.x_top, $r.moment_max.y_top))
        sag_kNm_per_m = Format-Prokon ([math]::Max($r.moment_max.x_bot, $r.moment_max.y_bot))
        short_term_mm = Format-Prokon $r.deflection.short_term_max
        long_term_mm  = Format-Prokon $longTerm
        no_steel_pts  = $noSteelPoints
        strength_ok   = $strengthOk
        max_steel_ok  = $maxSteelOk
        defl_ok       = $deflOk
        passes        = $strengthOk -and $maxSteelOk -and $deflOk
    }
}

$rows | Format-Table h_mm, top_x, top_y, bot_x, bot_y, as_max,
    long_term_mm, no_steel_pts, strength_ok, max_steel_ok, defl_ok, passes -AutoSize
# Steel columns are mm2/m (top over the columns, bottom mid-bay), each at least the code minimum.

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csv = Join-Path $OutDir 'rectangular_slab_thickness_sweep.csv'
$rows | Export-Csv $csv
Write-Host "All runs written to $((Resolve-Path $csv).Path)"

$best = $rows | Where-Object passes | Select-Object -First 1
if (-not $best) {
    Write-Warning 'No thickness in the range passes. Extend -Thicknesses or reduce the spans.'
    exit 1
}
Write-Host ''
Write-Host ("ANSWER: h = {0} mm flat slab for a {1} x {2} m bay.  Top steel over columns {3} / {4} mm2/m (x / y), bottom {5} / {6} mm2/m, long-term deflection {7} mm (limit {8:N1})." -f
    $best.h_mm, $Lx, $Ly, $best.top_x, $best.top_y, $best.bot_x, $best.bot_y,
    $best.long_term_mm, $deflLimit) -ForegroundColor Green
