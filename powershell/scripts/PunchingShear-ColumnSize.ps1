<#
.SYNOPSIS
Punching Shear (C23) - find the smallest square column at an internal, an edge
and a corner position of a flat slab that needs no shear reinforcement.

.DESCRIPTION
Real problem: the flat slab sized by RectangularSlab-SizeThickness.ps1 (200 mm
on a 7.5 x 7.5 m grid) sits on square columns. Shear links in a thin slab are
awkward to fix, so the designer would rather size the columns to avoid them.
For each column position, what is the smallest column that
  * passes at the column face (vu <= vcu), and
  * needs no shear reinforcement on any of the five control perimeters (asv = 0),
and, for the sizes that do need it, what links does PROKON suggest?

PowerShell works out each column's ultimate reaction from its tributary area
(internal Lx*Ly, edge Lx*Ly/2 plus the facade, corner Lx*Ly/4 plus the facade)
and the top steel crossing each perimeter, then sweeps the column size, calling
the PROKON punching-shear engine once per position and size through the CLI:

    prokon-automation punching_shear analyse --design_code="BS8110 - 1997" --col_width=... --load_cases=[...]

No moments are given. At an edge or corner the engine applies BS8110's 1.25
factor itself (veff = 1.25 v); at an internal column it does not, so the script
applies BS8110 3.7.6.2's 1.15 to v there (-InternalShearFactor).

Every run is written to a CSV, and the chosen size per position is printed.

.EXAMPLE
pwsh -File .\scripts\PunchingShear-ColumnSize.ps1
.EXAMPLE
pwsh -File .\scripts\PunchingShear-ColumnSize.ps1 -SlabThickness 250 -TopSteelPerMetre 3300
#>
[CmdletBinding()]
param(
    [double] $Lx = 7.5,                 # m, column spacing along x
    [double] $Ly = 7.5,                 # m, column spacing along y
    [double] $SlabThickness = 200,      # mm, from RectangularSlab-SizeThickness.ps1
    [double] $TopSteelPerMetre = 3900,  # mm2/m, top steel over the columns (slab script: 3897 at 200 mm)
    [string[]] $ColumnSizes = (300..700 | Where-Object { $_ % 50 -eq 0 }),  # mm, square, tried in order
    [double] $SuperimposedDead = 1.5,   # kN/m2
    [double] $LiveLoad = 3.0,           # kN/m2
    [double] $FacadeLoad = 8.0,         # kN/m along the slab edge, unfactored dead (cladding)
    [double] $DeadFactor = 1.4, [double] $LiveFactor = 1.6,
    [double] $Density = 24,             # kN/m3
    # BS8110 only: the shear factors below were measured for it. (SABS 0100 - 1992, for one,
    # applies the internal 1.15 itself, so -InternalShearFactor would count it twice.)
    [ValidateSet('BS8110 - 1997')]
    [string] $DesignCode = 'BS8110 - 1997',
    [double] $InternalShearFactor = 1.15,  # BS8110 3.7.6.2 simplification, internal column, no moments
    [double] $Fcu = 35, [double] $Fy = 450, [double] $Fyv = 450,   # MPa
    [double] $Cover = 25,               # mm
    [double] $BarDiameter = 12,         # mm; effective depth = h - cover - one bar (mean of two layers)
    [string] $OutDir = (Join-Path $PSScriptRoot '..\output')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Prokon.psm1') -Force
# List parameters arrive as text (see ConvertTo-ProkonNumberList in Prokon.psm1).
# The [double[]]/[int[]] cast re-types the variable; without it the numbers turn back into text.
[double[]] $ColumnSizes = @(ConvertTo-ProkonNumberList $ColumnSizes)

# Loads, worked out in PowerShell.
$d = $SlabThickness - $Cover - $BarDiameter
$w = $DeadFactor * ($Density * $SlabThickness / 1000 + $SuperimposedDead) + $LiveFactor * $LiveLoad   # kN/m2
$facade = $DeadFactor * $FacadeLoad                                                                     # kN/m
$noEdge = 100000    # the contract's "no free edge nearby"
Write-Host ("h = {0} mm (d = {1} mm), w = {2:N2} kN/m2 ultimate, top steel {3} mm2/m" -f
    $SlabThickness, $d, $w, $TopSteelPerMetre)

# BS8110 / SABS 0100: radial distance of perimeters 1-5 is 1.5, 2.25, 3, 3.75, 4.5 x d.
$radial = 1.5, 2.25, 3, 3.75 | ForEach-Object { $_ * $d }

$rows = foreach ($position in 'internal', 'edge', 'corner') {
    switch ($position) {
        'internal' { $v = $InternalShearFactor * $w * $Lx * $Ly }
        'edge'     { $v = $w * $Lx * $Ly / 2 + $facade * $Ly }
        'corner'   { $v = $w * $Lx * $Ly / 4 + $facade * ($Lx + $Ly) / 2 }
    }
    foreach ($c in $ColumnSizes) {
        # Free edges flush with the column's outer face(s): centre to edge = c / 2.
        $edgeX = if ($position -ne 'internal') { $c / 2 } else { $noEdge }
        $edgeY = if ($position -eq 'corner')   { $c / 2 } else { $noEdge }

        $inputs = @{
            design_code = $DesignCode
            col_width = $c; col_breadth = $c; effective_depth = $d
            nearest_edge_x = $edgeX; nearest_edge_y = $edgeY
            fcu = $Fcu; fy = $Fy; fyv = $Fyv
            load_cases = @(@{ v = [math]::Round($v, 1) })    # one case, no moments
        }
        # Flexural steel crossing each perimeter, in total over its width (contract: FLEXURAL STEEL).
        # Where an edge may cut the perimeter, the narrower width is used (less steel, conservative).
        for ($n = 1; $n -le 4; $n++) {
            $rd = $radial[$n - 1]
            $widthY = [math]::Min($c + 2 * $rd, $c / 2 + $rd + [math]::Abs($edgeY))
            $widthX = [math]::Min($c + 2 * $rd, $c / 2 + $rd + [math]::Abs($edgeX))
            $inputs["asx_$n"] = [math]::Round($TopSteelPerMetre * $widthY / 1000)
            $inputs["asy_$n"] = [math]::Round($TopSteelPerMetre * $widthX / 1000)
        }

        $r = (Invoke-Prokon punching_shear analyse $inputs).result
        $per = $r.perimeters[0]          # the only load case

        # Verdicts as the engine's contract defines them (ok=true is NOT a pass).
        $faceOk      = $r.vu[0] -le $r.vcu                       # 1. column face
        $asvUnknown  = @($per | Where-Object { $null -eq $_.asv }).Count -gt 0
        $linksAt     = @($per | Where-Object { $null -ne $_.asv -and $_.asv -gt 0 } | ForEach-Object perimeter)
        $thicken     = ($per[3].asv -gt 0) -and ($per[4].asv -gt 0)   # 3. perimeters 4 and 5 both
        # Suggested bars (critical case = our only case): first arrangement per perimeter needing steel.
        $links = ($linksAt | ForEach-Object { "P$($_):" + $r.bars[$_ - 1][0].description }) -join ' '

        [pscustomobject]@{
            position     = $position
            column_mm    = [int]$c
            v_kN         = Format-Prokon $v
            veff1_kN     = Format-Prokon $per[0].veff
            vu_MPa       = Format-Prokon $r.vu[0] 2
            vcu_MPa      = Format-Prokon $r.vcu 2
            vc1_MPa      = Format-Prokon $per[0].vc 2
            face_ok      = $faceOk
            links_at     = ($linksAt -join ',')
            links        = $links
            thicken      = $thicken
            vc_warning   = $r.vc_warning                          # 5. justification asked for
            link_free_ok = $faceOk -and (-not $asvUnknown) -and ($linksAt.Count -eq 0) -and (-not $r.vc_warning)
        }
    }
}

$rows | Format-Table position, column_mm, v_kN, veff1_kN, vu_MPa, vcu_MPa, vc1_MPa, face_ok, links_at, links, thicken, link_free_ok -AutoSize

New-Item -ItemType Directory -Force $OutDir | Out-Null
$csv = Join-Path $OutDir 'punching_shear_column_size.csv'
$rows | Export-Csv $csv
Write-Host "All runs written to $((Resolve-Path $csv).Path)"

$best = foreach ($g in $rows | Group-Object position) {
    $g.Group | Where-Object link_free_ok | Select-Object -First 1
}
$missing = @($rows.position | Select-Object -Unique | Where-Object { $_ -notin $best.position })
if ($missing.Count -gt 0) {
    Write-Warning ("No column size in the range avoids shear reinforcement at: {0}. Extend -ColumnSizes or thicken the slab." -f ($missing -join ', '))
    exit 1
}
Write-Host ''
Write-Host ("ANSWER: {0} mm slab, no shear links with square columns of {1}." -f $SlabThickness,
    (($best | ForEach-Object { "$($_.column_mm) mm $($_.position) (V = $($_.v_kN) kN)" }) -join ', ')) -ForegroundColor Green
