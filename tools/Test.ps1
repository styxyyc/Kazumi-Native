param([string]$ToolRoot = $env:KAZUMI_TOOL_ROOT)
. "$PSScriptRoot/Environment.ps1" -ToolRoot $ToolRoot
$env:KAZUMI_TYPESCRIPT = Join-Path $Cli 'hvigor/hvigor/node_modules/typescript'
& $Node --test --test-reporter=spec tests/*.test.cjs
if ($LASTEXITCODE) { throw '主机测试失败' }
