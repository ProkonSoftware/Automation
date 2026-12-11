<#
.SYNOPSIS
Retaining Wall (C14) - size the base of a cantilever retaining wall for every
retained height on a site, and check each wall fully.

.DESCRIPTION
Real problem: a boundary wall steps down a sloping site, so the retained height
changes along its length. The contractor wants ONE standard wall per height band
(say every 0.5 m from 2.0 m to 5.0 m): how long must the heel and toe be, and
does each wall then pass overturning, sliding, bearing and crack widths?

PowerShell proportions the stem and base slab from the height (the usual rules
of thumb), then for each height:
  1. asks the engine for the shortest HEEL that meets the overturning and
     sliding factors you require:
         prokon-automation retaining_wall find_base_depth --h1=... --b=... ...
  2. rounds that heel UP to a buildable 50 mm and analyses the rounded wall:
         prokon-automation retaining_wall analyse --h1=... --d=... ...
  3. judges the analysis exactly as the engine's contract defines a failure
     (ok=true is NOT a pass): overturning, sliding, bearing, instability,
     cracking, and "no steel designed".
  4. if the wall is stable but bearing fails, lengthens the TOE by 100 mm;
     if it is stable but cracks too wide, thickens the stem foot and base slab
     by 50 mm - and repeats from 1 (the heel is re-found because both change
     overturning and sliding).
If find_base_depth refuses (no_solution), the script does what the contract
says instead: it analyses the wall at heels 50 mm apart and keeps the first
that meets both factors. -NoHeelSearch forces that route.

The search ignores bearing and cracks, which is why step 2 analyses the wall
that will actually be built. One load case is used: a uniform surcharge on the
retained soil. The ULS overturning/sliding checks and the stem shear check are
NOT in the engine's result, so they are not checked here.

Every analysed wall is written to a CSV, and the schedule is printed.

.EXAMPLE
pwsh -File .\scripts\RetainingWall-HeightSchedule.ps1
.EXAMPLE
pwsh -File .\scripts\RetainingWall-HeightSchedule.ps1 -RetainedHeights 3,4 -Surcharge 15 -AllowableBearing 150
#>
[CmdletBinding()]
param(
    # m, soil above top of base slab. Text, split on commas, because
    # "pwsh -File ... -RetainedHeights 3,4,5" passes ONE string, which [double[]]
    # would read as 345.
    [string[]] $RetainedHeights = '2.0,2.5,3.0,3.5,4.0,4.5,5.0',
    [double] $Surcharge = 10,        # kPa, unfactored (e.g. light traffic)
    [double] $FrontSoil = 0.5,       # m of soil over the toe, above top of base slab
    [double] $Phi = 30,              # degrees, soil friction angle
    [double] $Delta = 0,             # degrees, wall friction (0 = conservative)
    [double] $SoilWeight = 18,       # kN/m3
    [double] $AllowableBearing = 200,# kPa
    [double] $SfOverturning = 2.0,   # required
    [double] $SfSliding = 1.5,       # required
    [string] $ConcreteCode = 'BS8110 - 1997',
    [double] $Fcu = 30, [double] $Fy = 450,                 # MPa
    [double] $CrackLimit = 0.3,      # mm (contract default for BS8110 crack widths)
    [double] $StemTop = 0.25,        # m, stem thickness at its top
    [double] $MaxToe = 3.0,          # m, give up lengthening the toe beyond this
    [double] $MaxStemFoot = 0.8,     # m, give up thickening the stem foot beyond this
    [double] $MaxHeel = 6.0,         # m, longest heel tried when stepping with analyse
    [switch] $NoHeelSearch,          # skip find_base_depth; step the heel with analyse
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force

$heights = @($RetainedHeights -split ',' | Where-Object { $_.Trim() } |
    ForEach-Object { [double]::Parse($_.Trim(), [cultureinfo]::InvariantCulture) })
$heights | Where-Object { $_ -lt 0.5 -or $_ -gt 10 } | ForEach-Object {
    throw "Retained height $_ m is outside 0.5 to 10 m - check -RetainedHeights."
}

function Round-Up([double] $Value, [double] $Step) { [math]::Ceiling($Value / $Step - 1e-9) * $Step }

# One unfactored load case; Invoke-Prokon turns the list into JSON text.
$loadCases = @(@{ name = 'Surcharge'; w = $Surcharge })

function Test-Wall($r, [double] $d) {
    # Every failure rule from the retaining_wall contract, Cantilever walls.
    $stem = 0..50
    $cw   = @($r.wall_cw[$stem]) + @($r.base_cw)
    $instable = ($r.qmax -lt 0) -or ($null -eq $r.sf_overturning) -or
                ($null -eq $r.sf_sliding) -or ($null -eq $r.pm1)
    $noSteel  = ($cw -contains $null) -or
                @($stem | Where-Object { [math]::Abs($r.m_wall[$_]) -gt 1 -and $r.as_wall_total[$_] -eq 0 }).Count -gt 0
    $maxCw    = ($cw | Where-Object { $null -ne $_ } | Measure-Object -Maximum).Maximum
    [pscustomobject]@{
        geometry_bad = $d -lt 0
        instable     = $instable
        overturning  = $r.overturning_ratio -lt 1      # negative also fails
        sliding      = $r.sliding_ratio -lt 1
        bearing      = $r.qmax -gt $AllowableBearing
        cracking     = $maxCw -gt $CrackLimit
        no_steel     = $noSteel
        max_cw       = $maxCw
    }
}

Write-Host ("Cantilever wall, phi = {0} deg, surcharge {1} kPa, allowable bearing {2} kPa, SF ovt {3} / slide {4}" -f
    $Phi, $Surcharge, $AllowableBearing, $SfOverturning, $SfSliding)

$rows = foreach ($H in $heights) {
    # Rules-of-thumb proportions, worked out in PowerShell.
    $ab = [math]::Round([math]::Max(0.30, (Round-Up ($H / 10) 0.05)), 2)  # stem foot
    $c  = $ab                                                            # base slab
    $at = [math]::Min($StemTop, $ab)
    $b  = [math]::Round([math]::Max(0.30, (Round-Up ($H / 6) 0.05)), 2)   # first-try toe
    $common = @{
        wall_type = 'Cantilever'; concrete_code = $ConcreteCode
        h1 = $H + $c; h2 = $c + $FrontSoil; c = $c; at = $at; ab = $ab
        theta = $Phi; delta = $Delta; dg = $SoilWeight; fcu = $Fcu; fy = $Fy
        sf_overturning = $SfOverturning; sf_sliding = $SfSliding
        pmax = $AllowableBearing; load_cases = $loadCases
    }

    $trials = 0
    while ($true) {
        $trials++
        $common.h1 = $H + $c; $common.h2 = $c + $FrontSoil; $common.c = $c; $common.ab = $ab
        $heelFound = $null; $usedStepping = $false
        if (-not $NoHeelSearch) {
            $find = Invoke-Prokon retaining_wall find_base_depth ($common + @{ b = $b; d = 1.0 }) -NoThrow
            if ($find.ok) { $heelFound = $find.result.found_dimension }
            elseif ($find.error.category -ne 'no_solution') {
                throw "find_base_depth failed: [$($find.error.category)/$($find.error.code)] $($find.error.message)"
            }
        }
        if ($null -ne $heelFound) {
            $d = [math]::Round((Round-Up $heelFound 0.05), 2)
            $r = (Invoke-Prokon retaining_wall analyse ($common + @{ b = $b; d = $d })).result
        } else {
            # The search refused (or -NoHeelSearch): as the contract says, run
            # analyse at several heels instead - 50 mm steps up to -MaxHeel.
            $usedStepping = $true
            $d = 0.05
            while ($true) {
                $r = (Invoke-Prokon retaining_wall analyse ($common + @{ b = $b; d = $d })).result
                if (($r.overturning_ratio -ge 1 -and $r.sliding_ratio -ge 1) -or
                    $d + 0.05 -gt $MaxHeel + 1e-9) { break }
                $d = [math]::Round($d + 0.05, 2)
            }
        }
        $v = Test-Wall $r $d
        $stable = -not ($v.geometry_bad -or $v.instable -or $v.overturning -or $v.sliding)
        if ($stable -and $v.bearing -and $b + 0.1 -le $MaxToe + 1e-9) {
            $b = [math]::Round($b + 0.1, 2)             # spread the load: longer toe
        } elseif ($stable -and ($v.cracking -or $v.no_steel) -and $ab + 0.05 -le $MaxStemFoot + 1e-9) {
            $ab = [math]::Round($ab + 0.05, 2); $c = $ab  # more lever arm: thicker stem foot and base
        } else { break }
    }

    $pass = -not ($v.geometry_bad -or $v.instable -or $v.overturning -or $v.sliding -or
                  $v.bearing -or $v.cracking -or $v.no_steel)
    [pscustomobject]@{
        H_m          = $H
        stem_mm      = '{0:0}/{1:0}' -f ($at * 1000), ($ab * 1000)
        base_mm      = [int]($c * 1000)
        toe_m        = [math]::Round($b, 2)
        heel_found_m = Format-Prokon $heelFound 3          # '-' when the heel was stepped
        heel_by      = if ($usedStepping) { 'analyse steps' } else { 'find_base_depth' }
        heel_m       = $d
        base_len_m   = [math]::Round($b + $ab + $d, 2)
        sf_ovt       = Format-Prokon $r.sf_overturning 2
        sf_slide     = Format-Prokon $r.sf_sliding 2
        qmax_kPa     = Format-Prokon $r.qmax 0
        qmin_kPa     = Format-Prokon $r.qmin 0
        max_cw_mm    = Format-Prokon $v.max_cw 3
        stem_back    = $r.bs_zones[0]
        base_top     = $r.bs_zones[6]
        base_bottom  = $r.bs_zones[7]
        as_stem_mm2  = Format-Prokon $r.as_wall_req 0
        as_base_mm2  = Format-Prokon $r.as_base_req 0
        trials       = $trials
        fails        = (@('geometry_bad','instable','overturning','sliding','bearing','cracking','no_steel') |
                         Where-Object { $v.$_ }) -join ','
        pass         = $pass
    }
}

$rows | Format-Table H_m, stem_mm, base_mm, toe_m, heel_m, base_len_m, sf_ovt, sf_slide, qmax_kPa, max_cw_mm, stem_back, base_top, trials, fails, pass -AutoSize

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csv = Join-Path $OutDir 'retaining_wall_height_schedule.csv'
$rows | Export-Csv $csv
Write-Host "All walls written to $((Resolve-Path $csv).Path)"

$good = @($rows | Where-Object pass)
$bad  = @($rows | Where-Object { -not $_.pass })
if ($good.Count -eq 0) {
    Write-Warning 'No height gives a wall that passes. Check the soil, bearing pressure or proportions.'
    exit 1
}
Write-Host ''
if ($bad.Count -gt 0) {
    Write-Host ("Heights that do NOT pass: {0}" -f (($bad | ForEach-Object { "$($_.H_m) m ($($_.fails))" }) -join '; ')) -ForegroundColor Yellow
}
$tallest = $good | Sort-Object H_m | Select-Object -Last 1
Write-Host ("ANSWER: {0} of {1} heights pass. Base length grows from {2} m at H = {3} m to {4} m at H = {5} m (toe {6} + stem {7} + heel {8} m); stem back steel {9}." -f
    $good.Count, $rows.Count, ($good[0].base_len_m), ($good[0].H_m), $tallest.base_len_m, $tallest.H_m,
    $tallest.toe_m, ([double]$tallest.stem_mm.Split('/')[1] / 1000), $tallest.heel_m, $tallest.stem_back) -ForegroundColor Green
