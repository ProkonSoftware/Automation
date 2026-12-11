<#
.SYNOPSIS
Runs every demo script in .\scripts, each in its own pwsh process, and reports
which ones passed (exit 0), how long each took, and the ANSWER line it printed.

.EXAMPLE
pwsh -File .\Run-AllDemos.ps1
.EXAMPLE
pwsh -File .\Run-AllDemos.ps1 -Filter 'Pad*'
#>
[CmdletBinding()]
param(
    [string] $Filter = '*.ps1',
    [int] $TimeoutSeconds = 600
)
$ErrorActionPreference = 'Stop'

$results = foreach ($script in Get-ChildItem (Join-Path $PSScriptRoot 'scripts') -Filter $Filter | Sort-Object Name) {
    Write-Host "=== $($script.Name)" -ForegroundColor Cyan
    $log = [System.IO.Path]::GetTempFileName()
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process pwsh -ArgumentList @('-NoProfile', '-File', "`"$($script.FullName)`"") `
         -RedirectStandardOutput $log -NoNewWindow -PassThru
    $finished = $p.WaitForExit($TimeoutSeconds * 1000)
    if (-not $finished) { $p.Kill($true) }
    $sw.Stop()
    $text = Get-Content $log -Raw
    Remove-Item $log
    $answer = ($text -split "`r?`n" | Where-Object { $_ -like 'ANSWER:*' } | Select-Object -Last 1)
    [pscustomobject]@{
        Script  = $script.Name
        Passed  = $finished -and $p.ExitCode -eq 0
        ExitCode = if ($finished) { $p.ExitCode } else { 'timeout' }
        Seconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
        Answer  = $answer
    }
}

$results | Format-Table Script, Passed, ExitCode, Seconds -AutoSize
$results | ForEach-Object { Write-Host ("{0}`n    {1}" -f $_.Script, $_.Answer) }
if ($results | Where-Object { -not $_.Passed }) { exit 1 }
