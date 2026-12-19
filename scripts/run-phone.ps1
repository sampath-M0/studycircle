# Runs the app on your USB-connected Android phone against the LOCAL Supabase.
# Usage (from the project folder):  .\scripts\run-phone.ps1 -Key "<public key>"
# Use the anon / Publishable key, never the secret / service_role key.
param([Parameter(Mandatory = $true)][string]$Key)

$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
& $adb devices
& $adb reverse tcp:54321 tcp:54321

Set-Location "$PSScriptRoot\..\apps\mobile"
flutter run --dart-define=SUPABASE_URL=http://127.0.0.1:54321 --dart-define=SUPABASE_ANON_KEY=$Key
