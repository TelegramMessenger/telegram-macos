# Run on Windows with Inno Setup 6. No Telegram account, binaries or installed app required.
# All setup identities, app files and logs are disposable; the test does not launch Telegram.
param(
    [Parameter(Mandatory = $true)][string]$Compiler,
    [Parameter(Mandatory = $true)][string]$ScratchDir,
    [string]$InstallerScript = (Join-Path $PSScriptRoot '..\..\packages\TelegramHost\telegram.iss')
)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath($ScratchDir)
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
if (-not $root.StartsWith($temp, [StringComparison]::OrdinalIgnoreCase) -or (Test-Path -LiteralPath $root)) {
    throw 'Choose a new directory beneath the current user TEMP directory.'
}
$token = [Guid]::NewGuid().ToString('N')
$identity = "TelegramUninstallFixture-$token"
$key = "HKCU:\Software\$identity"
$utf8 = [Text.UTF8Encoding]::new($false)
New-Item -ItemType Directory -Path $root, "$root\package", "$root\output" | Out-Null
[IO.File]::WriteAllText("$root\package\Telegram.exe", 'Not an executable; synthetic package only', $utf8)
[IO.File]::WriteAllText("$root\package\original.txt", 'original', $utf8)

# Use the actual installer code and only change the test fixture's identity and
# launch/shortcut actions. Never run a production installer or uninstaller.
$source = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $InstallerScript))
$source = $source.Replace('E33FB9D9-1BD1-41DA-84A1-2FBBD8555101', [Guid]::NewGuid().ToString('D'))
$source = $source.Replace('#define Links "org.telegram.LinkHandler"', "#define Links ""org.fixture.$identity""")
$source = $source.Replace('#define Data "Telegram Desktop Loom"', "#define Data ""$identity""")
$source = $source.Replace('#define SetupKey "Software\Telegram Desktop Loom\Setup"', "#define SetupKey ""Software\$identity\Setup""")
$source = $source.Replace('AppName=Telegram', "AppName=$identity TEST ONLY")
$source = $source.Replace('AppVerName=Telegram {#Version}', "AppVerName=$identity TEST ONLY")
$source = $source.Replace('UninstallDisplayName=Telegram', "UninstallDisplayName=$identity TEST ONLY")
$source = $source.Replace('DefaultDirName={autopf}\Telegram', "DefaultDirName=$root\app")
$source = $source.Replace('DefaultGroupName=Telegram', "DefaultGroupName=$identity")
$source = $source.Replace('CloseApplications=force', 'CloseApplications=no')
$source = [regex]::Replace($source, '(?ms)^\[Icons\].*?(?=^\[UninstallDelete\])', '')
$source = [regex]::Replace($source, '(?m)^SetupIconFile=.*\r?\n', '')
$source = $source.Replace('{usersendto}\Telegram.lnk', "{usersendto}\$identity.lnk")
$source = $source.Replace("OpensThisCopy('tg')", "OpensThisCopy('$identity')")
$source = $source.Replace("Software\Classes\tg'", "Software\Classes\$identity'")
$source = $source.Replace("RegisteredApplications', 'Telegram'", "RegisteredApplications', '$identity'")
if ($source.Contains('E33FB9D9-1BD1-41DA-84A1-2FBBD8555101') -or
    $source.Contains('Software\Telegram Desktop Loom\Setup') -or
    $source.Contains('org.telegram.LinkHandler') -or
    $source.Contains('#define Data "Telegram Desktop Loom"') -or
    $source -match '(?m)^\[(Icons|Run)\]') { throw 'Fixture isolation transformation failed.' }

[IO.File]::WriteAllText("$root\fixture.iss", $source, [Text.UTF8Encoding]::new($true))
& $Compiler /Q '/DVersion=1.2.3' '/DArchitecture=x64compatible' "/DFolder=$root\output" '/DName=test-only' "/DPackage=$root\package" "$root\fixture.iss"
if ($LASTEXITCODE -ne 0) { throw 'Fixture compilation failed.' }

function Invoke-Fixture([string]$program, [string]$argumentLine) {
    if (-not $program.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase) -or
        -not $argumentLine.Contains('/VERYSILENT')) { throw 'Not an isolated silent test invocation.' }
    $process = Start-Process -FilePath $program -ArgumentList $argumentLine -PassThru -WindowStyle Hidden
    if (-not $process.WaitForExit(30000)) {
        $process.Kill()
        throw "Only the fixture process timed out (PID $($process.Id)); check test logs."
    }
    if ($process.ExitCode -ne 0) { throw "Fixture exited $($process.ExitCode): $program" }
}
function Install-Fixture([string]$name) {
    $app = "$root\$name"
    Invoke-Fixture "$root\output\test-only.exe" "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /NOICONS /DIR=""$app"" /LOG=""$root\$name-install.log"""
    New-Item -ItemType Directory -Path "$app\.telegram-update" | Out-Null
    [IO.File]::WriteAllText("$app\own.txt", 'listed', $utf8)
    return $app
}
function Uninstall-Fixture([string]$name, [string]$app) {
    $uninstallers = @(Get-ChildItem -LiteralPath $app -Filter 'unins???.exe' -File)
    if ($uninstallers.Count -ne 1) { throw 'Expected exactly one test-only uninstaller.' }
    Invoke-Fixture $uninstallers[0].FullName "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG=""$root\$name-uninstall.log"""
    # Inno's second phase can still be removing its own EXE after the first exits.
    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    while ((Test-Path -LiteralPath $uninstallers[0].FullName) -and ([DateTime]::UtcNow -lt $deadline)) { Start-Sleep -Milliseconds 100 }
    if (Test-Path -LiteralPath $uninstallers[0].FullName) { throw 'Test uninstaller has not removed itself.' }
    if (Test-Path -LiteralPath "$app\Telegram.exe") { throw "Original package file remains: $name" }
}
function Require-File([string]$path, [bool]$expected) {
    if ((Test-Path -LiteralPath $path) -ne $expected) { throw "Unexpected file state: $path" }
}
function Write-Manifest([string]$app, [string]$text) {
    [IO.File]::WriteAllText("$app\.telegram-update\installed.json", $text, $utf8)
}
$outside = "$root\outside"
New-Item -ItemType Directory -Path $outside | Out-Null
[IO.File]::WriteAllText("$outside\sentinel.txt", 'outside sentinel', $utf8)
$app = Install-Fixture 'clean'
New-Item -ItemType Directory -Path "$app\new-resources\deep" | Out-Null
[IO.File]::WriteAllText("$app\new-resources\deep\new.txt", 'listed', $utf8)
Write-Manifest $app '["Telegram.exe","original.txt","own.txt","new-resources\/deep\/new.txt"]'
Uninstall-Fixture 'clean' $app
Require-File "$app\own.txt" $false
Require-File "$app\new-resources" $false
# No unknown files remain, so the installer must accept exactly the same path again.
$app = Install-Fixture 'clean'
Write-Manifest $app '["own.txt"]'
Uninstall-Fixture 'clean-reinstalled' $app
Write-Output 'PASS clean uninstall and same-directory reinstall'

$app = Install-Fixture 'unicode'
$unicode = [string][char]0x0416 + [string][char]0x0430
$emoji = [char]::ConvertFromUtf32(0x1F600)
New-Item -ItemType Directory -Path "$app\$unicode", "$app\resources" | Out-Null
[IO.File]::WriteAllText("$app\$unicode\$emoji.txt", 'listed Unicode', $utf8)
[IO.File]::WriteAllText("$app\resources\new.txt", 'listed', $utf8)
[IO.File]::WriteAllText("$app\resources\keep.txt", 'unlisted', $utf8)
Write-Manifest $app ('["own.txt","' + $unicode + '\/\uD83D\uDE00.txt","resources/new.txt"]')
Uninstall-Fixture 'unicode' $app
Require-File "$app\$unicode" $false
Require-File "$app\resources\new.txt" $false
Require-File "$app\resources\keep.txt" $true
Write-Output 'PASS Unicode and unlisted nested sentinel'

$app = Install-Fixture 'links'
New-Item -ItemType Junction -Path "$app\junction" -Target $outside | Out-Null
New-Item -ItemType HardLink -Path "$app\hardlink.txt" -Target "$outside\sentinel.txt" | Out-Null
Write-Manifest $app '["own.txt","junction/sentinel.txt","hardlink.txt"]'
Uninstall-Fixture 'links' $app
Require-File "$app\own.txt" $false
Require-File "$app\hardlink.txt" $false
if ([IO.File]::ReadAllText("$outside\sentinel.txt") -ne 'outside sentinel') { throw 'Outside sentinel changed.' }
Write-Output 'PASS junction and hardlink do not remove the external sentinel'

$invalid = [ordered]@{
    malformed = '["own.txt",]'; traversal = '["own.txt","../outside/sentinel.txt"]'
    absolute = '["own.txt","/outside/sentinel.txt"]'; unc = '["own.txt","\\server\\share\\sentinel.txt"]'
    drive = '["own.txt","C:/sentinel.txt"]'; ads = '["own.txt","user.txt:stream"]'
    wildcard = '["own.txt","*.txt"]'; trailing = '["own.txt","user.txt."]'
    empty = '["own.txt","one//two"]'; control = '["own.txt","bad\u007fname"]'
    reserved = '["own.txt","NUL.txt"]'; update = '["own.txt",".telegram-update/installed.json"]'
    unins = '["own.txt","unins000.exe"]'; surrogate = '["own.txt","\uD800.txt"]'
    content = '["own.txt"] false'
}
foreach ($name in $invalid.Keys) {
    $app = Install-Fixture $name
    Write-Manifest $app $invalid[$name]
    Uninstall-Fixture $name $app
    Require-File "$app\own.txt" $true
    Write-Output "PASS malformed or unsafe manifest: $name"
}
$app = Install-Fixture 'missing'
Uninstall-Fixture 'missing' $app
Require-File "$app\own.txt" $true
Write-Output 'PASS missing manifest'

$app = Install-Fixture 'bad-utf8'
[IO.File]::WriteAllBytes("$app\.telegram-update\installed.json", [byte[]](91,34,111,119,110,46,116,120,116,34,44,34,255,34,93))
Uninstall-Fixture 'bad-utf8' $app
Require-File "$app\own.txt" $true
Write-Output 'PASS invalid UTF-8'

$app = Install-Fixture 'owner'
Write-Manifest $app '["own.txt"]'
if ((Get-ItemProperty -LiteralPath "$key\Setup" -Name Folder).Folder -ne $app) { throw 'Unexpected fixture ownership.' }
Set-ItemProperty -LiteralPath "$key\Setup" -Name Folder -Value $outside
Uninstall-Fixture 'owner' $app
Require-File "$app\own.txt" $true
Write-Output 'PASS unrelated installation ownership'

if (Test-Path -LiteralPath $key) {
    $item = Get-Item -LiteralPath $key
    if (($item.SubKeyCount -eq 0) -and ($item.ValueCount -eq 0)) { Remove-Item -LiteralPath $key }
}
Write-Output "All cases passed. Synthetic leftovers and logs retained in $root."
