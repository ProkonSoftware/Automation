<#
.SYNOPSIS
Pad Footing (C15) - size a square pad footing for each column load in a range:
the smallest plan size the soil can carry and the thinnest base that passes
shear and bending, plus the bottom steel it needs.

.DESCRIPTION
Real problem: a building grid has columns carrying a range of service loads,
all founded on the same soil with an allowable bearing pressure q_allow. For
each column load, what is the smallest square footing (to the nearest 0.1 m)
and the thinnest base (to the nearest 50 mm) that
  * keeps the SLS soil pressure within q_allow,
  * passes one-way shear in X and Y and punching shear,
  * can be designed for bending (no direction with zero steel under a moment),
  * passes overturning and sliding (relevant when a column moment or
    horizontal load is given),
and how much bottom steel does each direction need?

PowerShell does the design iteration: it starts from a hand estimate of the
plan size (P / (q_allow - self weight)) and walks upward, calling the PROKON
pad-footing engine once per trial through the CLI:

    prokon-automation pad_footing analyse --design_code="BS8110 - 1997" --a=... --yf=... --load_cases=[...]

  * bearing fails            -> widen the footing by 0.1 m
  * shear or bending fails   -> thicken the base by 50 mm
  * overturning/sliding fail -> widen the footing by 0.1 m

Verdicts follow the engine's contract exactly (ok=true is NOT a pass). Things
the engine does not check and this script does not either: shear at the column
face, crack widths (no bars are given), and soil settlement.
The bottom steel reported is max(as required, MinSteelRatio x b x h) per metre;
the engine applies no minimum itself.

Every trial is written to a CSV and the final design per load is printed.

.EXAMPLE
pwsh -File .\scripts\PadFooting-SizeForBearing.ps1
.EXAMPLE
# Lists work from a PowerShell prompt or from pwsh -File:
.\scripts\PadFooting-SizeForBearing.ps1 -AllowableBearing 300 -ServiceLoads 400,1600 -ServiceMomentX 150 -ServiceShearX 60
#>
[CmdletBinding()]
param(
    [string[]] $ServiceLoads = (500, 1000, 1500, 2000, 2500),  # kN, unfactored column load (G + Q)
    [double] $DeadFraction = 0.6,        # share of each load that is dead load G (rest is Q)
    [double] $ServiceMomentX = 0,        # kNm, unfactored column moment (with the imposed load)
    [double] $ServiceShearX = 0,         # kN, unfactored horizontal column load in X (with the imposed load)
    [double] $DeadLoadFactor = 1.4,      # ULS factors (BS8110: 1.4G + 1.6Q)
    [double] $ImposedLoadFactor = 1.6,
    [double] $AllowableBearing = 200,    # kPa, allowable soil pressure under service loads
    [double] $RequiredSfOvt = 1.5,       # overturning safety factor required at ULS
    [double] $RequiredSfSliding = 1.5,   # sliding safety factor required at ULS
    [double] $ColumnSize = 0.4,          # m, square column
    [double] $SoilCover = 0.5,           # m, soil above the top of the footing
    [double] $MinThickness = 0.3,        # m, first base thickness tried
    [string] $DesignCode = 'BS8110 - 1997',
    [double] $Fcu = 30, [double] $Fy = 450,  # MPa
    [double] $BarDepth = 60,             # mm, underside to centre of the bottom bars (dx_bot, dy_bot)
    [double] $MinSteelRatio = 0.0013,    # BS8110 Table 3.25: 0.13% bh for high-yield steel
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# List parameters arrive as text (see ConvertTo-ProkonNumberList in Prokon.psm1).
# The [double[]]/[int[]] cast re-types the variable; without it the numbers turn back into text.
[double[]] $ServiceLoads = @(ConvertTo-ProkonNumberList $ServiceLoads)

$ConcreteWeight = 24; $SoilWeight = 18   # kN/m3, the engine's defaults
$TopBarDepth = 50                        # mm, the engine's default dx_top / dy_top

# The engine reports 999999.99 when there is nothing to tip or slide.
function Format-SafetyFactor($sf) { if ($sf -ge 999999) { 'n/a' } else { Format-Prokon $sf 2 } }

$trials = [System.Collections.Generic.List[object]]::new()
$designs = foreach ($P in $ServiceLoads) {
    $G = $P * $DeadFraction
    $Q = $P - $G
    $caseName = '{0}G+{1}Q' -f $DeadLoadFactor, $ImposedLoadFactor
    # Load rows with the same name are one load case; each row carries its own ULS factor.
    # Invoke-Prokon turns this PowerShell array into the JSON text the CLI expects.
    $loadCases = @(
        @{ name = $caseName; pa = $G; lf = $DeadLoadFactor }
        @{ name = $caseName; pa = $Q; mx = $ServiceMomentX; hx = $ServiceShearX; lf = $ImposedLoadFactor }
    )

    # Hand estimate of the plan size, rounded down to 0.1 m, then walk upward.
    $net = $AllowableBearing - $MinThickness * $ConcreteWeight - $SoilCover * $SoilWeight
    $B  = [math]::Max([math]::Floor([math]::Sqrt($P / $net) * 10) / 10, $ColumnSize + 0.2)
    $yf = $MinThickness
    $final = $null

    for ($i = 0; $i -lt 40; $i++) {
        # THIN FOOTINGS rule from the contract: every bar depth at most yf x 250 mm,
        # otherwise the engine can open a blocking Windows dialog.
        if ([math]::Max($BarDepth, $TopBarDepth) -gt $yf * 250) {
            throw "Base $yf m is too thin for $BarDepth mm bar depths; raise -MinThickness."
        }
        $r = (Invoke-Prokon pad_footing analyse @{
            design_code = $DesignCode
            a = $B; b = $B; yf = $yf; z = $SoilCover
            c1 = $ColumnSize; d1 = $ColumnSize; e1 = 0; f1 = 0
            fcu = $Fcu; fy = $Fy
            allowable_bearing_pressure = $AllowableBearing
            sf_ovt = $RequiredSfOvt; sf_sliding = $RequiredSfSliding
            dx_bot = $BarDepth; dy_bot = $BarDepth
            load_cases = $loadCases
        }).result

        # Verdicts, judged on EVERY load case, exactly as the contract lists them.
        $bearingFails = $false; $ovtFails = $false; $slideFails = $false
        $shearFails = $false; $bendFails = $false; $unsolved = $false; $punchChecked = $true
        foreach ($lc in $r.load_cases) {
            if (-not $lc.is_solved) { $unsolved = $true; continue }                 # rule 6
            if ($lc.sls.pm -gt $AllowableBearing) { $bearingFails = $true }          # rule 1 (SLS pm)
            if ($lc.uls.sf_ovt -lt $RequiredSfOvt -or $lc.sls.sf_ovt -lt 1.5) { $ovtFails = $true }  # rule 2 (SLS always 1.5)
            if ($lc.uls.sf_sliding -lt $RequiredSfSliding) { $slideFails = $true }   # rule 3
            $s = $lc.shear                                                           # rule 4
            if ($s.vx -gt $s.vcx -or $s.vy -gt $s.vcy -or $s.vp -gt $s.vcp) { $shearFails = $true }
            if ($s.vp -eq 0 -and $s.vcp -eq 0) { $punchChecked = $false }
            $m = $lc.reinforcement                                                   # rule 5
            if (($m.as_x -eq 0 -and $m.mdes_x -gt 0) -or ($m.as_y -eq 0 -and $m.mdes_y -gt 0)) { $bendFails = $true }
        }
        $pass = -not ($bearingFails -or $ovtFails -or $slideFails -or $shearFails -or $bendFails -or $unsolved)

        $c = $r.critical_uls
        $asMin = $MinSteelRatio * 1000 * $yf * 1000      # mm2 per m width
        $row = [pscustomobject]@{
            load_kN       = $P
            B_m           = $B
            yf_m          = $yf
            sls_pm_kPa    = Format-Prokon $r.max_bearing_pressure_sls
            vx_vcx        = if ($c) { '{0:F2}/{1:F2}' -f $c.shear.vx, $c.shear.vcx } else { '-' }
            vp_vcp        = if (-not $punchChecked) { 'not checked' } elseif ($c) { '{0:F2}/{1:F2}' -f $c.shear.vp, $c.shear.vcp } else { '-' }
            mdes_kNm_per_m = if ($c) { Format-Prokon ([math]::Max($c.reinforcement.mdes_x, $c.reinforcement.mdes_y)) } else { '-' }
            as_req_mm2_per_m = if ($c) { Format-Prokon ([math]::Max($c.reinforcement.as_x, $c.reinforcement.as_y)) 0 } else { '-' }
            as_prov_mm2_per_m = if ($c) { Format-Prokon ([math]::Max([math]::Max($c.reinforcement.as_x, $c.reinforcement.as_y), $asMin)) 0 } else { '-' }
            min_sf_ovt    = Format-SafetyFactor (($r.load_cases | ForEach-Object { $_.uls.sf_ovt, $_.sls.sf_ovt } | Measure-Object -Minimum).Minimum)
            min_sf_slide  = Format-SafetyFactor (($r.load_cases | ForEach-Object { $_.uls.sf_sliding } | Measure-Object -Minimum).Minimum)
            bearing_fails = $bearingFails
            shear_fails   = $shearFails
            bending_fails = $bendFails
            stability_fails = $ovtFails -or $slideFails -or $unsolved
            pass          = $pass
        }
        $trials.Add($row)

        if ($pass) { $final = $row; break }
        if ($bearingFails -or $ovtFails -or $slideFails -or $unsolved) { $B = [math]::Round($B + 0.1, 2) }
        else { $yf = [math]::Round($yf + 0.05, 3) }
    }
    if ($final) { $final } else {
        Write-Warning "No design found for $P kN within 40 trials."
        [pscustomobject]@{ load_kN = $P; pass = $false }
    }
}

Write-Host ("Square pad footings, {0}x{0} m column, q_allow = {1} kPa, {2} m soil cover, fcu = {3} MPa" -f
    $ColumnSize, $AllowableBearing, $SoilCover, $Fcu)
$designs | Format-Table load_kN, B_m, yf_m, sls_pm_kPa, vx_vcx, vp_vcp, mdes_kNm_per_m, as_req_mm2_per_m, as_prov_mm2_per_m, min_sf_ovt, min_sf_slide, pass -AutoSize

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csv = Join-Path $OutDir 'pad_footing_sizing_trials.csv'
$trials | Export-Csv $csv
Write-Host "$($trials.Count) engine runs written to $((Resolve-Path $csv).Path)"
Write-Host 'Not checked by the engine or this script: shear at the column face, crack widths, settlement.'

if (@($designs | Where-Object { -not $_.pass }).Count -gt 0) {
    Write-Warning 'At least one column load has no acceptable footing. Raise the trial limit or check the inputs.'
    exit 1
}
Write-Host ''
Write-Host ('ANSWER: ' + (($designs | ForEach-Object {
    '{0} kN -> {1:N1} x {1:N1} x {2:N2} m ({3} mm2/m each way)' -f $_.load_kN, $_.B_m, $_.yf_m, $_.as_prov_mm2_per_m
}) -join '; ')) -ForegroundColor Green
