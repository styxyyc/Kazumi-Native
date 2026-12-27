param([string]$ToolRoot = $env:KAZUMI_TOOL_ROOT)
$ErrorActionPreference = 'Stop'
$Project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if (!$ToolRoot) { $ToolRoot = Join-Path $Project '.toolchain' }
$ToolRoot = (Resolve-Path -LiteralPath $ToolRoot).Path
$Cli = Join-Path $ToolRoot 'command-line-tools'
if ($Cli -match '[^\x00-\x7F]') {
  # restool requires ASCII command-line paths. Never modify the installed SDK.
  $ascii = Join-Path $Project '.local/cli'
  [void][IO.Directory]::CreateDirectory((Split-Path -Parent $ascii))
  if (!(Test-Path -LiteralPath $ascii)) {
    New-Item -ItemType Junction -Path $ascii -Target $Cli | Out-Null
  }
  $junction = Get-Item -LiteralPath $ascii
  if ($junction.LinkType -ne 'Junction' -or [IO.Path]::GetFullPath($junction.Target) -ne [IO.Path]::GetFullPath($Cli)) {
    throw '本地 SDK 路径与已有 .local/cli 不一致，请检查工具链。'
  }
  $Cli = $ascii
}
$Java = Get-ChildItem -LiteralPath $ToolRoot -Directory | Where-Object {
  Test-Path -LiteralPath (Join-Path $_.FullName 'bin/javac.exe')
} | Select-Object -First 1
if ($Java) { $env:JAVA_HOME = $Java.FullName }
$Node = Join-Path $Cli 'tool/node/node.exe'
$Hvigor = Join-Path $Cli 'hvigor/bin/hvigorw.js'
if (!(Test-Path -LiteralPath $Node) -or !(Test-Path -LiteralPath $Hvigor) -or !$env:JAVA_HOME) {
  throw '请检查 KAZUMI_TOOL_ROOT 下的 command-line-tools 和 JDK 21，详见 README。'
}
$env:DEVECO_SDK_HOME = Join-Path $Cli 'sdk'
$env:DEVECO_NODE_HOME = Split-Path -Parent $Node
$env:NODE_HOME = $env:DEVECO_NODE_HOME
$env:Path = "$env:JAVA_HOME\bin;$env:NODE_HOME;$Cli\bin;$Cli\hvigor\bin;$Cli\ohpm\bin;$env:DEVECO_SDK_HOME\default\openharmony\toolchains;$env:Path"
$env:HOME = Join-Path $Project '.local\home'
$env:USERPROFILE = $env:HOME
$env:HOMEDRIVE = [IO.Path]::GetPathRoot($env:HOME).TrimEnd('\')
$env:HOMEPATH = $env:HOME.Substring($env:HOMEDRIVE.Length)
$env:APPDATA = Join-Path $env:HOME 'Roaming'
$env:LOCALAPPDATA = Join-Path $env:HOME 'Local'
$env:TEMP = Join-Path $Project '.local\tmp'
$env:TMP = $env:TEMP
$env:TMPDIR = $env:TEMP
$env:HVIGOR_USER_HOME = Join-Path $env:HOME '.hvigor'
$env:OHPM_HOME = Join-Path $env:HOME '.ohpm'
$env:OHPM_USER_HOME = $env:OHPM_HOME
$env:NPM_CONFIG_CACHE = Join-Path $env:HOME '.npm'
$env:NPM_CONFIG_AUDIT = 'false'
$env:JAVA_TOOL_OPTIONS = "-Duser.home=`"$env:HOME`" -Djava.io.tmpdir=`"$env:TEMP`" -Dfile.encoding=UTF-8 -XX:-UsePerfData"
foreach ($dir in @($env:TEMP,$env:APPDATA,$env:LOCALAPPDATA,$env:HVIGOR_USER_HOME,$env:OHPM_HOME,$env:NPM_CONFIG_CACHE)) {
  [void][IO.Directory]::CreateDirectory($dir)
}
Set-Location -LiteralPath $Project
