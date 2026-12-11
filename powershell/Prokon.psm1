#Requires -Version 7.0
# Prokon.psm1 - a thin PowerShell wrapper around the PROKON automation CLI.
#
# The CLI is one program for every engine:
#     prokon-automation <module> <command> --<input>=<value> ...
# It writes exactly one JSON envelope to standard output and sets an exit code:
#     0 ok, 2 invalid_input, 3 no_solution, 4 environment, 5 licence, 6 timeout,
#     1 internal, 130 cancelled.
# Help and diagnostics go to standard error, so stdout is always parseable JSON.
#
# Everything in this module is convenience. The scripts beside it can be read as
# "build an argument list, run the exe, parse the JSON" - that is all there is.

Set-StrictMode -Version Latest

$script:Invariant = [System.Globalization.CultureInfo]::InvariantCulture

function Get-ProkonExe {
    <#
    .SYNOPSIS
    Finds prokon-automation.exe: $env:PROKON_AUTOMATION_EXE, then PATH, then the
    default per-user install folder.
    #>
    if ($env:PROKON_AUTOMATION_EXE -and (Test-Path $env:PROKON_AUTOMATION_EXE)) {
        return $env:PROKON_AUTOMATION_EXE
    }
    $onPath = Get-Command prokon-automation.exe -ErrorAction SilentlyContinue
    if ($onPath) { return $onPath.Source }
    $default = Join-Path $env:USERPROFILE '.prokon\automation-host\prokon-automation.exe'
    if (Test-Path $default) { return $default }
    throw "prokon-automation.exe not found. Install the PROKON automation host or set `$env:PROKON_AUTOMATION_EXE."
}

function ConvertTo-ProkonArgument {
    # Turns one PowerShell value into the text the CLI expects for an input:
    # numbers in invariant culture (always a '.' decimal point), booleans as
    # true/false, and arrays/hashtables as compact JSON text.
    param([Parameter(Mandatory)] [AllowNull()] $Value)
    if ($null -eq $Value) { throw 'An input value may not be null; leave the input out instead.' }
    if ($Value -is [bool])   { return $Value.ToString().ToLowerInvariant() }
    if ($Value -is [string]) { return $Value }
    if ($Value -is [System.Collections.IDictionary] -or
        ($Value -is [System.Collections.IEnumerable])) {
        if ($Value -is [System.Collections.IDictionary]) {
            return (ConvertTo-Json -InputObject $Value -Depth 20 -Compress)
        }
        # @() keeps a one-element list a JSON array. Do NOT add -AsArray here:
        # with -InputObject it wraps the list a second time ([[...]]).
        return (ConvertTo-Json -InputObject @($Value) -Depth 20 -Compress)
    }
    if ($Value -is [System.IFormattable]) { return $Value.ToString($null, $script:Invariant) }
    return [string]$Value
}

function Invoke-Prokon {
    <#
    .SYNOPSIS
    Runs one PROKON engine command and returns the parsed JSON envelope.

    .DESCRIPTION
    Builds "--name=value" arguments from -Inputs, runs prokon-automation.exe, and
    parses the single JSON envelope it writes to stdout. Throws when the envelope
    says ok=false (unless -NoThrow), with the error code and message.

    NOTE: ok=true means the ENGINE RAN, not that the member passes. Each engine's
    contract (prokon-automation describe <folder>) says which result fields to
    check for a pass/fail verdict - the demo scripts do those checks.

    .EXAMPLE
    $r = Invoke-Prokon beam_section analyse @{ design_code='BS8110 - 1997'; m=200; v=100;
         bw=300; h=500; dc_t=40; dc_b=40; dc_s=40; fcu=30; fy=450; fyv=450 }
    $r.result.ast
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)] [string] $Module,
        [Parameter(Mandatory, Position = 1)] [string] $Command,
        [Parameter(Position = 2)] [System.Collections.IDictionary] $Inputs = @{},
        [switch] $NoThrow
    )

    $exe = Get-ProkonExe
    $argList = [System.Collections.Generic.List[string]]::new()
    $argList.Add($Module)
    $argList.Add($Command)
    foreach ($key in $Inputs.Keys) {
        $argList.Add("--$key=$(ConvertTo-ProkonArgument $Inputs[$key])")
    }

    Write-Verbose ("prokon-automation " + (($argList | ForEach-Object {
        if ($_ -match '[\s"]') { "'$_'" } else { $_ } }) -join ' '))

    # Run the exe through ProcessStartInfo.ArgumentList so every argument reaches
    # it exactly as written - JSON text with embedded double quotes included.
    $psi = [System.Diagnostics.ProcessStartInfo]::new($exe)
    foreach ($a in $argList) { $psi.ArgumentList.Add($a) }
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.UseShellExecute        = $false
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8

    $proc = [System.Diagnostics.Process]::Start($psi)
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $stdout = $proc.StandardOutput.ReadToEnd()
    $proc.WaitForExit()
    $stderr = $stderrTask.Result
    $exitCode = $proc.ExitCode

    if ([string]::IsNullOrWhiteSpace($stdout)) {
        throw "prokon-automation $Module $Command wrote no envelope (exit $exitCode). stderr: $stderr"
    }
    $envelope = $stdout | ConvertFrom-Json -Depth 100
    Add-Member -InputObject $envelope -NotePropertyName exit_code -NotePropertyValue $exitCode -Force

    if (-not $envelope.ok -and -not $NoThrow) {
        $err = $envelope.error
        $hints = if ($err.PSObject.Properties['hints'] -and $err.hints) {
            [System.Environment]::NewLine + (($err.hints | ForEach-Object { "  - $_" }) -join [System.Environment]::NewLine)
        } else { '' }
        throw ("prokon-automation {0} {1} failed (exit {2}): [{3}/{4}] {5}{6}" -f
            $Module, $Command, $exitCode, $err.category, $err.code, $err.message, $hints)
    }
    return $envelope
}

function ConvertTo-ProkonNumberList {
    <#
    .SYNOPSIS
    Turns a list parameter into numbers, however the script was called.

    .DESCRIPTION
    Called as  pwsh -File script.ps1 -Depths 550,600  the list reaches the script
    as ONE string "550,600" - and a [double[]] parameter silently reads that as
    the single number 550600. So list parameters are declared [string[]] and
    passed through this function, which splits on commas and parses each item
    with a '.' decimal point. It works the same from a PowerShell prompt, where
    the list arrives as separate items.
    #>
    param([Parameter(Mandatory)] [AllowEmptyCollection()] [string[]] $List)
    foreach ($item in ($List -split ',')) {
        $t = $item.Trim()
        if ($t -eq '') { continue }
        [double]::Parse($t, [System.Globalization.NumberStyles]::Float, $script:Invariant)
    }
}

function Format-Prokon {
    # Rounds a number for display; passes null through as '-'.
    param([AllowNull()] $Value, [int] $Digits = 1)
    if ($null -eq $Value) { return '-' }
    return [math]::Round([double]$Value, $Digits)
}

Export-ModuleMember -Function Get-ProkonExe, ConvertTo-ProkonArgument, Invoke-Prokon, ConvertTo-ProkonNumberList, Format-Prokon
