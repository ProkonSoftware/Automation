<#
.SYNOPSIS
Crack Widths (C21) - find the thinnest cantilevered water-tank wall, and the
lightest vertical bars at its base, that keep cracks within the water-retaining
limit.

.DESCRIPTION
Real problem: the wall of an open reservoir or tank cantilevers from its base slab
and holds back water of depth H. Under BS8007 the cracks on its water face must
stay within 0.2 mm (severe exposure) both under the water pressure and under
early-age thermal contraction while the wall is restrained by the base. Which
wall thickness is the thinnest that works, and what are the lightest practical
vertical bars for it?

PowerShell works out the service moment at the base (M = gamma_w x H^3 / 6 per
metre run) and the surface-zone depth (h/2, at most 250 mm), then for each wall
thickness tries a practical grid of bar sizes and spacings from the lightest up,
calling the PROKON crack-width engine once per trial through the CLI:

    prokon-automation crack_widths analyse --design_code="BS8007 - 1987" --user_slab_bars=Y16@150 --load_cases=[...]

Two load cases: 1 = hydrostatic bending, 2 = early thermal contraction (T1, T2).
A trial passes, exactly as the engine's contract defines it, when in EVERY case
  * user_slab_result exists (the bar text was understood),
  * calc_result.governing_crack_width is not null (it was checked),
  * meets_all_criteria is true (crack width <= limit, moment capacity >= moment_ult),
  * calc_result.steel_area >= critical_reinforcement_ratio x hef x 1000
    (the engine does not check this for your own bars), and
  * moment_ult <= 0.156 fcu b d^2 - the concrete's own moment capacity
    (BS8110 K'), which the contract says the engine never checks.

Every trial is written to a CSV, and the chosen wall and bars are printed.

.EXAMPLE
pwsh -File .\scripts\CrackWidths-WaterTankWall.ps1
.EXAMPLE
pwsh -File .\scripts\CrackWidths-WaterTankWall.ps1 -WaterDepth 5 -Cover 50
.EXAMPLE
# Lists work from a PowerShell prompt or from pwsh -File:
.\scripts\CrackWidths-WaterTankWall.ps1 -Thicknesses 300,350,400 -Spacings 150,100
#>
[CmdletBinding()]
param(
    [double] $WaterDepth = 4.0,              # m, retained water depth above the wall base
    [double] $WaterUnitWeight = 9.81,        # kN/m3
    [double] $UltimateLoadFactor = 1.4,      # on the water load
    [string[]] $Thicknesses = @(250, 300, 350, 400, 450, 500),  # mm, tried thinnest first
    [string[]] $BarDiameters = @(12, 16, 20, 25),               # mm
    [string[]] $Spacings = @(200, 150, 125, 100),               # mm
    [double] $Cover = 40,                    # mm, to the bar surface
    [double] $Fcu = 40, [double] $Fy = 450,  # MPa (fcu is the cube strength under BS8007)
    [double] $CrackLimit = 0.2,              # mm, BS8007 severe exposure
    [double] $T1 = 30,                       # degC, early-age temperature drop
    [double] $T2 = 10,                       # degC, further seasonal drop
    [double] $RestraintFactor = 0.5,         # wall cast on to a mature base
    [double] $ThermalExpansion = 0.000012,   # per degC
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# List parameters arrive as text (see ConvertTo-ProkonNumberList in Prokon.psm1).
# The [double[]]/[int[]] cast re-types the variable; without it the numbers turn back into text.
[double[]] $Thicknesses = @(ConvertTo-ProkonNumberList $Thicknesses)
[double[]] $BarDiameters = @(ConvertTo-ProkonNumberList $BarDiameters)
[double[]] $Spacings = @(ConvertTo-ProkonNumberList $Spacings)

# Design actions, worked out in PowerShell (per metre run of wall).
$M = $WaterUnitWeight * [math]::Pow($WaterDepth, 3) / 6     # kNm/m, service, at the base
Write-Host ("Water depth {0} m  ->  service M = {1:N1} kNm/m (ultimate {2:N1}); limit {3} mm" -f
    $WaterDepth, $M, ($M * $UltimateLoadFactor), $CrackLimit)

$loadCases = @(
    [ordered]@{ n = 1; m = $M; m_uls = $UltimateLoadFactor }          # hydrostatic bending
    [ordered]@{ n = 2; m = 0;  m_uls = $UltimateLoadFactor; t1 = $T1; t2 = $T2 }  # early thermal
)

# The bar grid, lightest first (area per metre = pi d^2 / 4 x 1000 / s).
$grid = foreach ($d in $BarDiameters) { foreach ($s in $Spacings) {
    [pscustomobject]@{ Bars = "Y{0}@{1}" -f $d, $s; Area = [math]::PI * $d * $d / 4 * 1000 / $s }
} }
$grid = $grid | Sort-Object Area

$rows = foreach ($h in $Thicknesses) {
    $hef = [math]::Min($h / 2, 250)      # BS8007 surface zone of a wall cast in one lift

    foreach ($g in $grid) {
        $r = (Invoke-Prokon crack_widths analyse @{
            design_code = 'BS8007 - 1987'
            h = $h; hef = $hef; b = 1000; cover = $Cover
            fcu = $Fcu; fy = $Fy
            allowable_crack_width = $CrackLimit
            restraint_factor = $RestraintFactor; thermal_expansion = $ThermalExpansion
            user_slab_bars = $g.Bars
            load_cases = $loadCases
        }).result

        # Verdicts as the engine's contract defines them (ok=true is NOT a pass),
        # judged in every load case.
        $checks = foreach ($lc in $r.load_cases) {
            $u = $lc.user_slab_result
            if ($null -eq $u) { throw "The engine did not understand the bar text '$($g.Bars)'." }
            $c = $u.calc_result
            # BS8007 always returns the ratio (only IS456 and ACI224.1 return null).
            $rhoCrit = $c.critical_reinforcement_ratio
            if ($null -eq $rhoCrit) { throw 'critical_reinforcement_ratio came back null; this script expects BS8007 - 1987.' }
            $concreteMu = 0.156 * $Fcu * 1000 * $c.effective_depth * $c.effective_depth / 1e6   # kNm/m
            [pscustomobject]@{
                Case       = $lc.load_case_number
                Width      = $c.governing_crack_width
                Checked    = $null -ne $c.governing_crack_width
                Meets      = [bool]$u.meets_all_criteria
                AsMin      = $rhoCrit * $hef * 1000
                MinSteelOk = $c.steel_area -ge $rhoCrit * $hef * 1000
                ConcreteOk = $lc.moment_ult -le $concreteMu
            }
        }
        $hydro   = $checks | Where-Object Case -eq 1
        $thermal = $checks | Where-Object Case -eq 2
        $passes  = -not ($checks | Where-Object { -not ($_.Checked -and $_.Meets -and $_.MinSteelOk -and $_.ConcreteOk) })

        [pscustomobject]@{
            h_mm           = [int]$h
            bars           = $g.Bars
            As_mm2_per_m   = [int][math]::Round($g.Area)
            As_min_mm2     = [int][math]::Round(($checks.AsMin | Measure-Object -Maximum).Maximum)
            # Text with 3 decimals: Format-Table would otherwise show 0.199 as 0.20.
            w_water_mm     = [string]::Format([cultureinfo]::InvariantCulture, '{0:0.000}', $hydro.Width)
            w_thermal_mm   = [string]::Format([cultureinfo]::InvariantCulture, '{0:0.000}', $thermal.Width)
            meets_criteria = -not ($checks | Where-Object { -not $_.Meets })
            min_steel_ok   = -not ($checks | Where-Object { -not $_.MinSteelOk })
            concrete_ok    = -not ($checks | Where-Object { -not $_.ConcreteOk })
            passes         = $passes
        }
        if ($passes) { break }    # the grid is lightest first: the first pass is the lightest
    }
}

$rows | Format-Table -AutoSize

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csv = Join-Path $OutDir 'crack_widths_tank_wall_sweep.csv'
$rows | Export-Csv $csv
Write-Host "All runs written to $((Resolve-Path $csv).Path)"

$best = $rows | Where-Object passes | Select-Object -First 1
if (-not $best) {
    Write-Warning 'No wall thickness and bar grid in the range keeps the cracks within the limit. Extend -Thicknesses or -BarDiameters.'
    exit 1
}
Write-Host ''
Write-Host ("ANSWER: wall h = {0} mm with vertical {1} ({2} mm2/m) on the water face; crack widths {3} mm (water) and {4} mm (thermal) <= {5} mm." -f
    $best.h_mm, $best.bars, $best.As_mm2_per_m, $best.w_water_mm, $best.w_thermal_mm, $CrackLimit) -ForegroundColor Green
$lightest = $rows | Where-Object passes | Sort-Object As_mm2_per_m, h_mm | Select-Object -First 1
Write-Host ("Least steel instead: h = {0} mm with {1} ({2} mm2/m)." -f $lightest.h_mm, $lightest.bars, $lightest.As_mm2_per_m)
