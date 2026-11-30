<#
  Packages the Roku app and (optionally) installs it on your Roku.

  First turn on Developer Mode on the Roku:
    Home x3, Up x2, Right, Left, Right, Left, Right  -> enable, set a password, note the IP.

  Examples:
    .\install-to-roku.ps1 -GuideUrl https://YOURNAME.github.io/free-tv-guide/guide.json -RokuIP 192.168.1.50
    .\install-to-roku.ps1 -Local -RokuIP 192.168.1.50      # use this PC's test server (serve-local.ps1)
#>
param(
  [string]$GuideUrl,
  [string]$RokuIP,
  [switch]$Local,
  [switch]$BuildOnly
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$cfgFile = Join-Path $root 'install-settings.json'
$saved = @{}
if (Test-Path $cfgFile) { (Get-Content $cfgFile -Raw | ConvertFrom-Json).psobject.Properties | ForEach-Object { $saved[$_.Name] = $_.Value } }

if ($Local) {
  $ip = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -match '^(192\.168|10\.|172\.(1[6-9]|2\d|3[01]))' -and $_.PrefixOrigin -ne 'WellKnown' } | Select-Object -First 1).IPAddress
  $GuideUrl = "http://${ip}:8787/guide.json"
}
if (-not $GuideUrl) { $GuideUrl = $saved['GuideUrl'] }
if (-not $RokuIP)   { $RokuIP = $saved['RokuIP'] }
if (-not $GuideUrl) { throw 'Pass -GuideUrl (your GitHub Pages guide.json) or -Local.' }
if (-not $Local) { $saved['GuideUrl'] = $GuideUrl }
if ($RokuIP) { $saved['RokuIP'] = $RokuIP }
$saved | ConvertTo-Json | Set-Content $cfgFile -Encoding utf8

# stage a copy with the guide URL filled in
$stage = Join-Path $root 'roku\out\pkg'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force $stage | Out-Null
foreach ($d in 'source','components','images','fonts') { Copy-Item (Join-Path $root "roku\$d") $stage -Recurse }
$manifest = (Get-Content (Join-Path $root 'roku\manifest') -Raw).Replace('__GUIDE_URL__', $GuideUrl)
[IO.File]::WriteAllText((Join-Path $stage 'manifest'), $manifest)

$zip = Join-Path $root 'ZioCast.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }
# tar makes a zip with forward-slash paths (Compress-Archive on Windows PowerShell uses backslashes, which Roku rejects)
& (Join-Path $env:SystemRoot 'System32\tar.exe') -a -c -f $zip -C $stage manifest source components images fonts
if ($LASTEXITCODE -ne 0) { throw 'Packaging failed' }
Write-Host "Built $zip  (guide: $GuideUrl)" -ForegroundColor Green

if ($BuildOnly) { return }
if (-not $RokuIP) {
  Write-Host "No -RokuIP given. To install by hand: open http://<roku-ip> in a browser, log in as 'rokudev', and upload ZioCast.zip."
  return
}

Write-Host "Installing on Roku at $RokuIP (user 'rokudev')..."
$sec = Read-Host -AsSecureString "Roku developer password"
$pw = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
$out = & curl.exe -s -S --digest --user "rokudev:$pw" -F "mysubmit=Install" -F "archive=@$zip" "http://$RokuIP/plugin_install"
$pw = $null
$msg = ([regex]::Matches($out, "<font color=`"red`">([^<]*)</font>") | ForEach-Object { $_.Groups[1].Value }) -join ' / '
if (-not $msg) { $msg = ([regex]::Matches($out, 'messages\.push\(\{"text":"([^"]*)"') | ForEach-Object { $_.Groups[1].Value }) -join ' / ' }
if ($out -match 'Install Success|Identical to previous version|Application Received') {
  Write-Host "Installed. The app should open on your TV. $msg" -ForegroundColor Green
} elseif ($out -match '401|Unauthorized' -or -not $out) {
  Write-Host "The Roku refused the login. Check the IP and developer password." -ForegroundColor Red
} else {
  Write-Host "Roku said: $msg" -ForegroundColor Yellow
}
