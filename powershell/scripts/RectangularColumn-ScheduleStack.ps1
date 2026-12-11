<#
.SYNOPSIS
Rectangular Column (C11) - size every lift of an interior column stack in a
braced multi-storey building, top to bottom, and write the column schedule.

.DESCRIPTION
Real problem: an interior column of a braced, flat-slab-and-beam office block
runs from the roof down to the ground. Each lift (one storey of column) carries
the floors above it, so it needs a bigger section or more steel the lower it is.
Which square section and which bars does each lift need, keeping the steel
ratio at or below a practical limit, and never letting a lift be smaller than
the one it supports?

PowerShell does the take-down and the loading, then calls the PROKON
rectangular-column engine once per trial section through the CLI:

    prokon-automation rectangular_column analyse --design_code="BS8110 - 1997" --h=... --b=... --load_cases=[...]

For each lift, working from the roof down, three ultimate load cases are built:
  1. All spans loaded (1.4Gk + 1.6Qk on every floor above). No end moments are
     given; the engine adds the code's minimum-eccentricity moment.
  2. Pattern loading in X at the floor on top of the lift: one span loaded,
     the other at 1.0Gk. The out-of-balance fixed-end moment, times the share
     the column takes, is put at the top of the lift, and half of it (the
     carry-over) at the bottom with the same sign (double curvature).
  3. The same pattern in Y.
The axial force includes the column's own weight (24 kN/m3 x 1.4) for this
lift and every lift above it, at the sizes already chosen. No imposed-load
reduction is taken (conservative).

A lift passes when, as the engine's contract defines it:
  * has_feasible_design is true (false = refused or no design),
  * perc (steel %) is at most -MaxSteelPercent and below 100 (100 = no design),
  * no load case has a unity below 0.001 (the AS3600/AS5100 overload signal),
  * every load case passes for the chosen bar size.
ok=true from the engine is NOT a pass verdict; these checks are.

Every trial is written to one CSV, the schedule to another, and the ground
lift is printed as the answer.

.EXAMPLE
pwsh -File .\scripts\RectangularColumn-ScheduleStack.ps1
.EXAMPLE
pwsh -File .\scripts\RectangularColumn-ScheduleStack.ps1 -Storeys 12 -Fcu 50 -BarDia 25 -MaxSteelPercent 3
#>
[CmdletBinding()]
param(
    [int]    $Storeys = 8,                 # lifts, roof to ground
    [double] $StoreyHeight = 3.6,          # m, floor to floor
    [double] $BeamDepth = 600,             # mm; clear height = storey height - beam depth
    [double] $EffectiveLengthFactor = 0.75,# BS8110 Table 3.19, braced, end condition 1 at both ends
    [double] $SpanX = 7.5,                 # m, grid spacing in X
    [double] $SpanY = 6.0,                 # m, grid spacing in Y
    [double] $DeadLoad = 6.5,              # kPa, Gk: slab, finishes, services
    [double] $ImposedLoad = 3.0,           # kPa, Qk: office incl. partitions
    [double] $ColumnMomentShare = 0.35,    # share of the out-of-balance floor moment taken by the lift below
    [string[]] $Sizes = (250..800 | Where-Object { $_ % 50 -eq 0 }),  # mm, square sides tried in order
    [string] $DesignCode = 'BS8110 - 1997',
    [double] $Fcu = 40, [double] $Fy = 500, # MPa (cube strength under BS8110)
    [double] $CoverToBarCentre = 50,       # mm, face to bar centre (dc_x and dc_y)
    [int]    $BarDia = 20,                 # mm, bar size for the schedule
    [double] $MaxSteelPercent = 4,         # % - practical limit; BS8110 3.12.6.2 allows 6 % (vertically cast)
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# List parameters arrive as text (see ConvertTo-ProkonNumberList in Prokon.psm1).
# The [double[]]/[int[]] cast re-types the variable; without it the numbers turn back into text.
[int[]] $Sizes = @(ConvertTo-ProkonNumberList $Sizes)

$area       = $SpanX * $SpanY                         # m2, tributary area per floor
$wUlt       = 1.4 * $DeadLoad + 1.6 * $ImposedLoad    # kPa, all spans loaded
$wDrop      = $wUlt - 1.0 * $DeadLoad                 # kPa, loaded minus unloaded span
$floorN     = $area * $wUlt                           # kN per floor, all loaded
$patternDN  = $wDrop * $area / 2                      # kN lost when half the bay is unloaded
$mPatternX  = $ColumnMomentShare * ($wDrop * $SpanY) * $SpanX * $SpanX / 12  # kNm at lift top
$mPatternY  = $ColumnMomentShare * ($wDrop * $SpanX) * $SpanY * $SpanY / 12
$le         = $EffectiveLengthFactor * ($StoreyHeight * 1000 - $BeamDepth)   # mm, lex = ley
Write-Host ("Per floor: {0:N1} kN ultimate.  Pattern moments at lift top: X {1:N1} kNm, Y {2:N1} kNm.  le = {3:F0} mm" -f
    $floorN, $mPatternX, $mPatternY, $le)

$trials   = [System.Collections.Generic.List[object]]::new()
$schedule = [System.Collections.Generic.List[object]]::new()
$selfWeightAbove = 0.0     # kN, factored weight of the lifts already chosen
$startIndex = 0            # a lift is never smaller than the one it supports

for ($lift = $Storeys; $lift -ge 1; $lift--) {
    $floorsCarried = $Storeys - $lift + 1
    $level = if ($lift -eq 1) { 'Ground' } else { "Level $($lift - 1)" }
    $chosen = $null

    for ($i = $startIndex; $i -lt $Sizes.Count; $i++) {
        $s = $Sizes[$i]
        $selfWeight = 1.4 * 24 * ($s / 1000) * ($s / 1000) * $StoreyHeight
        $nAll = $floorsCarried * $floorN + $selfWeightAbove + $selfWeight
        $nPat = $nAll - $patternDN

        # One object per ultimate load case; Invoke-Prokon turns the array into JSON.
        $cases = @(
            [ordered]@{ n = $nAll; m2x = 0;          m1x = 0;              m2y = 0;          m1y = 0 }
            [ordered]@{ n = $nPat; m2x = $mPatternX; m1x = 0.5 * $mPatternX; m2y = 0;          m1y = 0 }
            [ordered]@{ n = $nPat; m2x = 0;          m1x = 0;              m2y = $mPatternY; m1y = 0.5 * $mPatternY }
        )

        $r = (Invoke-Prokon rectangular_column analyse @{
            design_code = $DesignCode
            h = $s; b = $s
            dc_x = $CoverToBarCentre; dc_y = $CoverToBarCentre
            fcu = $Fcu; fy = $Fy
            lex = $le; ley = $le
            bracing_x = 'Braced'; bracing_y = 'Braced'
            bar_dia = $BarDia
            load_cases = $cases
        }).result

        # Verdicts exactly as the contract defines them.
        $reason = $null
        if (-not $r.has_feasible_design) {
            $reason = if (@($r.sweep_errors).Count) { "refused: $(@($r.sweep_errors)[0])" } else { 'engine gave no design' }
            $perc = $null; $bars = '-'
        } else {
            $p    = $r.preferred
            $perc = $p.perc
            $bars = $p.bar_description
            $tinyUnity = @($p.load_case_results | Where-Object { $null -ne $_.unity -and $_.unity -lt 0.001 }).Count -gt 0
            if     ($perc -ge 100)              { $reason = 'no design (steel fills section)' }
            elseif ($perc -gt $MaxSteelPercent) { $reason = "steel above $MaxSteelPercent %" }
            elseif ($tinyUnity)                 { $reason = 'overloaded (unity < 0.001)' }
            elseif (-not $p.all_pass)           { $reason = 'a load case fails' }
        }

        $row = [pscustomobject]@{
            lift        = $level
            size_mm     = "${s}x${s}"
            n_max_kN    = Format-Prokon $nAll 0
            perc        = Format-Prokon $perc 2
            ast_mm2     = if ($r.has_feasible_design) { Format-Prokon $r.preferred.ast 0 } else { '-' }
            bars        = $bars
            passes      = $null -eq $reason
            reason      = if ($reason) { $reason } else { 'OK' }
        }
        $trials.Add($row)
        if ($row.passes) { $chosen = $row; $startIndex = $i; $selfWeightAbove += $selfWeight; break }
    }

    if (-not $chosen) {
        $schedule.Add([pscustomobject]@{ lift = $level; size_mm = 'NONE'; n_max_kN = '-'; perc = '-'; ast_mm2 = '-'; bars = '-'; passes = $false; reason = 'no size in -Sizes works' })
        Write-Warning "$level : no section in -Sizes passes. Extend -Sizes, raise -Fcu or -MaxSteelPercent."
        $startIndex = $Sizes.Count   # nothing below can be sized either
        continue
    }
    $schedule.Add($chosen)
}

$schedule | Format-Table lift, size_mm, n_max_kN, ast_mm2, perc, bars, passes -AutoSize

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csvTrials   = Join-Path $OutDir 'rectangular_column_stack_trials.csv'
$csvSchedule = Join-Path $OutDir 'rectangular_column_stack_schedule.csv'
$trials   | Export-Csv $csvTrials
$schedule | Export-Csv $csvSchedule
Write-Host "$($trials.Count) engine runs written to $((Resolve-Path $csvTrials).Path)"
Write-Host "Column schedule written to $((Resolve-Path $csvSchedule).Path)"

if (@($schedule | Where-Object { -not $_.passes }).Count) {
    Write-Host 'No acceptable section for every lift - see the schedule above.' -ForegroundColor Red
    exit 1
}
$ground = $schedule[-1]
$top    = $schedule[0]
Write-Host ''
Write-Host ("ANSWER: ground lift {0} mm with {1} ({2} %, N = {3} kN); top lift {4} mm with {5}. {6} lifts scheduled." -f
    $ground.size_mm, $ground.bars, $ground.perc, $ground.n_max_kN, $top.size_mm, $top.bars, $schedule.Count) -ForegroundColor Green
