<#
.SYNOPSIS
Circular Column (C12) - compare design codes: the smallest circular column, and
its steel, that each code gives for the same column under the same loads.

.DESCRIPTION
Real problem: a practice that works in several countries has a round interior
column in a braced frame, with characteristic (unfactored) dead and imposed
actions from the frame analysis. How big must it be, and how much steel does it
need, under BS 8110, Eurocode 2, ACI 318, AS 3600 and CSA A23.3? Which code
governs if one size must satisfy all of them?

The comparison is like for like, so PowerShell does the code-specific parts:
  * each code's own ultimate load combinations (e.g. 1.4G+1.6Q under BS 8110,
    1.2D+1.6L and 1.4D under ACI 318), sent together as load cases;
  * the concrete strength in each code's own terms: one class, C32/40, is
    given as the cube strength (40) under BS 8110 and the cylinder strength
    (32) under the others;
  * betad (sustained share of the factored axial load) for the ACI, CSA and
    AS codes, and the 1/200 imperfection for Eurocode 2;
  * each code's maximum steel ratio, unless -MaxSteelPercent overrides them.
Then, for each code, it sweeps the diameter, calling the PROKON circular-column
engine once per trial through the CLI:

    prokon-automation circular_column analyse --design_code="ACI 318 - 2014" --diameter=... --load_cases=[...]

A diameter passes when, as the engine's contract defines it:
  * the engine designs it (ENGINE_REFUSED "Slenderness limit ... exceeded" =
    too slender, so it fails),
  * no load case buckles (reported by the ACI, CSA and AS codes),
  * percentage_steel is at most the limit used, and below 100 (100 = no design).
ok=true from the engine is NOT a pass verdict; these checks are.
Under ACI 318 - 1999, AS3600 and NZ 3101 an Unbraced column is also designed
with every moment negated, and the case needing more steel is kept.

The engine gives a steel area only; PowerShell turns it into a bar count
(at least 6 bars in a circular column).

.EXAMPLE
pwsh -File .\scripts\CircularColumn-CompareCodes.ps1
.EXAMPLE
pwsh -File .\scripts\CircularColumn-CompareCodes.ps1 -DeadAxial 2600 -ImposedAxial 1200 -EffectiveLength 5000 -MaxSteelPercent 3
#>
[CmdletBinding()]
param(
    # Characteristic actions from the frame analysis (kN, kNm). Top = m2, bottom = m1;
    # same sign top and bottom = double curvature (normal in a braced frame).
    [double] $DeadAxial = 1800,    [double] $ImposedAxial = 750,
    [double] $DeadMxTop = 40,      [double] $DeadMxBottom = 20,
    [double] $ImposedMxTop = 30,   [double] $ImposedMxBottom = 15,
    [double] $DeadMyTop = 15,      [double] $DeadMyBottom = 8,
    [double] $ImposedMyTop = 10,   [double] $ImposedMyBottom = 5,
    [double] $EffectiveLength = 3600,           # mm, both axes
    [ValidateSet('Braced', 'Unbraced')] [string] $Bracing = 'Braced',
    [double] $FckCylinder = 32, [double] $FcuCube = 40,   # concrete class C32/40
    [double] $Fy = 500,                         # MPa
    [double] $CoverToBarCentre = 55,            # mm, face to bar centre
    [string[]] $Diameters = (300..900 | Where-Object { $_ % 50 -eq 0 }),   # mm, tried in order
    [int]    $BarDia = 20,                      # mm, for the bar count
    [double] $Inclination = 0.005,              # rad, Eurocode 2 imperfection (1/200)
    [double] $MaxSteelPercent = 0,              # %, 0 = use each code's own maximum
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# List parameters arrive as text (see ConvertTo-ProkonNumberList in Prokon.psm1).
# The [double[]]/[int[]] cast re-types the variable; without it the numbers turn back into text.
[int[]] $Diameters = @(ConvertTo-ProkonNumberList $Diameters)

# Each code: its ULS combinations as (gamma_G, gamma_Q) pairs, whether fcu is a cube
# strength, and its maximum longitudinal steel ratio (% of the gross section).
$codes = @(
    [pscustomobject]@{ Code = 'BS8110 - 1997';     Cube = $true;  MaxPct = 6; Combos = @(, @(1.4, 1.6)) }                # BS8110 3.12.6.2
    [pscustomobject]@{ Code = 'Eurocode 2 - 2004'; Cube = $false; MaxPct = 4; Combos = @(, @(1.35, 1.5)) }               # EN1992-1-1 9.5.2(3), UK NA
    [pscustomobject]@{ Code = 'ACI 318 - 2014';    Cube = $false; MaxPct = 8; Combos = @(@(1.4, 0), @(1.2, 1.6)) }    # ACI 318-14 10.6.1.1
    [pscustomobject]@{ Code = 'AS3600 - 2018';     Cube = $false; MaxPct = 4; Combos = @(@(1.35, 0), @(1.2, 1.5)) }   # AS3600-2018 10.7.1
    [pscustomobject]@{ Code = 'CSA-A23.3:2019';    Cube = $false; MaxPct = 8; Combos = @(@(1.4, 0), @(1.25, 1.5)) }   # CSA A23.3-19 10.9.2
)
$negateWhenUnbraced = 'ACI 318 - 1999', 'AS3600 - 2001', 'AS3600 - 2009', 'AS3600 - 2018', 'NZ 3101 - 2006'
$barArea = [math]::PI * $BarDia * $BarDia / 4

function New-LoadCase([double] $gG, [double] $gQ, [double] $sign) {
    [ordered]@{
        n   = $gG * $DeadAxial + $gQ * $ImposedAxial
        m2x = $sign * ($gG * $DeadMxTop    + $gQ * $ImposedMxTop)
        m1x = $sign * ($gG * $DeadMxBottom + $gQ * $ImposedMxBottom)
        m2y = $sign * ($gG * $DeadMyTop    + $gQ * $ImposedMyTop)
        m1y = $sign * ($gG * $DeadMyBottom + $gQ * $ImposedMyBottom)
    }
}

$trials  = [System.Collections.Generic.List[object]]::new()
$summary = foreach ($c in $codes) {
    $limit = if ($MaxSteelPercent -gt 0) { $MaxSteelPercent } else { $c.MaxPct }
    # Sustained (dead) share of the factored axial load in the combination with imposed load.
    $main  = $c.Combos[-1]
    $betad = ($main[0] * $DeadAxial) / ($main[0] * $DeadAxial + $main[1] * $ImposedAxial)
    $signs = if ($Bracing -eq 'Unbraced' -and $negateWhenUnbraced -contains $c.Code) { 1, -1 } else { , 1 }
    $best = $null

    foreach ($d in $Diameters) {
        $inputs = @{
            design_code = $c.Code
            diameter = $d; cover = $CoverToBarCentre
            fcu = if ($c.Cube) { $FcuCube } else { $FckCylinder }
            fy = $Fy
            lex = $EffectiveLength; ley = $EffectiveLength
            bracing_x = $Bracing; bracing_y = $Bracing
            deltas = 1           # no sway magnification (ssperc_x/y stay 0)
            betad = $betad
        }
        if ($c.Code -like 'Eurocode 2*') { $inputs.incl = $Inclination }

        # Design once per moment sign needed, keep the answer needing more steel.
        $r = $null; $refusal = $null
        foreach ($sign in $signs) {
            $inputs.load_cases = @($c.Combos | ForEach-Object { New-LoadCase $_[0] $_[1] $sign })
            $env = Invoke-Prokon circular_column analyse $inputs -NoThrow
            if (-not $env.ok) {
                if ($env.error.code -eq 'ENGINE_REFUSED') { $refusal = $env.error.message; break }
                throw "circular_column analyse failed for $($c.Code), d=$d : [$($env.error.code)] $($env.error.message)"
            }
            if (-not $r -or $env.result.total_as -gt $r.total_as) { $r = $env.result }
        }

        # Verdicts exactly as the contract defines them.
        $reason = $null
        if     ($refusal)                                    { $reason = "refused: $refusal" }
        elseif (@($r.load_case_results | Where-Object buckles).Count) { $reason = 'buckles' }
        elseif ($r.percentage_steel -ge 100)                 { $reason = 'no design (steel fills section)' }
        elseif ($r.percentage_steel -gt $limit)              { $reason = "steel above $limit %" }

        $bars = if ($r -and -not $refusal) { [math]::Max(6, [math]::Ceiling($r.total_as / $barArea)) } else { $null }
        $row = [pscustomobject]@{
            code         = $c.Code
            diameter_mm  = $d
            fc_MPa       = $inputs.fcu
            total_as_mm2 = if ($r -and -not $refusal) { Format-Prokon $r.total_as 0 } else { '-' }
            steel_pct    = if ($r -and -not $refusal) { Format-Prokon $r.percentage_steel 2 } else { '-' }
            limit_pct    = $limit
            bars         = if ($bars) { "${bars}Y$BarDia" } else { '-' }
            passes       = $null -eq $reason
            reason       = if ($reason) { $reason } else { 'OK' }
        }
        $trials.Add($row)
        if ($row.passes) { $best = $row; break }
    }
    if ($best) { $best } else {
        [pscustomobject]@{ code = $c.Code; diameter_mm = $null; fc_MPa = $null; total_as_mm2 = '-'; steel_pct = '-';
                           limit_pct = $limit; bars = '-'; passes = $false; reason = 'no diameter in -Diameters works' }
    }
}

$summary | Format-Table code, diameter_mm, fc_MPa, total_as_mm2, steel_pct, limit_pct, bars, passes -AutoSize

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csvTrials  = Join-Path $OutDir 'circular_column_code_trials.csv'
$csvSummary = Join-Path $OutDir 'circular_column_code_comparison.csv'
$trials  | Export-Csv $csvTrials
$summary | Export-Csv $csvSummary
Write-Host "$($trials.Count) designs written to $((Resolve-Path $csvTrials).Path)"
Write-Host "Comparison written to $((Resolve-Path $csvSummary).Path)"

$failed = @($summary | Where-Object { -not $_.passes })
if ($failed.Count) {
    Write-Warning "No diameter in the range works under: $($failed.code -join ', '). Extend -Diameters or raise the concrete class."
    exit 1
}
$dMax = ($summary | Measure-Object diameter_mm -Maximum).Maximum
$dMin = ($summary | Measure-Object diameter_mm -Minimum).Minimum
$governing = @($summary | Where-Object diameter_mm -eq $dMax)
$smallest  = @($summary | Where-Object diameter_mm -eq $dMin)
function Format-CodeList($rows) { ($rows | ForEach-Object { "$($_.code) ($($_.bars), $($_.steel_pct) %)" }) -join ', ' }
$smallestText = if ($dMin -lt $dMax) { " Smallest: $dMin mm under $(Format-CodeList $smallest)." } else { ' Every code needs the same diameter.' }
Write-Host ''
Write-Host ("ANSWER: a {0} mm column satisfies all {1} codes; governed by {2}.{3}" -f
    $dMax, $summary.Count, (Format-CodeList $governing), $smallestText) -ForegroundColor Green
