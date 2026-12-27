param(
  [string]$ToolRoot = $env:KAZUMI_TOOL_ROOT,
  [ValidateSet('Phone','Tablet','TabletPortrait','PhoneLandscape')][string]$Device = 'Phone',
  [string]$Root = '.',
  [string]$Name = 'Index',
  [string]$Sequence = '',
  [switch]$Dark
)
. "$PSScriptRoot/Environment.ps1" -ToolRoot $ToolRoot
$size = switch ($Device) {
  Phone { '1308','2880','480','phone' }
  Tablet { '2800','1840','320','tablet' }
  TabletPortrait { '1840','2800','320','tablet' }
  PhoneLandscape { '2880','1308','480','phone' }
}
$mode = if ($Dark) { 'dark' } else { 'light' }
& $Node tools/Capture.mjs $Root $Name @size $mode $Sequence
if ($LASTEXITCODE) { throw "预览失败，详见 .local/frames/$Name.log" }
Write-Output (Join-Path $Project ".local/frames/$Name.jpg")
