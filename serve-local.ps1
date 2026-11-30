<#
  Test mode: builds the guide on this PC and serves it on port 8787 so the Roku can use it
  before GitHub is set up. Leave this window open while testing. Ctrl+C to stop.
  Windows may ask to allow Node through the firewall -> allow on Private networks.
#>
node (Join-Path $PSScriptRoot 'builder\build.mjs')
node (Join-Path $PSScriptRoot 'builder\serve.mjs')
