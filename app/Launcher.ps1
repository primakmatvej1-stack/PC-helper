#Requires -Version 5.1
# Launcher.ps1 — Запускает Main.ps1 с правами администратора (и корректно работает с русскими путями и пробелами).

$ErrorActionPreference = 'Stop'

$appDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$mainPath = Join-Path $appDir 'Main.ps1'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# Экранируем путь в двойные кавычки, чтобы пробелы и кириллица не ломались
$argList = @(
    '-NoProfile',
    '-ExecutionPolicy', 'Bypass',
    '-WindowStyle', 'Hidden',
    '-STA',
    '-File', "`"$mainPath`""
)

if ($isAdmin) {
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argList
} else {
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList
    } catch {
        # Если пользователь нажал «Нет» в окне UAC — запускаем в обычном режиме (диагностика всё равно сработает)
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argList
    }
}
