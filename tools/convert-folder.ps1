# convert-folder.ps1
#
# Run every DWG in a folder through accoreconsole:
#   audit -> rename non-ASCII layers -> save the DWG -> export a 2018 DXF.
#
# Example:
#   .\convert-folder.ps1 -InputFolder "C:\Expo\Input"
#   .\convert-folder.ps1 -InputFolder "C:\Expo\Input" -Recurse
#
# The DWG is saved in place (QSAVE). Edit RX_HEADLESS.lsp if you want SAVEAS.

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $InputFolder,

    [string] $AccoreConsole = "C:\Program Files\Autodesk\AutoCAD 2023\accoreconsole.exe",

    [string] $ScriptPath,

    [switch] $Recurse
)

$ErrorActionPreference = "Stop"

if (-not $ScriptPath) {
    $ScriptPath = Join-Path (Split-Path -Parent $PSCommandPath) "rx_convert_one.scr"
}

if (-not (Test-Path -LiteralPath $InputFolder -PathType Container)) {
    throw "Input folder not found: $InputFolder"
}
if (-not (Test-Path -LiteralPath $AccoreConsole -PathType Leaf)) {
    throw "accoreconsole not found: $AccoreConsole"
}
if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) {
    throw "Script not found: $ScriptPath"
}

$files = Get-ChildItem -LiteralPath $InputFolder -Filter *.dwg -File -Recurse:$Recurse |
    Sort-Object FullName

if (-not $files) {
    Write-Warning "No .dwg files found in $InputFolder"
    return
}

$failed = @()

foreach ($file in $files) {
    Write-Host "== $($file.FullName)"

    & $AccoreConsole /i $file.FullName /s $ScriptPath

    $dxfPath = [IO.Path]::ChangeExtension($file.FullName, ".dxf")
    $dxfWritten = Test-Path -LiteralPath $dxfPath

    if ($LASTEXITCODE -ne 0) {
        Write-Warning "accoreconsole exited $LASTEXITCODE for $($file.Name)"
        $failed += $file.FullName
    }
    elseif (-not $dxfWritten) {
        Write-Warning "No DXF written for $($file.Name)"
        $failed += $file.FullName
    }
}

if ($failed) {
    Write-Host ""
    Write-Host "$($failed.Count) file(s) need attention:"
    foreach ($item in $failed) {
        Write-Host "  $item"
    }
    exit 1
}

Write-Host ""
Write-Host "Converted $($files.Count) drawing(s)."
