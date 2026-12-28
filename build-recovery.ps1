# Rebuild historical app code with the current installer and a compatible version code.
$ErrorActionPreference='Stop'
Set-Location $PSScriptRoot
$env:JAVA_HOME="$PWD\.tools\jdk"
$env:ANDROID_HOME="$PWD\.tools\sdk"
$env:GRADLE_USER_HOME="$PWD\.tools\cache"
foreach($item in @(@{version='0.5.4';rev='c28d156'},@{version='0.5.2';rev='aa4b79b'})){
    $v=$item.version
    $dir=".tools/restore-$v"
    New-Item -ItemType Directory -Force $dir|Out-Null
    git archive --format=zip -o "$dir/src.zip" $item.rev app gradle settings.gradle gradle.properties
    if($LASTEXITCODE){throw 'History unavailable'}
    Expand-Archive "$dir/src.zip" $dir -Force
    $updater="app/src/main/java/net/kazumi/mobile/Update.kt"
    Copy-Item $updater "$dir/$updater" -Force
    $gradle="$dir/app/build.gradle"
    (Get-Content $gradle -Raw) -replace 'versionCode \d+', 'versionCode 21'|Set-Content $gradle
    .\gradlew.bat -p $dir assembleRelease --max-workers=2 --console=plain
    if($LASTEXITCODE){throw "Build $v failed"}
    & .\sign-release.ps1 -RestoreVersion $v
}
& .\sign-release.ps1 -IncludeRestore
