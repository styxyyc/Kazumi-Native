param([string]$ToolRoot = $env:KAZUMI_TOOL_ROOT, [string]$Hap = '')
. "$PSScriptRoot/Environment.ps1" -ToolRoot $ToolRoot
$spec = (Get-Content AppScope/app.json5 -Raw -Encoding utf8 | ConvertFrom-Json).app
if (!$Hap) { $Hap = "dist/Kazumi-HarmonyOS-$($spec.versionName)-release-unsigned.hap" }
$file = Get-Item -LiteralPath $Hap
$actual = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
if (Test-Path -LiteralPath "$Hap.sha256") {
  $required = ((Get-Content -LiteralPath "$Hap.sha256" -Raw).Trim() -split '\s+')[0]
  if ($actual -ne $required) { throw 'SHA-256 不一致' }
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$package = [IO.Compression.ZipFile]::OpenRead($file.FullName)
function Read-KazumiPart([string]$Name) {
  $part = $package.GetEntry($Name)
  if (!$part -or !$part.Length) { throw "HAP 缺少 $Name" }
  $inputStream = $part.Open()
  $stream = [IO.MemoryStream]::new()
  try {
    $inputStream.CopyTo($stream)
    if ($stream.Length -ne $part.Length) { throw "文件长度不匹配 $Name" }
    return ,$stream.ToArray()
  } finally { $inputStream.Dispose(); $stream.Dispose() }
}
try {
  $allowed = @('module.json','resources.index','resources/base/media/app_icon.png',
    'resources/base/profile/main_pages.json','resources/rawfile/parser.html','ets/modules.abc','pack.info','pkgContextInfo.json')
  $names = @($package.Entries | ForEach-Object FullName)
  if ($names.Count -ne $allowed.Count -or (Compare-Object $allowed $names)) {
    throw "HAP 文件清单已变化，请复核资源、源码和签名状态。$names"
  }
  $manifest = [Text.Encoding]::UTF8.GetString((Read-KazumiPart 'module.json')) | ConvertFrom-Json
  $app = $manifest.app
  $module = $manifest.module
  if ($app.bundleName -ne $spec.bundleName -or $app.versionName -ne $spec.versionName -or
      $app.versionCode -ne $spec.versionCode -or $app.debug -or $app.apiReleaseType -ne 'Release' -or
      $app.minAPIVersion -ne 260000026 -or $app.targetAPIVersion -ne 260000026) { throw '包名、版本或 SDK 标记不符合预期' }
  if ($module.mainElement -ne 'EntryAbility' -or $module.abilities.Count -ne 1 -or
      $module.abilities[0].srcEntry -ne './ets/entryability/EntryAbility.ets' -or
      (Compare-Object @('phone','tablet') @($module.deviceTypes))) { throw '入口或目标设备不匹配' }
  if (Compare-Object @('ohos.permission.INTERNET','ohos.permission.FILE_ACCESS_PERSIST') @($module.requestPermissions.name)) {
    throw '权限列表不匹配'
  }
  $pages = [Text.Encoding]::UTF8.GetString((Read-KazumiPart 'resources/base/profile/main_pages.json')) | ConvertFrom-Json
  if ($pages.src.Count -ne 1 -or $pages.src[0] -ne 'pages/Index') { throw '不应存在额外页面' }
  $parser = Read-KazumiPart 'resources/rawfile/parser.html'
  $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($parser))
  if ($hash -ne (Get-FileHash 'entry/src/main/resources/rawfile/parser.html').Hash) {
    throw '包内 XPath 解析页与源码不符'
  }
  $abc = Read-KazumiPart 'ets/modules.abc'
  $strings = [Text.Encoding]::UTF8.GetString($abc)
  if ($strings -match 'PreviewData|pvEpisodes|v\.example\.org|\.local/visual|Dusk\.mp4|still\.jpg|PreviewRepo|[a-zA-Z]:[\\/](?![\\/])[a-zA-Z0-9_-]{2,}|BEGIN (?:EC |RSA )?PRIVATE KEY') {
    throw '字节码含有测试内容或本机路径'
  }
  foreach ($required in @('pages/Index','api.bgm.tv','createAVPlayer','startRenderFrame')) {
    if (!$strings.Contains($required)) { throw "字节码中缺少 $required" }
  }
  foreach ($name in @('resources.index','resources/base/media/app_icon.png','pack.info','pkgContextInfo.json')) {
    [void](Read-KazumiPart $name)
  }
  $abcHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($abc)).ToLowerInvariant()
  Write-Output "$($app.bundleName) $($app.versionName) ($($app.versionCode)) | API 26 | $($module.deviceTypes -join ', ')"
  Write-Output "HAP entries: $($names.Count) | ABC SHA-256: $abcHash"
} finally {
  $package.Dispose()
}
$jar = Join-Path $env:DEVECO_SDK_HOME 'default/openharmony/toolchains/lib/hap-sign-tool.jar'
$check = Join-Path $env:TEMP ([guid]::NewGuid().ToString('N'))
$result = & (Join-Path $env:JAVA_HOME 'bin/java.exe') -jar $jar verify-app -inFile $file.FullName -outCertChain "$check.cer" -outProfile "$check.p7b" 2>&1
if ($LASTEXITCODE -eq 0 -or ($result -join ' ') -notmatch 'No Hap Signing Block before ZIP Central Directory') {
  throw "华为验签工具未明确报告无签名块。$result"
}
Write-Output 'Unsigned confirmed by hap-sign-tool (No Hap Signing Block before ZIP Central Directory)'
Write-Output "$actual  $($file.Name)  ($($file.Length) bytes)"
