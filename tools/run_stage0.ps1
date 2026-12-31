<#
.SYNOPSIS
  Этап 0: импорт ресурсов, smoke-тест, снимки кадра и замеры производительности
  спайка для пресетов low / medium / high.

.DESCRIPTION
  Параметры volumetric fog (volume_size, volume_depth) движок читает при старте,
  поэтому для каждого пресета во временный override.cfg записываются его значения,
  а после запуска файл удаляется.

.EXAMPLE
  pwsh -File tools/run_stage0.ps1
  pwsh -File tools/run_stage0.ps1 -Preset medium -Duration 30
  pwsh -File tools/run_stage0.ps1 -SkipBench
#>
param(
    [int]$Duration = 20,
    [ValidateSet('low', 'medium', 'high', 'all')]
    [string]$Preset = 'all',
    [switch]$SkipBench,
    [switch]$SkipShots
)

$ErrorActionPreference = 'Stop'

$godotDir = if ($env:GODOT) { $env:GODOT } else { 'C:\bin\godot48' }
$godot = Join-Path $godotDir 'Godot_v4.8-stable_win64_console.exe'
if (-not (Test-Path $godot)) { throw "Godot не найден: $godot" }

$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
# build/ — только результаты прогонов; .gdignore запрещает Godot импортировать их как ассеты
New-Item -ItemType Directory -Force -Path (Join-Path $root 'build') | Out-Null
if (-not (Test-Path (Join-Path $root 'build\.gdignore'))) { New-Item -ItemType File -Path (Join-Path $root 'build\.gdignore') | Out-Null }

function Invoke-Godot {
    param([string[]]$GodotArgs)
    & $godot @GodotArgs
    if ($LASTEXITCODE -ne 0) { throw "Godot завершился с кодом ${LASTEXITCODE}: $($GodotArgs -join ' ')" }
}

# Настройки, которые действуют только при старте движка.
$startupSettings = [ordered]@{
    low    = @{ 'rendering/environment/volumetric_fog/volume_size' = 32; 'rendering/environment/volumetric_fog/volume_depth' = 32 }
    medium = @{ 'rendering/environment/volumetric_fog/volume_size' = 48; 'rendering/environment/volumetric_fog/volume_depth' = 48 }
    high   = @{ 'rendering/environment/volumetric_fog/volume_size' = 64; 'rendering/environment/volumetric_fog/volume_depth' = 64 }
}
$presets = if ($Preset -eq 'all') { @('low', 'medium', 'high') } else { @($Preset) }

Write-Host '== Импорт ресурсов =='
Invoke-Godot @('--headless', '--path', '.', '--import')

Write-Host '== Smoke-тест =='
Invoke-Godot @('--headless', '--path', '.', '--script', 'res://tests/smoke.gd')

foreach ($name in $presets) {
    $lines = @('[rendering]', '')
    foreach ($key in $startupSettings[$name].Keys) {
        $lines += "$key=$($startupSettings[$name][$key])"
    }
    Set-Content -Path (Join-Path $root 'override.cfg') -Value ($lines -join "`n") -Encoding Ascii
    try {
        if (-not $SkipShots) {
            Write-Host "== Снимок: $name =="
            Invoke-Godot @('--path', '.', '--script', 'res://tests/screenshot.gd', '--', "preset=$name", "out=res://build/stage0_$name.png")
        }
        if (-not $SkipBench) {
            Write-Host "== Замер: $name ($Duration с) =="
            Invoke-Godot @('--path', '.', '--script', 'res://tools/benchmark.gd', '--', "preset=$name", "duration=$Duration", "out=res://build/stage0_$name.csv")
        }
    }
    finally {
        Remove-Item -Path (Join-Path $root 'override.cfg') -ErrorAction SilentlyContinue
    }
}

Write-Host 'Готово. Результаты в build/'
