<#
.SYNOPSIS
General Column (C13) - size the legs and bars of an L-shaped corner column hidden
in the corner where two walls meet.

.DESCRIPTION
Real problem: architects often want a building's corner column to be an "L" that
hides inside the corner of two walls, with legs no thicker than the walls. A
rectangular-column program cannot check that shape. For a double-height lobby
column carrying biaxial ultimate loads, which leg thickness is the thinnest that
works, and which bar size does it need?

PowerShell builds the L outline and a 10-bar layout for each leg thickness, works
out the gross section's least radius of gyration (for the code's slenderness
limit), then sweeps the bar diameter, calling the PROKON general-column engine
once per trial through the CLI:

    prokon-automation general_column analyse --design_code="BS8110 - 1997" --section=[...] --load_cases=[...]

Each trial is judged FAILED, exactly as the engine's contract defines it, when
  1. has_feasible_design is false, or
  2. any load case reports buckles true, or
  3. the column is more slender than its code allows
     (effective length / least radius of gyration / 3.46 > 60), or
  4. steel_area is below the code minimum
     (0.4 % of (concrete_area + steel_area/2), +0.01 % per MPa of fcu above 60;
     0.8 % under IS:456 and HK Concrete), or above -MaxSteelPercent, or
  5. concrete_area or bar_count is not what PowerShell built.

Only the BS8110-family codes (and IS:456) are offered: under ACI 318, AS3600,
CSA, NZ 3101, AS5100 and SP 63 a slender column can make the engine open a
Windows error window that blocks the call.

Every trial is written to a CSV, and the chosen section is printed.

.EXAMPLE
pwsh -File .\scripts\GeneralColumn-LShapedCornerColumn.ps1
.EXAMPLE
pwsh -File .\scripts\GeneralColumn-LShapedCornerColumn.ps1 -Length 4.5 -LegLength 700 -Fcu 30
.EXAMPLE
# Lists work from a PowerShell prompt or from pwsh -File:
.\scripts\GeneralColumn-LShapedCornerColumn.ps1 -DesignCode 'HK Concrete - 2013' -LegThicknesses 250,300 -BarDiameters 16,20,25
#>
[CmdletBinding()]
param(
    [double] $Length = 6.0,                 # m, clear height (double-height lobby)
    [double] $EffectiveLengthFactor = 0.85, # braced; your code's beta (the engine does not derive it)
    [double] $LegLength = 600,              # mm, outside length of each leg of the L
    [string[]] $LegThicknesses = @(200, 250, 300),        # mm, tried in order (thinnest first)
    [string[]] $BarDiameters = @(12, 16, 20, 25, 32),     # mm, tried in order (smallest first)
    [double] $CoverToBarCentre = 50,        # mm, face to bar centre
    [ValidateSet('BS8110 - 1997', 'BS8110 - 1985', 'SABS 0100 - 2000', 'CP65 - 1999',
                 'HK Concrete - 2004', 'HK Concrete - 2013', 'HK Concrete - 2020', 'IS:456 - 2000')]
    [string] $DesignCode = 'BS8110 - 1997',
    [double] $Fcu = 40, [double] $Fy = 450, # MPa
    [double] $MaxSteelPercent = 6,          # % of concrete area, your code's maximum (engine applies none)
    # Ultimate load cases: axial kN (compression +), end moments kNm. Same-sign end
    # moments = double curvature, opposite sign = single curvature.
    [object[]] $LoadCases = @(
        [ordered]@{ number = 1; designation = '1.4DL + 1.6LL';      axial = 5000; moment_x_top = 80;  moment_x_bottom = -50; moment_y_top = 80;  moment_y_bottom = -50 }
        [ordered]@{ number = 2; designation = '1.2(DL + LL + WLx)'; axial = 4000; moment_x_top = 200; moment_x_bottom = 160; moment_y_top = 50;  moment_y_bottom = -40 }
        [ordered]@{ number = 3; designation = '1.2(DL + LL + WLy)'; axial = 4000; moment_x_top = 50;  moment_x_bottom = -40; moment_y_top = 200; moment_y_bottom = 160 }
        [ordered]@{ number = 4; designation = '1.0DL + 1.4WLx';     axial = 2000; moment_x_top = 250; moment_x_bottom = 220; moment_y_top = 0;   moment_y_bottom = 0 }
    ),
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# List parameters arrive as text (see ConvertTo-ProkonNumberList in Prokon.psm1).
# The [double[]]/[int[]] cast re-types the variable; without it the numbers turn back into text.
[double[]] $LegThicknesses = @(ConvertTo-ProkonNumberList $LegThicknesses)
[double[]] $BarDiameters = @(ConvertTo-ProkonNumberList $BarDiameters)

# --- Geometry, worked out in PowerShell -------------------------------------------

function Get-LOutline([double] $L, [double] $t) {
    # The L, corner at the origin: one leg along +x, the other along +y.
    @(@(0, 0), @($L, 0), @($L, $t), @($t, $t), @($t, $L), @(0, $L))
}

function Get-LBars([double] $L, [double] $t, [double] $c) {
    # 10 bars: both faces of each leg, at its ends and middle, sharing the corner bars.
    $mid = ($t + $L) / 2 - $c   # midway along the inside face
    @(  @($c, $c),        @(($L / 2), $c),   @(($L - $c), $c),       # outside face, x leg
        @(($L - $c), ($t - $c)), @($mid, ($t - $c)),                 # inside face, x leg
        @(($t - $c), ($t - $c)),                                     # re-entrant corner
        @(($t - $c), $mid), @(($t - $c), ($L - $c)),                 # inside face, y leg
        @($c, ($L - $c)), @($c, ($L / 2)) )                          # outside face, y leg
}

function Get-PolygonProperties([object[]] $P) {
    # Area, centroid and principal second moments of a simple polygon (Green's theorem).
    $A = 0; $Sx = 0; $Sy = 0; $Ixx = 0; $Iyy = 0; $Ixy = 0
    for ($i = 0; $i -lt $P.Count; $i++) {
        $x0, $y0 = $P[$i]; $x1, $y1 = $P[($i + 1) % $P.Count]
        $k = $x0 * $y1 - $x1 * $y0
        $A   += $k / 2
        $Sx  += ($x0 + $x1) * $k / 6
        $Sy  += ($y0 + $y1) * $k / 6
        $Ixx += ($y0 * $y0 + $y0 * $y1 + $y1 * $y1) * $k / 12
        $Iyy += ($x0 * $x0 + $x0 * $x1 + $x1 * $x1) * $k / 12
        $Ixy += ($x0 * $y1 + 2 * $x0 * $y0 + 2 * $x1 * $y1 + $x1 * $y0) * $k / 24
    }
    $cx = $Sx / $A; $cy = $Sy / $A
    $Iu = $Ixx - $A * $cy * $cy; $Iv = $Iyy - $A * $cx * $cx; $Iuv = $Ixy - $A * $cx * $cy
    $Imin = ($Iu + $Iv) / 2 - [math]::Sqrt([math]::Pow(($Iu - $Iv) / 2, 2) + $Iuv * $Iuv)
    [pscustomobject]@{ Area = $A; Rmin = [math]::Sqrt($Imin / $A) }
}

function Get-MinSteelPercent([string] $Code, [double] $Fcu) {
    # The minimum the PROKON desktop program flags, per the engine's contract (check 4).
    if ($Code -like 'HK Concrete*' -or $Code -like 'IS:456*') { return 0.8 }
    return 0.4 + 0.01 * [math]::Max(0, $Fcu - 60)
}

$minPct   = Get-MinSteelPercent $DesignCode $Fcu
Write-Host ("{0}: {1} m long (le = {2:N2} m), legs {3} mm, fcu {4} MPa, {5} load cases" -f
    $DesignCode, $Length, ($Length * $EffectiveLengthFactor), $LegLength, $Fcu, @($LoadCases).Count)

# --- The sweep: leg thickness (outer loop) x bar diameter (inner loop) -------------

$rows = foreach ($t in $LegThicknesses) {
    $outline = Get-LOutline $LegLength $t
    $bars    = Get-LBars $LegLength $t $CoverToBarCentre
    $props   = Get-PolygonProperties $outline
    $slenderness = $Length * 1000 * $EffectiveLengthFactor / $props.Rmin / 3.46   # check 3, BS8110 family

    foreach ($dia in $BarDiameters) {
        $section = [System.Collections.Generic.List[object]]::new()
        $section.Add([ordered]@{ code = '+'; x = $outline[0][0]; y = $outline[0][1] })
        foreach ($p in $outline[1..($outline.Count - 1)]) { $section.Add([ordered]@{ code = 'L'; x = $p[0]; y = $p[1] }) }
        foreach ($b in $bars) {
            $section.Add([ordered]@{ code = '+'; x = $b[0]; y = $b[1] })
            $section.Add([ordered]@{ code = 'B'; x = $dia })
        }

        $r = (Invoke-Prokon general_column analyse @{
            design_code = $DesignCode
            length = $Length; effective_length_factor = $EffectiveLengthFactor
            fcu = $Fcu; fy = $Fy
            section    = $section      # Invoke-Prokon sends lists as JSON text
            load_cases = @($LoadCases)
        }).result

        # Verdicts as the engine's contract defines them (ok=true is NOT a pass).
        $buckles    = @($r.load_cases | Where-Object buckles).Count -gt 0                   # check 2
        $tooSlender = $slenderness -gt 60                                                   # check 3
        $asMin      = $minPct / 100 * ($r.concrete_area + $r.steel_area / 2)                # check 4
        $steelOk    = ($r.steel_area -ge $asMin) -and ($r.reinforcement_ratio -le $MaxSteelPercent)
        $shapeOk    = ([math]::Abs($r.concrete_area - $props.Area) -lt 1) -and ($r.bar_count -eq $bars.Count)  # check 5
        $works      = $r.has_feasible_design -and -not $buckles -and -not $tooSlender -and $steelOk -and $shapeOk
        $reasons    = @(
            if (-not $r.has_feasible_design) { 'capacity < 1' }
            if ($buckles)    { 'buckles' }
            if ($tooSlender) { 'too slender' }
            if (-not $steelOk) { 'steel % out of range' }
            if (-not $shapeOk) { 'section not as built' } )

        [pscustomobject]@{
            leg_mm          = [int]$t
            bar_mm          = [int]$dia
            bars            = "$($r.bar_count)Y$([int]$dia)"
            area_mm2        = Format-Prokon $r.concrete_area 0
            steel_pct       = Format-Prokon $r.reinforcement_ratio 2
            rmin_mm         = Format-Prokon $props.Rmin 1
            slenderness     = Format-Prokon $slenderness 1
            # Text with 3 decimals: Format-Table would otherwise show 0.998 as 1.00.
            capacity_factor = [string]::Format([cultureinfo]::InvariantCulture, '{0:0.000}', $r.min_capacity_factor)
            critical        = "LC$($r.critical_load_case) $($r.critical_position)"
            feasible        = $r.has_feasible_design
            buckles         = $buckles
            too_slender     = $tooSlender
            steel_ok        = $steelOk
            shape_ok        = $shapeOk
            works           = $works
            verdict         = if ($works) { 'OK' } else { 'FAIL: ' + ($reasons -join ', ') }
        }
    }
}

$rows | Format-Table leg_mm, bars, area_mm2, steel_pct, slenderness, capacity_factor, critical, verdict -AutoSize

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csv = Join-Path $OutDir 'general_column_L_corner_sweep.csv'
$rows | Export-Csv $csv
Write-Host "All runs written to $((Resolve-Path $csv).Path)"

# Thinnest leg first, then smallest bar: the first that works is the answer.
$best = $rows | Where-Object works | Select-Object -First 1
if (-not $best) {
    Write-Warning 'No leg thickness and bar size in the range works. Lengthen the legs, raise fcu or extend -LegThicknesses.'
    exit 1
}
Write-Host ''
Write-Host ("ANSWER: L-column {0} x {0} mm legs, {1} mm thick, with {2} ({3} % steel); capacity factor {4} (critical {5})." -f
    $LegLength, $best.leg_mm, $best.bars, $best.steel_pct, $best.capacity_factor, $best.critical) -ForegroundColor Green
