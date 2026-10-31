# Build Pullclip for Windows. Run in PowerShell from the project folder:
#   powershell -ExecutionPolicy Bypass -File scripts\build_windows.ps1          # -> dist\Pullclip-<version>.msi
#   powershell -ExecutionPolicy Bypass -File scripts\build_windows.ps1 -Zip     # -> portable .zip instead
#
# ffmpeg.exe is cross-compiled on Linux. Either let this script do it through WSL
# (needs: sudo apt install build-essential mingw-w64 nasm curl xz-utils), or copy a
# ffmpeg.exe built by CI / scripts/build_ffmpeg.sh windows into src\pullclip\bin\.
param([switch]$Zip)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

if (-not (Test-Path .buildenv\Scripts\briefcase.exe)) {
    Write-Host 'Setting up build tools in .buildenv...'
    # The app bundles whichever Python builds it, so prefer `python` on PATH (CI pins 3.12 there)
    # over the `py` launcher, which picks the newest installed version.
    if (Get-Command python -ErrorAction SilentlyContinue) { python -m venv .buildenv }
    else { py -3 -m venv .buildenv }
    .buildenv\Scripts\python -m pip install -q --disable-pip-version-check briefcase
}
$briefcase = '.buildenv\Scripts\briefcase.exe'

if (-not (Test-Path src\pullclip\bin\ffmpeg.exe)) {
    if (Get-Command wsl -ErrorAction SilentlyContinue) {
        Write-Host 'Building ffmpeg.exe in WSL...'
        wsl sh scripts/build_ffmpeg.sh windows
        if ($LASTEXITCODE -ne 0) { throw 'ffmpeg build failed (see above).' }
    } else {
        throw 'src\pullclip\bin\ffmpeg.exe is missing. Install WSL, or copy a ffmpeg.exe there (see README).'
    }
}

& $briefcase build windows --update --update-requirements --no-input
if ($LASTEXITCODE -ne 0) { throw 'briefcase build failed' }
$format = if ($Zip) { 'zip' } else { 'msi' }
& $briefcase package windows -p $format --adhoc-sign --no-input
if ($LASTEXITCODE -ne 0) { throw 'briefcase package failed' }
Get-ChildItem dist
