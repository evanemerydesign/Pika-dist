@echo off
REM ============================================================================
REM  Pika installer / updater — double-click to install Pika into Rhino 9 and/or
REM  Rhino 8 (every one this PC has), or to update to the newest build. Downloads
REM  the latest release from the public Pika-dist repo (no GitHub login needed)
REM  and installs it via Rhino's Yak. Run this same file again anytime to update.
REM
REM  The PowerShell half is below the marker line; this half only hands it over.
REM  SOURCE: build/install-update-pika.bat. build/publish.ps1 copies it to Pika-dist.
REM ============================================================================
setlocal

echo(
echo  ==================================================
echo(
echo     #####  #####  #   #   ###
echo     #   #    #    #  #   #   #
echo     #####    #    ###    #####
echo     #        #    #  #   #   #
echo     #      #####  #   #  #   #
echo(
echo      /\_/\
echo     ( o.o )
echo      ) ^^ (   Pika!
echo(
echo             P U B L I C   R E L E A S E
echo  ==================================================
echo(

set "PIKA_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText($env:PIKA_SELF); Invoke-Expression $s.Substring($s.LastIndexOf('#::PIKA' + '-PS::'))"
exit /b %ERRORLEVEL%

#::PIKA-PS::
$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'   # PS 5.1 downloads crawl while drawing a progress bar
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

function Stop-Install([string]$why) {
  Write-Host ''
  Write-Host "ERROR: $why" -ForegroundColor Red
  Read-Host 'Press Enter to close' | Out-Null
  exit 1
}
function ConvertTo-Version([string]$s) { try { [version]($s -replace '^v', '') } catch { [version]'0.0.0' } }

# Every Rhino that can run Pika, newest first. The registry knows a custom install folder;
# the default folder is the fallback.
function Find-Rhino {
  foreach ($major in 9, 8) {
    $dirs = @()
    try { $dirs += (Get-ItemProperty "HKLM:\SOFTWARE\McNeel\Rhinoceros\$major.0\Install" -ErrorAction Stop).Path } catch {}
    $dirs += "$env:ProgramFiles\Rhino $major\System"
    foreach ($d in $dirs) {
      if ($d -and (Test-Path (Join-Path $d 'Yak.exe'))) {
        [pscustomobject]@{
          Name = "Rhino $major"
          Yak  = Join-Path $d 'Yak.exe'
          Pkg  = Join-Path $env:APPDATA "McNeel\Rhinoceros\packages\$major.0\pika"
        }
        break
      }
    }
  }
}

# The version Rhino will load: Yak names it in manifest.txt beside the version folders.
function Get-Installed($r) {
  $m = Join-Path $r.Pkg 'manifest.txt'
  if (Test-Path $m) { return (Get-Content $m -Raw).Trim() }
  return ''
}

try {
  $rhinos = @(Find-Rhino)
  if (-not $rhinos) { Stop-Install 'Rhino 8 or Rhino 9 was not found on this PC. Install Rhino first, then run this again.' }

  Write-Host 'Checking for the latest Pika build...'
  try { $rel = Invoke-RestMethod 'https://api.github.com/repos/evanemerydesign/Pika-dist/releases/latest' -Headers @{ 'User-Agent' = 'pika-updater' } }
  catch { Stop-Install "could not reach GitHub: $($_.Exception.Message)" }
  $assets = @($rel.assets | Where-Object { $_.name -like '*.yak' })
  if (-not $assets) { Stop-Install 'the latest release has no Pika package in it.' }
  $version = $rel.tag_name -replace '^v', ''

  Write-Host ''
  foreach ($r in $rhinos) {
    $have = Get-Installed $r
    Write-Host ("{0} : {1}" -f $r.Name, $(if ($have) { "Pika $have installed" } else { 'Pika not installed' })) -ForegroundColor Cyan
  }
  Write-Host "Latest  : Pika $version" -ForegroundColor Cyan
  Write-Host ''

  # The release notes' TL;DR, bug fixes in their own list.
  if ($rel.body) {
    $bug = @([char]::ConvertFromUtf32(0x1F41B), [char]::ConvertFromUtf32(0x1F41E))
    $news = @(); $fixes = @(); $on = $false
    foreach ($ln in ($rel.body -split '\r?\n')) {
      if (-not $on) { if ($ln -match 'TL;DR') { $on = $true }; continue }
      if ($ln -match '^---') { break }
      if (-not $ln.Trim()) { continue }
      if ($ln.Contains($bug[0]) -or $ln.Contains($bug[1])) { $fixes += $ln } else { $news += $ln }
    }
    if ($news)  { Write-Host 'That New New' -ForegroundColor Green; $news | ForEach-Object { Write-Host $_ }; Write-Host '' }
    if ($fixes) { Write-Host 'Broke Shit We Fixed' -ForegroundColor Red; $fixes | ForEach-Object { Write-Host $_ }; Write-Host '' }
  }

  # A running Rhino locks Pika's files.
  while (Get-Process -Name Rhino -ErrorAction SilentlyContinue) {
    Write-Host 'Rhino is open. Save your work and close it.' -ForegroundColor Yellow
    $a = Read-Host 'Press Enter when Rhino is closed (or type Q to quit)'
    if ($a -match '^\s*q') { exit 1 }
  }

  $tmp = Join-Path $env:TEMP 'pika-update'
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
  New-Item -ItemType Directory -Force $tmp | Out-Null
  Write-Host "Downloading Pika $version..."
  # Each Rhino gets its own package, in its own folder so Yak can't pick the other one. A release
  # from before the split has one package that runs in both.
  foreach ($r in $rhinos) {
    $major = $r.Name -replace '\D', ''
    $asset = $assets | Where-Object { $_.name -like "*-rh$($major)_*" } | Select-Object -First 1
    if (-not $asset) { $asset = $assets[0] }
    $dir = Join-Path $tmp "rh$major"
    New-Item -ItemType Directory -Force $dir | Out-Null
    try { Invoke-WebRequest $asset.browser_download_url -OutFile (Join-Path $dir $asset.name) -UseBasicParsing }
    catch { Stop-Install "the download failed: $($_.Exception.Message)" }
  }

  $ok = @(); $bad = @()
  foreach ($r in $rhinos) {
    Write-Host ''
    Write-Host "Installing into $($r.Name)..." -ForegroundColor Cyan
    try {
      # A local test build (9.9.9) outranks every public one, so it has to go first.
      $have = Get-Installed $r
      if ($have -and (ConvertTo-Version $have) -gt (ConvertTo-Version $version)) {
        Write-Host "Removing the newer test build $have first."
        & $r.Yak uninstall pika
      }
      & $r.Yak install --source (Join-Path $tmp "rh$($r.Name -replace '\D', '')") pika
      $code = $LASTEXITCODE
      # Trust the files, not the exit code alone.
      $there = (Get-Installed $r) -eq $version -and (Get-ChildItem (Join-Path $r.Pkg $version) -Filter Pika.rhp -Recurse -ErrorAction SilentlyContinue)
      if ($code -eq 0 -and $there) { $ok += $r.Name } else { $bad += $r.Name }
    } catch {
      Write-Host $_.Exception.Message -ForegroundColor Red
      $bad += $r.Name
    }
  }
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue

  Write-Host ''
  if ($ok)  { Write-Host "Done. Pika $version is in $($ok -join ' and '). Open Rhino and type:  Pika" -ForegroundColor Green }
  if ($bad) { Stop-Install "Pika did not install into $($bad -join ' or '). Close Rhino and run this again. If it still fails, send us a picture of this window." }
  Read-Host 'Press Enter to close' | Out-Null
  exit 0
} catch { Stop-Install $_.Exception.Message }
