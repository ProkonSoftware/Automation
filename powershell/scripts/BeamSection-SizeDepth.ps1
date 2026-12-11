<#
.SYNOPSIS
Beam Section (C22) - find the shallowest beam depth that works for a simply
supported floor beam, and the bars it needs.

.DESCRIPTION
Real problem: a simply supported RC beam of span L carries a factored uniform
load w. Which overall depth h is the shallowest that
  * resists the moment without compression steel (m <= mu), and
  * passes shear (vv <= vcu and shear.ok),
and what tension bars and links does it need?

PowerShell works out the design actions (M = wL^2/8, V = wL/2), then sweeps h,
calling the PROKON beam-section engine once per depth through the CLI:

    prokon-automation beam_section analyse --design_code="BS8110 - 1997" --m=... --h=...

Every run is written to a CSV, and the chosen depth is printed.

.EXAMPLE
pwsh -File .\scripts\BeamSection-SizeDepth.ps1
.EXAMPLE
pwsh -File .\scripts\BeamSection-SizeDepth.ps1 -Span 9 -UltimateLoad 55 -Width 300
#>
[CmdletBinding()]
param(
    [double] $Span = 7.5,            # m
    [double] $UltimateLoad = 60,     # kN/m, factored (e.g. 1.4Gk + 1.6Qk)
    [double] $Width = 300,           # mm
    [string[]] $Depths = (350..900 | Where-Object { $_ % 50 -eq 0 }),  # mm, tried in order
    [string] $DesignCode = 'BS8110 - 1997',
    [double] $Fcu = 30, [double] $Fy = 450, [double] $Fyv = 450,       # MPa
    [double] $CoverToBarCentre = 50, # mm, face to bar centre (dc_t, dc_b, dc_s)
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# List parameters arrive as text (see ConvertTo-ProkonNumberList in Prokon.psm1).
# The [double[]]/[int[]] cast re-types the variable; without it the numbers turn back into text.
[double[]] $Depths = @(ConvertTo-ProkonNumberList $Depths)

# Design actions, worked out in PowerShell.
$M = $UltimateLoad * $Span * $Span / 8      # kNm
$V = $UltimateLoad * $Span / 2              # kN (at the support; conservative)
Write-Host ("Span {0} m, w = {1} kN/m  ->  M = {2:N1} kNm, V = {3:N1} kN" -f $Span, $UltimateLoad, $M, $V)

$rows = foreach ($h in $Depths) {
    $r = (Invoke-Prokon beam_section analyse @{
        design_code = $DesignCode
        m = $M; v = $V
        bw = $Width; h = $h
        dc_t = $CoverToBarCentre; dc_b = $CoverToBarCentre; dc_s = $CoverToBarCentre
        fcu = $Fcu; fy = $Fy; fyv = $Fyv
    }).result

    # Verdicts as the engine's contract defines them (ok=true is NOT a pass).
    $needsTopSteel = $M -gt $r.mu
    $shearFails    = ($r.vv -gt $r.vcu) -or (-not $r.'shear.ok')
    $asProvide     = [math]::Max($r.ast, $r.anom)
    $linksProvide  = [math]::Max($r.asv, $r.asvn)

    [pscustomobject]@{
        h_mm            = [int]$h
        mu_kNm          = Format-Prokon $r.mu
        ast_mm2         = Format-Prokon $r.ast 0
        as1_mm2         = Format-Prokon $r.as1 0
        provide_mm2     = Format-Prokon $asProvide 0
        vv_MPa          = Format-Prokon $r.vv 2
        vcu_MPa         = Format-Prokon $r.vcu 2
        tension_bars    = $r.reinforcement.tension_bars[0].description
        links           = $r.reinforcement.shear_links[0].description
        links_mm2_per_mm = Format-Prokon $linksProvide 3
        top_steel_needed = $needsTopSteel
        shear_fails     = $shearFails
        singly_reinforced_ok = (-not $needsTopSteel) -and (-not $shearFails)
    }
}

$rows | Format-Table h_mm, mu_kNm, ast_mm2, as1_mm2, vv_MPa, vcu_MPa, tension_bars, links, singly_reinforced_ok -AutoSize

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csv = Join-Path $OutDir 'beam_section_depth_sweep.csv'
$rows | Export-Csv $csv
Write-Host "All runs written to $((Resolve-Path $csv).Path)"

$best = $rows | Where-Object singly_reinforced_ok | Select-Object -First 1
if (-not $best) {
    Write-Warning 'No depth in the range works without compression steel. Widen the beam or extend -Depths.'
    exit 1
}
Write-Host ''
Write-Host ("ANSWER: h = {0} mm x bw = {1} mm.  Bottom steel {2} ({3} mm2 required), links {4}." -f
    $best.h_mm, $Width, $best.tension_bars, $best.provide_mm2, $best.links) -ForegroundColor Green
