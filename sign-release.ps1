param([ValidateSet("0.5.4","0.5.2")][string]$RestoreVersion,[switch]$IncludeRestore)
$ErrorActionPreference="Stop"
Set-Location $PSScriptRoot
$env:JAVA_HOME="$PWD\.tools\jdk"
$keyDir="$HOME\.android\kazumi-native"
$tools="$PWD\.tools\sdk\build-tools\34.0.0"
$inputApk="app/build/outputs/apk/release/app-release-unsigned.apk"
if($RestoreVersion){$inputApk=".tools/restore-$RestoreVersion/$inputApk"}
$meta=(& "$tools\aapt.exe" dump badging $inputApk | Select-String "^package:").Line
if($meta -notmatch "name='net.kazumi.mobile'.*versionName='([0-9]+\.[0-9]+\.[0-9]+)'"){throw 'Unexpected app'}
$version=$Matches[1]
if($RestoreVersion -and ($RestoreVersion -ne $version -or $meta -notmatch "versionCode='21'")){throw 'Incompatible recovery build'}
$entries=& "$tools\aapt.exe" list $inputApk
if($LASTEXITCODE -or ($entries -match '^assets/(selection\.json|.*(?:demo|fixture|sample|\.mp4$|\.webm$))')){
    throw 'Unexpected release assets'
}
$filename="Kazumi-Android-$version.apk"
if($RestoreVersion){$filename="Kazumi-Restore-$version.apk"}
New-Item -ItemType Directory -Force dist,updates|Out-Null
$apk="dist/$filename"
try {
    $secret=Get-Content "$keyDir\pass.dpapi" -Raw
    $env:KAZUMI_SIGN_PASS=[System.Net.NetworkCredential]::new('',($secret.Trim()|ConvertTo-SecureString)).Password
    & "$tools\apksigner.bat" sign --ks "$keyDir\release.p12" --ks-pass env:KAZUMI_SIGN_PASS --ks-key-alias kazumi --lineage "$keyDir\lineage.bin" --rotation-min-sdk-version 28 --v1-signing-enabled false --v2-signing-enabled false --v3-signing-enabled true --v4-signing-enabled false --out $apk $inputApk
    if($LASTEXITCODE){throw 'Signing failed'}
} finally { $env:KAZUMI_SIGN_PASS=$null }
$cert=& "$tools\apksigner.bat" verify --print-certs $apk
if($LASTEXITCODE -or "$cert" -notmatch 'ded8a219de4cb8739ba7a53cc1e6175511db268a4f1123946b068edb88ab57a3'){throw 'Check certificate'}
$cert|Select-String "certificate SHA-256"
if($RestoreVersion){return}
$tag="android-v$version"
$asset=@{name=$filename;state='uploaded';size=(Get-Item $apk).Length;digest="sha256:"+((Get-FileHash $apk).Hash.ToLower());browser_download_url="https://github.com/styxyyc/Kazumi-Native/releases/download/$tag/$filename"}
$assets=@($asset)
if($IncludeRestore){
    if($version -ne '0.5.5'){throw 'Review compatibility before publishing'}
    foreach($v in '0.5.4','0.5.2'){
        $n="Kazumi-Restore-$v.apk"
        $assets+=@{name=$n;state='uploaded';size=(Get-Item "dist/$n").Length;digest="sha256:"+((Get-FileHash "dist/$n").Hash.ToLower());browser_download_url="https://github.com/styxyyc/Kazumi-Native/releases/download/$tag/$n"}
    }
}
$json=ConvertTo-Json -InputObject @(@{tag_name=$tag;draft=$false;prerelease=$false;assets=$assets}) -Depth 6
[IO.File]::WriteAllText("$PWD\updates\android.json",$json.Replace("`r`n","`n")+"`n",[Text.UTF8Encoding]::new($false))
$meta
$asset.digest
