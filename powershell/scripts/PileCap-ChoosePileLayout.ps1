<#
.SYNOPSIS
Pile Cap (C16) - for a heavy column, choose the pile layout (pile size and
number of piles) and the cap thickness, and the tie steel the cap needs.

.DESCRIPTION
Real problem: a heavily loaded column (too heavy for a pad footing on this
site) sits on bored piles. The piling contractor offers a few pile diameters,
each with a safe working load (SWL). For each diameter, what is the fewest
piles (2 to 5) and the thinnest cap that
  * keep the worst SLS pile force (including the cap's own weight) within SWL,
  * pass every strut, the column node and every pile node (strut-and-tie),
  * leave enough overhang and depth to anchor the tie bars,
  * are stable (a 2-pile cap cannot take load across its line),
and which layout is best (fewest piles, then the smallest pile)?

PowerShell does the search, calling the PROKON pile-cap engine through the CLI:

    prokon-automation pile_cap analyse --design_code="SABS 0100 - 2000" --no_of_piles=4 --cap_thickness=... --load_cases=[...]

Pile spacing is SpacingFactor x pile diameter. The cap thickness starts at the
engine's minimum (half the spacing) and goes up in 100 mm steps, but only while
the cap fails on something a deeper cap can cure (strut strength while it is
still improving, tie overhang, anchorage depth). Any other failure moves on to
more piles.

Verdicts follow the engine's contract exactly: the result has no pass/fail
field. For 3-pile caps the contract says tie 5 is unreliable as reported, so the
script also analyses the mirrored cap and uses its tie 4 as tie 5.

The engine does not check one-way or punching shear in the cap, or the cap's
own weight: the weight (bounding box of the cap x thickness x unit weight) is
added to each pile's SLS force here, shared equally between the piles.

.EXAMPLE
pwsh -File .\scripts\PileCap-ChoosePileLayout.ps1
.EXAMPLE
# Lists work from a PowerShell prompt or from pwsh -File:
.\scripts\PileCap-ChoosePileLayout.ps1 -DeadLoad 3200 -ImposedLoad 1500 -PileOptions '0.6:1200','0.9:2600'
#>
[CmdletBinding()]
param(
    [double] $DeadLoad = 2500,           # kN, unfactored column dead load G
    [double] $ImposedLoad = 1200,        # kN, unfactored column imposed load Q
    [double] $MomentX = 150,             # kNm, unfactored column moment loading the +X piles (with Q)
    [double] $DeadLoadFactor = 1.2,      # ULS factors (SANS 10160: 1.2G + 1.6Q)
    [double] $ImposedLoadFactor = 1.6,
    [double] $ColumnSize = 0.7,          # m, square column
    [string[]] $PileOptions = ('0.45:750', '0.6:1200', '0.75:1800'),  # 'diameter m:SWL kN'
    [double] $SpacingFactor = 3,         # pile spacing = 3 x diameter
    [double] $CapOverhang = 0.25,        # m, pile face to cap edge
    [double] $PileTolerance = 0.05,      # m, the desktop program's default
    [double] $BottomRebarDepth = 0.1,    # m, underside of cap to centre of the tie bars
    [string] $DesignCode = 'SABS 0100 - 2000',
    [double] $Fc = 40, [double] $Fy = 450,   # MPa (fc = cube strength under SABS 0100)
    [double] $ConcreteWeight = 24,       # kN/m3
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# Under pwsh -File a list arrives as one comma-joined string; split it.
$PileOptions = @($PileOptions -split ',' | ForEach-Object Trim | Where-Object { $_ })

# One SLS combination (factors 1) for the pile working loads, one ULS combination
# for the strut-and-tie design. Consecutive rows with one name are summed.
# Sign = -1 gives the cap mirrored about the Y axis (hx and mx negated).
function New-LoadRows([int] $Sign) {
    @(
        @{ name = 'SLS'; load_factor = 1; p = $DeadLoad }
        @{ name = 'SLS'; load_factor = 1; p = $ImposedLoad; mx = $Sign * $MomentX }
        @{ name = 'ULS'; load_factor = $DeadLoadFactor; p = $DeadLoad }
        @{ name = 'ULS'; load_factor = $ImposedLoadFactor; p = $ImposedLoad; mx = $Sign * $MomentX }
    )
}

function Invoke-PileCap([int] $Piles, [double] $Dia, [double] $Thickness, [int] $Sign) {
    Invoke-Prokon pile_cap analyse -NoThrow @{
        design_code = $DesignCode
        column_dim_x = $ColumnSize; column_dim_y = $ColumnSize
        no_of_piles = $Piles; pile_dia = $Dia; pile_spacing = $SpacingFactor * $Dia
        pile_tolerance = $PileTolerance
        cap_thickness = $Thickness; cap_overhang = $CapOverhang
        bottom_rebar_depth = $BottomRebarDepth
        fc = $Fc; fy = $Fy
        load_cases = (New-LoadRows $Sign)
    }
}

# An sf of null, or 0 beside a zero force, is "not checked" - not a failure.
function Test-NodeFails($node, [string] $force) {
    foreach ($k in $node.load_cases) {
        if ($null -eq $k.sf) { continue }
        if ($k.sf -eq 0 -and $k.$force -eq 0) { continue }
        if ($k.sf -lt 1) { return $true }
    }
    return $false
}

$rows = [System.Collections.Generic.List[object]]::new()
$candidates = foreach ($option in $PileOptions) {
    $dia, $swl = $option.Split(':') | ForEach-Object { [double]::Parse($_, [cultureinfo]::InvariantCulture) }
    $s = $SpacingFactor * $dia
    $found = $null
    foreach ($n in 2..5) {
        $tStart = [math]::Ceiling(0.5 * $s * 10) / 10          # engine minimum: 0.5 x spacing
        $prevStrutSf = $null
        for ($t = $tStart; $t -le 2 * $s + 1e-9; $t = [math]::Round($t + 0.1, 2)) {
            $envelope = Invoke-PileCap $n $dia $t 1
            if (-not $envelope.ok) {
                # e.g. ENGINE_REFUSED "Pile uplift detected" - this layout cannot work.
                $rows.Add([pscustomobject]@{ pile_dia_m = $dia; piles = $n; cap_t_m = $t
                    refused = "$($envelope.error.code): $($envelope.error.message)"; pass = $false })
                break
            }
            $r = $envelope.result
            $sls = [array]::IndexOf(@($r.combined_load_cases.name), 'SLS')

            # Verdicts, exactly as the contract lists them.
            $strutFails = @($r.strut_results | ForEach-Object { $_.load_cases } |
                Where-Object { $_.cf -gt 0 -and $_.cr -lt $_.cf }).Count -gt 0
            $columnNodeFails = Test-NodeFails $r.column_node 'pf'
            $pileNodeFails = @($r.pile_nodes | Where-Object { Test-NodeFails $_ 'pf' }).Count -gt 0
            $overhangReq = $r.overhang_min_required
            $depthReq = $r.depth_min_required

            # 3 piles: tie 5 as reported is unreliable - mirror the cap, take its tie 4.
            $tieAs = $null
            if ($n -eq 3) {
                $m = Invoke-PileCap $n $dia $t -1
                if (-not $m.ok) { throw "Mirrored 3-pile run refused: $($m.error.message)" }
                $m = $m.result
                $tie5 = ($m.tie_results | Where-Object element_index -eq 4).load_cases
                $tie34 = ($r.tie_results | Where-Object { $_.element_index -in 3, 4 }).load_cases
                $tieAs = (@($tie34) + @($tie5) | Measure-Object as_required -Maximum).Maximum
                $overhangReq = [math]::Max($overhangReq, $m.overhang_min_required)
                if ($null -ne $m.depth_min_required) {
                    $depthReq = if ($null -eq $depthReq) { $m.depth_min_required } else { [math]::Max($depthReq, $m.depth_min_required) }
                }
                $strutFails = $strutFails -or @($m.strut_results | ForEach-Object { $_.load_cases } |
                    Where-Object { $_.cf -gt 0 -and $_.cr -lt $_.cf }).Count -gt 0
            } else {
                $design = $r.tie_results | Where-Object element_index -eq $r.design_tie
                $tieAs = $design.load_cases[$r.tie_design_load_case].as_required
            }
            $overhangFails = $CapOverhang -lt $overhangReq
            $depthFails = ($null -ne $depthReq) -and ($t -lt $depthReq)
            $unstable = -not $r.is_stable

            # Pile working load: SLS pile force + an equal share of the cap's weight.
            $capWeight = $r.cap_dim_x * $r.cap_dim_y * $t * $ConcreteWeight
            $pileSls = ($r.pile_forces | ForEach-Object { $_[$sls].p } | Measure-Object -Maximum).Maximum + $capWeight / $n
            $swlFails = $pileSls -gt $swl

            # Tie steel as the desktop rebar tab lays it out.
            $meshPerM = $r.tie_minim_reinforcement
            $extraPerTie = [math]::Max(0, $tieAs - $meshPerM * $dia)

            $pass = -not ($swlFails -or $strutFails -or $columnNodeFails -or $pileNodeFails -or
                          $overhangFails -or $depthFails -or $unstable)
            $row = [pscustomobject]@{
                pile_dia_m      = $dia
                piles           = $n
                cap_t_m         = $t
                cap_plan_m      = '{0:F2} x {1:F2}' -f $r.cap_dim_x, $r.cap_dim_y
                pile_sls_kN     = Format-Prokon $pileSls 0
                swl_kN          = $swl
                min_strut_sf    = Format-Prokon ((@($r.strut_results | ForEach-Object { $_.load_cases } |
                                      Where-Object cf -gt 0 | ForEach-Object { $_.cr / $_.cf }) | Measure-Object -Minimum).Minimum) 2
                column_node_sf  = Format-Prokon (($r.column_node.load_cases.sf | Measure-Object -Minimum).Minimum) 2
                overhang_req_m  = Format-Prokon $overhangReq 3
                depth_req_m     = if ($null -eq $depthReq) { '-' } else { Format-Prokon $depthReq 3 }
                tie_As_mm2      = Format-Prokon $tieAs 0
                mesh_mm2_per_m  = Format-Prokon $meshPerM 0
                extra_per_tie_mm2 = Format-Prokon $extraPerTie 0
                swl_fails       = $swlFails
                strut_fails     = $strutFails
                node_fails      = $columnNodeFails -or $pileNodeFails
                anchorage_fails = $overhangFails -or $depthFails
                unstable        = $unstable
                refused         = $null
                pass            = $pass
            }
            $rows.Add($row)
            if ($pass) { $found = $row; break }

            # A deeper cap can cure overhang, anchorage depth and strut strength (a steeper
            # strut carries less force - measured under SABS 0100 too, until the strut sf
            # levels off). It cannot cure pile load, nodes or stability.
            $strutSf = [double]$row.min_strut_sf
            $strutStuck = $strutFails -and ($null -ne $prevStrutSf) -and ($strutSf -le $prevStrutSf)
            $prevStrutSf = $strutSf
            if ($swlFails -or $columnNodeFails -or $pileNodeFails -or $unstable -or $strutStuck) { break }
        }
        if ($found) { break }
    }
    if ($found) { $found }
}

Write-Host ("Column {0}x{0} m: G = {1} kN, Q = {2} kN, Mx = {3} kNm; {4}, fc = {5} MPa, overhang {6} m" -f
    $ColumnSize, $DeadLoad, $ImposedLoad, $MomentX, $DesignCode, $Fc, $CapOverhang)
$rows | Format-Table pile_dia_m, piles, cap_t_m, pile_sls_kN, swl_kN, min_strut_sf, column_node_sf, overhang_req_m, depth_req_m, swl_fails, strut_fails, anchorage_fails, unstable, pass -AutoSize

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csv = Join-Path $OutDir 'pile_cap_layout_trials.csv'
$columns = 'pile_dia_m', 'piles', 'cap_t_m', 'cap_plan_m', 'pile_sls_kN', 'swl_kN', 'min_strut_sf', 'column_node_sf',
    'overhang_req_m', 'depth_req_m', 'tie_As_mm2', 'mesh_mm2_per_m', 'extra_per_tie_mm2',
    'swl_fails', 'strut_fails', 'node_fails', 'anchorage_fails', 'unstable', 'refused', 'pass'
$rows | Select-Object $columns | Export-Csv $csv
Write-Host "All runs written to $((Resolve-Path $csv).Path)"
Write-Host 'Not checked by the engine or this script: one-way and punching shear in the cap.'

$best = $candidates | Sort-Object piles, pile_dia_m, cap_t_m | Select-Object -First 1
if (-not $best) {
    Write-Warning 'No pile layout works. Offer bigger piles, a larger column or stronger concrete.'
    exit 1
}
Write-Host ''
Write-Host ("ANSWER: {0} piles of {1} m dia at {2:F2} m centres, cap {3} x {4} m deep (pile {5} of {6} kN SWL). Ties: {7} mm2/m mesh top and bottom both ways, plus {8} mm2 extra along each pile line ({9} mm2 tie)." -f
    $best.piles, $best.pile_dia_m, ($SpacingFactor * $best.pile_dia_m), $best.cap_plan_m, $best.cap_t_m,
    $best.pile_sls_kN, $best.swl_kN, $best.mesh_mm2_per_m, $best.extra_per_tie_mm2, $best.tie_As_mm2) -ForegroundColor Green
