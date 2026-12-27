# Build in a child PowerShell so the developer's shell settings stay intact.
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot
if (Test-Path -LiteralPath '.tools/jdk/bin/java.exe') {
    $env:JAVA_HOME = "$PSScriptRoot\.tools\jdk"
}
if (Test-Path -LiteralPath '.tools/sdk/platforms/android-35/android.jar') {
    $env:ANDROID_HOME = "$PSScriptRoot\.tools\sdk"
    $env:GRADLE_USER_HOME = "$PSScriptRoot\.tools\cache"
}
# Avoid malformed, quoted Windows PATH entries in the Gradle test JVM's java.library.path.
if ($env:JAVA_HOME) {
    $env:Path = "$env:JAVA_HOME\bin;$env:SystemRoot\System32;$env:SystemRoot"
}
& .\gradlew.bat assembleDebug testDebugUnitTest lintDebug --no-daemon --max-workers=2 --console=plain
exit $LASTEXITCODE

