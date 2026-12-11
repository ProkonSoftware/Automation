<#
.SYNOPSIS
Continuous Beam (C01) - find the shallowest depth for a multi-span continuous
floor beam that passes shear, steel, deflection and crack-width checks.

.DESCRIPTION
Real problem: a reinforced-concrete floor beam runs continuously over several
spans (default 6 m + 7.5 m + 6 m) and carries characteristic dead and live
loads from the slab, plus its own self-weight. Which overall depth h is the
shallowest that, at EVERY point along the beam and under the worst live-load
pattern,
  * keeps the shear stress below the code maximum (links cannot fix that),
  * keeps the required steel in each face below the code maximum ratio,
  * needs no compression steel (unless -AllowCompressionSteel),
  * keeps the total long-term deflection of each span within span/250, and
  * keeps the bottom crack width within 0.3 mm?

PowerShell builds the beam model, sweeps h, and calls the PROKON continuous-beam
engine once per depth through the CLI:

    prokon-automation continuous_beam analyse --design_code="BS8110 - 1997" --sections=[...] ...

The engine itself applies NO limits (ok=true is not a pass), so every verdict
below is computed here, exactly as the engine's contract says to.
Every run is written to a CSV, and the chosen depth is printed.

.EXAMPLE
pwsh -File .\scripts\ContinuousBeam-SizeDepth.ps1
.EXAMPLE
pwsh -File .\scripts\ContinuousBeam-SizeDepth.ps1 -Spans 5,8,8,5 -LiveLoad 20 -Width 350
#>
[CmdletBinding()]
param(
    [string[]] $Spans = (6, 7.5, 6),  # m, left to right
    [double] $DeadLoad = 25,          # kN/m, characteristic superimposed dead (slab, finishes) - self-weight is added
    [double] $LiveLoad = 15,          # kN/m, characteristic imposed load
    [double] $Width = 300,            # mm
    [string[]] $Depths =(350..900 | Where-Object { $_ % 50 -eq 0 }),  # mm, tried in order
    [string] $DesignCode = 'BS8110 - 1997',
    [double] $DeadLoadFactor = 1.4, [double] $LiveLoadFactor = 1.6,   # BS8110 Table 2.1 (engine defaults do not follow the code)
    [double] $Fcu = 30, [double] $Fy = 450, [double] $Fyv = 450,       # MPa (engine's fyv default is 250)
    [double] $CoverToBarCentre = 50,  # mm, face to bar centre (cover_top, cover_bot)
    [double] $ConcreteDensity = 24,   # kN/m3 - without it the engine adds no self-weight
    [double] $CreepCoefficient = 2.5,
    [double] $ShrinkageStrain = 0.0003,
    [double] $LivePermanentPercent = 25,
    [double] $MaxSteelPercent = 4,    # BS8110 3.12.6.1: 4% of gross area per face
    [double] $DeflectionSpanRatio = 250,  # BS8110 3.2.1.2: total deflection <= span/250
    [double] $MaxCrackWidth = 0.3,    # mm, BS8110 3.2.4.1
    [switch] $AllowCompressionSteel,
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# List parameters arrive as text (see ConvertTo-ProkonNumberList in Prokon.psm1).
# The [double[]]/[int[]] cast re-types the variable; without it the numbers turn back into text.
[double[]] $Spans = @(ConvertTo-ProkonNumberList $Spans)
[double[]] $Depths = @(ConvertTo-ProkonNumberList $Depths)
# Range checks: a span the engine cannot take (e.g. 5885 m) crashes it rather than being refused.
if ($Spans | Where-Object { $_ -lt 0.01 -or $_ -gt 100 }) { throw 'Each span must be 0.01 to 100 m.' }
if ($Depths | Where-Object { $_ -lt 100 -or $_ -gt 3000 }) { throw 'Each depth must be 100 to 3000 mm.' }

# The beam model that does not change with depth.
$segments = for ($s = 1; $s -le $Spans.Count; $s++) { @{ span = $s; length = $Spans[$s - 1]; sec_left = 1 } }
$supports = for ($n = 1; $n -le $Spans.Count + 1; $n++) { @{ n = $n } }
$loads = foreach ($s in 1..$Spans.Count) {
    @{ case = 'Dead'; span = $s; w_left = $DeadLoad }
    @{ case = 'Live'; span = $s; w_left = $LiveLoad }
}

# BS8110 3.4.5.2: upper limit on shear stress, 0.8 sqrt(fcu) and at most 5 MPa (8 MPa when fcu >= 60, per the contract).
$vMax = [math]::Min(0.8 * [math]::Sqrt($Fcu), $(if ($Fcu -ge 60) { 8 } else { 5 }))
Write-Host ("{0} spans ({1} m), Gk = {2} + self-weight, Qk = {3} kN/m, bw = {4} mm, v_max = {5:N2} MPa" -f
    $Spans.Count, ($Spans -join ' + '), $DeadLoad, $LiveLoad, $Width, $vMax)

$rows = foreach ($h in $Depths) {
    # ENGINE DIALOG guard (contract): with redistribution <= 10%, each cover must be below
    # 0.25 x (h - the other cover), or a blocking Windows dialog can open. Skip such depths.
    if ($CoverToBarCentre -ge 0.25 * ($h - $CoverToBarCentre)) {
        Write-Warning "h = $h mm skipped: cover $CoverToBarCentre mm is too deep for it (engine dialog risk)."
        continue
    }

    $r = (Invoke-Prokon continuous_beam analyse @{
        design_code = $DesignCode
        fcu = $Fcu; fy = $Fy; fyv = $Fyv
        cover_top = $CoverToBarCentre; cover_bot = $CoverToBarCentre
        dead_load_factor = $DeadLoadFactor; live_load_factor = $LiveLoadFactor
        concrete_density = $ConcreteDensity
        creep_coefficient = $CreepCoefficient; shrinkage_strain = $ShrinkageStrain
        live_permanent_percent = $LivePermanentPercent
        sections = @(@{ n = 1; bw = $Width; d = $h })
        segments = $segments
        supports = $supports
        loads    = $loads
    }).result
    $e = $r.envelopes

    # Contract: if the last span's last_position exceeds position_count the result is meaningless.
    if ($r.spans[-1].last_position -gt $r.position_count) { throw "h = $h mm: beam needed more than 2000 points; result meaningless." }

    # Verdicts, checked at every position, as the contract defines them.
    $dEff = $h - $CoverToBarCentre
    $areaGross = $Width * $h
    # 0.0, not 0: [math]::Max(0, 1.79) picks the integer overload and returns 2.
    $vPeak = 0.0; $asPeak = 0.0; $asvPeak = 0.0; $compression = $false
    for ($i = 0; $i -lt $r.position_count; $i++) {
        $v = [math]::Max([math]::Abs($e.shear_negative[$i]), [math]::Abs($e.shear_positive[$i])) * 1000 / ($Width * $dEff)
        $vPeak = [math]::Max($vPeak, $v)
        $asPeak = [math]::Max($asPeak, [math]::Max([math]::Abs($e.ast_top[$i]), [math]::Abs($e.ast_bottom[$i])))
        $asvPeak = [math]::Max($asvPeak, [math]::Max($e.asv_required[$i], $e.asv_nominal[$i]))
        $mLo = [math]::Min($e.moment_negative[$i], $e.moment_positive[$i])
        $mHi = [math]::Max($e.moment_negative[$i], $e.moment_positive[$i])
        # moment_capacity_top is reported negative (hogging), moment_capacity_bottom positive.
        if ($mLo -lt $e.moment_capacity_top[$i] -or $mHi -gt $e.moment_capacity_bottom[$i]) { $compression = $true }
    }
    $steelPercent = 100 * $asPeak / $areaGross
    $deflRatioWorst = ($r.spans | ForEach-Object { $_.max_total_deflection / ($_.length * 1000 / $DeflectionSpanRatio) } |
        Measure-Object -Maximum).Maximum
    $crackWorst = ($r.spans | Measure-Object max_bottom_crack_width -Maximum).Maximum

    $shearOk   = $vPeak -le $vMax
    $steelOk   = $steelPercent -le $MaxSteelPercent
    $deflOk    = $deflRatioWorst -le 1
    $crackOk   = $crackWorst -le $MaxCrackWidth
    $compOk    = $AllowCompressionSteel -or -not $compression

    [pscustomobject]@{
        h_mm              = [int]$h
        self_weight_kN    = Format-Prokon $r.total_mass
        M_sag_kNm         = Format-Prokon $r.max_sagging_moment
        M_hog_kNm         = Format-Prokon $r.max_hogging_moment
        V_max_kN          = Format-Prokon $r.max_shear
        v_MPa             = Format-Prokon $vPeak 2
        As_max_mm2        = Format-Prokon $asPeak 0
        steel_pct         = Format-Prokon $steelPercent 2
        links_mm2_per_mm  = Format-Prokon $asvPeak 3
        compression_steel = $compression
        defl_mm           = Format-Prokon $r.max_deflection
        defl_over_limit   = Format-Prokon $deflRatioWorst 2
        crack_mm          = Format-Prokon $crackWorst 3
        shear_ok = $shearOk; steel_ok = $steelOk; deflection_ok = $deflOk; crack_ok = $crackOk
        passes            = $shearOk -and $steelOk -and $deflOk -and $crackOk -and $compOk
    }
}

$rows | Format-Table h_mm, M_sag_kNm, M_hog_kNm, v_MPa, As_max_mm2, steel_pct, compression_steel,
    defl_mm, defl_over_limit, crack_mm, passes -AutoSize

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csv = Join-Path $OutDir 'continuous_beam_depth_sweep.csv'
$rows | Export-Csv $csv
Write-Host "All runs written to $((Resolve-Path $csv).Path)"

$best = $rows | Where-Object passes | Select-Object -First 1
if (-not $best) {
    Write-Warning 'No depth in the range passes every check. Widen the beam or extend -Depths.'
    exit 1
}
Write-Host ''
Write-Host ("ANSWER: h = {0} mm x bw = {1} mm.  Peak steel {2} mm2 ({3}%), links {4} mm2/mm, v = {5} MPa, deflection {6} mm, crack {7} mm." -f
    $best.h_mm, $Width, $best.As_max_mm2, $best.steel_pct, $best.links_mm2_per_mm, $best.v_MPa, $best.defl_mm, $best.crack_mm) -ForegroundColor Green
