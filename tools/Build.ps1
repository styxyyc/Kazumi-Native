param(
  [string]$ToolRoot = $env:KAZUMI_TOOL_ROOT,
  [ValidateSet('release','debug')][string]$Mode = 'release',
  [switch]$Clean
)
. "$PSScriptRoot/Environment.ps1" -ToolRoot $ToolRoot
if ($Clean) {
  & $Node $Hvigor clean --no-daemon
  if ($LASTEXITCODE) { throw '清理失败' }
}
& $Node $Hvigor --mode module -p module=entry@default -p product=default -p "buildMode=$Mode" assembleHap --no-daemon
if ($LASTEXITCODE) { throw '构建失败' }
$Hap = Get-Item -LiteralPath 'entry/build/default/outputs/default/entry-default-unsigned.hap'
$version = (Get-Content -LiteralPath 'AppScope/app.json5' -Raw | ConvertFrom-Json).app.versionName
[void][IO.Directory]::CreateDirectory((Join-Path $Project 'dist'))
$name = "Kazumi-HarmonyOS-$version-$Mode-unsigned.hap"
$dest = Join-Path $Project "dist/$name"
Copy-Item -LiteralPath $Hap.FullName -Destination $dest
$hash = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $name" | Set-Content -LiteralPath "$dest.sha256" -Encoding ascii
Write-Output "$dest  $hash"
