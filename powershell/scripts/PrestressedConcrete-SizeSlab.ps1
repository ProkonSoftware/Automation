<#
.SYNOPSIS
Prestressed Concrete - find the thinnest post-tensioned one-way slab that works
for a continuous floor, with its cables and the ordinary bars it needs.

.DESCRIPTION
Real problem: a post-tensioned one-way slab runs continuously over several equal
spans between band beams or walls (no columns, so no punching). It carries a
superimposed dead load and a live load. Which slab thickness h is the thinnest
that passes every check, and how much prestress and reinforcement does it need?

PowerShell runs a small design loop around the PROKON prestressed-concrete engine,
analysing a 1 m wide strip through the CLI:

    prokon-automation prestressed_concrete analyse --design_code="BS8110 - 1997" ...

For each thickness:
  1. Prestress. Try balanced_dead_load_pct (the share of dead load the cables
     balance; the engine lays out the cables) from low to high, and keep the first
     one whose concrete stresses are within the permissible values at SLS and at
     transfer.
  2. Ordinary bars. Lay a continuous top mesh and bottom mesh over the whole
     length, and step each one up a ladder of bar sizes and spacings until ULS
     bending passes everywhere, each mesh carries at least the SLS tension-zone
     steel the engine asks for, and the crack width on that face is within
     CrackLimit. (A simplification: on site the top bars would be curtailed
     away from the supports.)
  3. Check long-term deflection against span/DeflectionRatio, crack widths
     against CrackLimit and the web-crushing shear stress.

The verdict rules are those of the engine's contract (ok=true is NOT a pass):
  stresses   sls.svsma <= sls.fcc/1E6,  sls.svsmi >= -sls.fct/1E6,
             transfer.svtma <= transfer.fcct/1E6,  transfer.svtmi >= -transfer.fctt/1E6
  bending    uls.mpu <= uls.mub  and  uls.mnu >= uls.mut
  SLS steel  reinforcement.aet >= rebart  and  -aeb >= rebarb
  shear      BS8110 checks no maximum shear, so this script does: the largest of
             |uls.snu| and uls.spu, over bw x d (d = h - cover - 10 mm), must not
             exceed 0.8 sqrt(fcu) or 5 MPa (BS8110-1 cl 3.4.5.2).
  serviceability  |deflections.ditot| <= span/DeflectionRatio in each span;
             crack_widths.cwt and cwb <= CrackLimit
  model      result ltot and nspan are the beam sent, and cables.pax is not all 0.

The engine can also write the PROKON desktop program's full printed report
(report_path) - a file written OUTSIDE this process, which is why the contract
marks analyse side_effect = outside_this_process. The script writes those reports
into a private temporary folder, copies the chosen design's report to OutDir, and
deletes the temporary folder whatever happens.

Every run is written to a CSV, and the chosen thickness is printed.

.EXAMPLE
pwsh -File .\scripts\PrestressedConcrete-SizeSlab.ps1
.EXAMPLE
pwsh -File .\scripts\PrestressedConcrete-SizeSlab.ps1 -Span 8 -LiveLoad 5 -Spans 4
.EXAMPLE
pwsh -File .\scripts\PrestressedConcrete-SizeSlab.ps1 -Span 9.5 -LiveLoad 5 -Spans 4 -BalancePcts 100,120,140,160,180,200
#>
[CmdletBinding()]
param(
    [double] $Span = 8.4,                 # m, each span
    [ValidateRange(1, 20)] [int] $Spans = 3,
    [double] $SuperimposedDead = 1.5,     # kN/m2 (finishes, services, partitions)
    [double] $LiveLoad = 3.0,             # kN/m2 (office floor)
    [string[]] $Thicknesses = (180..300 | Where-Object { $_ % 20 -eq 0 }),   # mm, tried in order
    [string[]] $BalancePcts = (60..150 | Where-Object { $_ % 10 -eq 0 }),    # % of dead load balanced
    [double] $Fcu = 40, [double] $Fci = 25,   # MPa, cube strength at 28 days / at stressing
    [double] $Fy = 450, [double] $Fyv = 450,  # MPa
    [double] $Cover = 25,                 # mm, top and bottom
    [double] $DeflectionRatio = 250,      # total long-term deflection limit = span / this
    [double] $CrackLimit = 0.2,           # mm
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# List parameters arrive as text (see ConvertTo-ProkonNumberList in Prokon.psm1).
# The [double[]] cast re-types the variable; without it the numbers turn back into text.
[double[]] $Thicknesses = @(ConvertTo-ProkonNumberList $Thicknesses)
[double[]] $BalancePcts = @(ConvertTo-ProkonNumberList $BalancePcts)

$DesignCode = 'BS8110 - 1997'
$StripWidth = 1000   # mm: a 1 m strip, so kN/m2 loads become kN/m
$code = 'BS8110 - 1997 (load factors 1.4 dead, 1.6 live)'

# Mesh ladder, lightest first: bar text and steel area per metre width.
$meshes = @(
    @{ bars = 'Y10@250'; area = 314 },  @{ bars = 'Y10@200'; area = 393 },
    @{ bars = 'Y12@200'; area = 565 },  @{ bars = 'Y12@150'; area = 754 },
    @{ bars = 'Y16@200'; area = 1005 }, @{ bars = 'Y16@150'; area = 1340 },
    @{ bars = 'Y16@100'; area = 2011 }, @{ bars = 'Y20@100'; area = 3142 }
)

# The model, built once in PowerShell.
$spanNos  = 1..$Spans
$tendons  = @(@{ no = 1; bond = 'Unbonded'; strength = 184; max_stress_pct = 80; dia = 16
                                  area = 100; k = 0.0017; u = 0.06; pullin = 6; relax = 2.5; est = 195E6
                                  min_harp_radius = 2.5 })  # 12.7 mm monostrand
$segments = @($spanNos | ForEach-Object { @{ span = $_; length = $Span; sec_left = 'S' } })
$loadRows = @(foreach ($s in $spanNos) { $row = @{ span = $s; wl = $SuperimposedDead }; if ($s -eq 1) { $row.case = 'D' }; $row }) +
            @(foreach ($s in $spanNos) { $row = @{ span = $s; wl = $LiveLoad };         if ($s -eq 1) { $row.case = 'L' }; $row })
$loads    = $loadRows

$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("prokon-pt-" + [guid]::NewGuid())
New-Item -ItemType Directory $tempDir | Out-Null

function Invoke-Slab([double] $h, [double] $balancePct, $top, $bottom, [string] $reportPath) {
    $inputs = @{
        design_code = $DesignCode
        fcu = $Fcu; fci = $Fci; fy = $Fy; fyv = $Fyv
        ec = 31E6; est = 200E6; density = 24          # kN/m2, kN/m2, kN/m3
        top_cover = $Cover; bottom_cover = $Cover
        uls_dead_factor = 1.4; uls_live_factor = 1.6 # the engine's defaults are 1.4 / 1.7
        balanced_dead_load_pct = $balancePct
        tendon_properties = $tendons
        sections = @(@{ name = 'S'; bw = $StripWidth; d = $h })   # a one-element list stays a list
        span_segments = $segments
        loads = $loads
    }
    if ($top) {
        # One row per face, starting in span 1 and running the whole beam, so the
        # bars are continuous over the supports. (Bars stopped at each support are
        # not anchored there: the engine gives them 0 mm2 at the support itself.)
        $inputs.additional_rebar = @(
            @{ span = 1; pos = 'T'; bars = $top.bars;    x = 0; length = $Spans * $Span }
            @{ span = 1; pos = 'B'; bars = $bottom.bars; x = 0; length = $Spans * $Span })
    }
    if ($reportPath) { $inputs.report_path = $reportPath }
    $r = (Invoke-Prokon prestressed_concrete analyse $inputs).result

    # CHECK THE MODEL, as the contract asks after every call.
    if ($r.nspan -ne $Spans -or [math]::Abs($r.ltot - $Spans * $Span) -gt 0.001) {
        throw "Engine built a different beam: nspan=$($r.nspan), ltot=$($r.ltot)."
    }
    if (-not ($r.cables.pax | Where-Object { $_ -ne 0 })) { throw "No cable force (h=$h, balance=$balancePct%)." }
    return $r
}

function Test-Stresses($r) {
    $n = $r.positions.Count
    foreach ($i in 0..($n - 1)) {
        if ($r.sls.svsma[$i] -gt $r.sls.fcc / 1E6)            { return $false }
        if ($r.sls.svsmi[$i] -lt -$r.sls.fct / 1E6)           { return $false }
        if ($r.transfer.svtma[$i] -gt $r.transfer.fcct / 1E6) { return $false }
        if ($r.transfer.svtmi[$i] -lt -$r.transfer.fctt / 1E6){ return $false }
    }
    return $true
}

function Get-Max($list) { ($list | Measure-Object -Maximum).Maximum }

$vMax = [math]::Min(0.8 * [math]::Sqrt($Fcu), 5)   # MPa, BS8110 web crushing
Write-Host ("{0} x {1} m spans, SDL {2} kPa, LL {3} kPa, fcu {4} MPa, {5}" -f $Spans, $Span, $SuperimposedDead, $LiveLoad, $Fcu, $code)

try {
    $rows = foreach ($h in $Thicknesses) {
        Write-Host "  h = $h mm ..."
        $row = [ordered]@{ h_mm = [int]$h; span_depth = [math]::Round($Span * 1000 / $h, 1)
                           balance_pct = $null; cables = '-'; top_mesh = '-'; bottom_mesh = '-' }

        # 1. Prestress: the lowest balance that keeps the concrete stresses permissible.
        $r = $null
        foreach ($bal in $BalancePcts) {
            $try = Invoke-Slab $h $bal $null $null $null
            if (Test-Stresses $try) { $r = $try; $row.balance_pct = $bal; break }
        }
        if (-not $r) {
            $row.verdict = 'stresses fail'
            [pscustomobject]$row; continue
        }

        # 2. Ordinary bars: step each mesh up until bending, SLS steel and that
        #    face's crack width pass.
        $ti = 0; $bi = 0
        while ($ti -lt $meshes.Count - 1 -and $meshes[$ti].area -lt (Get-Max $r.reinforcement.rebart)) { $ti++ }
        while ($bi -lt $meshes.Count - 1 -and $meshes[$bi].area -lt (Get-Max $r.reinforcement.rebarb)) { $bi++ }
        $report = Join-Path $tempDir "h$h.txt"
        while ($true) {
            $r = Invoke-Slab $h $row.balance_pct $meshes[$ti] $meshes[$bi] $report
            $topBend = $false; $botBend = $false
            foreach ($i in 0..($r.positions.Count - 1)) {
                if ($r.uls.mnu[$i] -lt $r.uls.mut[$i] -or $r.reinforcement.aet[$i] -lt $r.reinforcement.rebart[$i]) { $topBend = $true }
                if ($r.uls.mpu[$i] -gt $r.uls.mub[$i] -or -$r.reinforcement.aeb[$i] -lt $r.reinforcement.rebarb[$i]) { $botBend = $true }
            }
            $topFails = $topBend -or (Get-Max $r.crack_widths.cwt) -gt $CrackLimit
            $botFails = $botBend -or (Get-Max $r.crack_widths.cwb) -gt $CrackLimit
            if (-not ($topFails -or $botFails)) { break }
            if (($topFails -and $ti -eq $meshes.Count - 1) -or ($botFails -and $bi -eq $meshes.Count - 1)) { break }
            if ($topFails) { $ti++ }
            if ($botFails) { $bi++ }
        }
        $bendingOk = -not ($topBend -or $botBend)

        # 3. Serviceability and shear on the final analysis.
        $deflRatio = 0.0     # worst |ditot| / allowed, over all spans
        foreach ($i in 0..($r.positions.Count - 1)) {
            $deflRatio = [math]::Max($deflRatio, [math]::Abs($r.deflections.ditot[$i]) / ($Span * 1000 / $DeflectionRatio))
        }
        $crack = [math]::Max((Get-Max $r.crack_widths.cwt), (Get-Max $r.crack_widths.cwb))
        $vEd   = [math]::Max((Get-Max ($r.uls.snu | ForEach-Object { [math]::Abs($_) })), (Get-Max $r.uls.spu))
        $v     = $vEd * 1000 / ($StripWidth * ($h - $Cover - 10))

        $row.cables       = ($r.cables.sets | ForEach-Object { $_.n } | Measure-Object -Sum).Sum
        $row.top_mesh     = $meshes[$ti].bars
        $row.bottom_mesh  = $meshes[$bi].bars
        $row.min_sls_MPa  = Format-Prokon ($r.sls.svsmi | Measure-Object -Minimum).Minimum 2
        $row.fct_MPa      = Format-Prokon (-$r.sls.fct / 1E6) 2
        $row.defl_mm      = Format-Prokon ($deflRatio * $Span * 1000 / $DeflectionRatio) 1
        $row.defl_lim_mm  = Format-Prokon ($Span * 1000 / $DeflectionRatio) 1
        $row.crack_mm     = Format-Prokon $crack 3
        $row.v_MPa        = Format-Prokon $v 2
        $row.cable_kg     = Format-Prokon $r.quantities.cable_mass 0
        $row.rebar_kg     = Format-Prokon $r.quantities.main_rebar_mass 0
        $row.bending_ok   = $bendingOk
        $row.defl_ok      = $deflRatio -le 1
        $row.crack_ok     = $crack -le $CrackLimit
        $row.shear_ok     = $v -le $vMax
        $row.all_ok       = $bendingOk -and $row.defl_ok -and $row.crack_ok -and $row.shear_ok
        $row.verdict      = if ($row.all_ok) { 'PASS' } else {
            (@('bending', 'deflection', 'cracks', 'shear')[@(-not $bendingOk, -not $row.defl_ok, -not $row.crack_ok, -not $row.shear_ok).IndexOf($true)]) + ' fails' }
        $row.report       = $report
        [pscustomobject]$row
    }

    $rows | Format-Table h_mm, span_depth, balance_pct, cables, top_mesh, bottom_mesh, defl_mm, defl_lim_mm, crack_mm, v_MPa, cable_kg, verdict -AutoSize

    New-Item -ItemType Directory -Force $OutDir | Out-Null
    $csv = Join-Path $OutDir 'prestressed_concrete_slab_sweep.csv'
    $rows | Select-Object * -ExcludeProperty report | Export-Csv $csv
    Write-Host "All runs written to $((Resolve-Path $csv).Path)"

    $best = $rows | Where-Object { $_.verdict -eq 'PASS' } | Select-Object -First 1
    if (-not $best) {
        Write-Warning 'No thickness in the range passes. Extend -Thicknesses or -BalancePcts.'
        exit 1
    }
    # The engine writes the report without saying whether it could: check it exists.
    if (-not (Test-Path $best.report)) { throw "The engine did not write its report to $($best.report)." }
    $reportOut = Join-Path $OutDir 'prestressed_concrete_slab_report.txt'
    Copy-Item $best.report $reportOut -Force
    Write-Host "PROKON report for the chosen slab: $((Resolve-Path $reportOut).Path)"

    Write-Host ''
    Write-Host ("ANSWER: h = {0} mm (span/depth {1}), {2} monostrands per metre balancing {3}% of dead load; top mesh {4}, bottom mesh {5}; deflection {6} mm <= {7} mm." -f
        $best.h_mm, $best.span_depth, $best.cables, $best.balance_pct, $best.top_mesh, $best.bottom_mesh, $best.defl_mm, $best.defl_lim_mm) -ForegroundColor Green
}
finally {
    Remove-Item -Recurse -Force $tempDir -ErrorAction SilentlyContinue
}
