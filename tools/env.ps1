# Dot-sourced by the engine/release scripts. For this process only: a real Python 3 on PATH (the Microsoft
# Store alias prints a message and fails) and git accepting this checkout. Changes no Windows setting.
$found = $null
foreach ($c in @(Get-Command python -All -CommandType Application -ErrorAction SilentlyContinue | ForEach-Object Source) +
    @(Get-ChildItem "$env:LOCALAPPDATA\Programs\Python\Python3*\python.exe", "$env:ProgramFiles\Python3*\python.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object FullName)) {
  if ($c -like '*\WindowsApps\*') { continue }
  & $c -I -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2>$null
  if ($LASTEXITCODE -eq 0) { $found = $c; break }
}
if (-not $found) { throw 'Python 3.11 or later not found: install it from python.org' }
$env:PATH = "$(Split-Path $found);$env:PATH"; $env:PYTHONUTF8 = '1'
$env:GIT_CONFIG_COUNT = '1'; $env:GIT_CONFIG_KEY_0 = 'safe.directory'; $env:GIT_CONFIG_VALUE_0 = (Split-Path $PSScriptRoot -Parent).Replace('\', '/')
$global:LASTEXITCODE = 0
