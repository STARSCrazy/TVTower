<#
.SYNOPSIS
  Runs a series of AI-vs-AI benchmark games of TVTower (see README.md).

.DESCRIPTION
  Starts TVTower.exe once per run with TVT_AI_BENCH pointing to a per-run
  copy of the bench xml (elements run, rotate, seed, outCsv and optional
  overrides set). The game plays by itself (no input).

  Up to -Parallel games run at the same time. Every running game gets its
  own directory <OutDir>/instances/instK with a copy of the exe and
  junctions to the game's res/, config/ and docs/, so logfiles/ and
  savegames/ (written next to the exe) are separate per instance. Every run writes its own CSV (<OutDir>/csv/runNNN.csv);
  finished runs are appended to the series CSV (outCsv of the xml).

  Per run the error log (logfiles/log.app.error.txt of its instance) is
  copied to <OutDir>/logs/ and a line is appended to <OutDir>/runs.csv
  (run, rotate, seed, exit code, real seconds, error lines, timeout).

.EXAMPLE
  pwsh tools/aibench/run_series.ps1 -Config tools/aibench/configs/ref-vs-ref.xml -Runs 8 -Days 14 -RotateSeats -Parallel 6
#>
param(
	[Parameter(Mandatory = $true)][string]$Config,
	[int]$Runs = 1,
	# player P gets seat ((P-1+rotate) mod 4)+1 with rotate = (run-1) mod 4
	[switch]$RotateSeats,
	[int]$StartRun = 1,
	# games running at the same time (scaling measured: 10 games run only
	# ~10 % slower each than one game alone on 20 threads)
	[int]$Parallel = 10,
	# overrides of the xml values (0/"" = keep)
	[int]$Days = 0,
	[int]$Speed = 0,
	[string]$OutCsv = "",
	[string]$Savegame = "",
	[string]$SaveAtDays = "",
	# directory for per-run configs, CSVs, error logs, instances and runs.csv
	# (default: next to outCsv)
	[string]$OutDir = "",
	# kill a game that takes longer than this
	[int]$TimeoutMinutes = 120,
	[string]$GameDir = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path,
	[string]$Exe = "TVTower.exe"
)

$ErrorActionPreference = "Stop"

function Set-BenchValue([xml]$doc, [string]$name, [string]$value) {
	$node = $doc.aibench.SelectSingleNode($name)
	if (-not $node) {
		$node = $doc.CreateElement($name)
		[void]$doc.aibench.AppendChild($node)
	}
	$node.SetAttribute("value", $value)
}

function Get-BenchValue([xml]$doc, [string]$name, [string]$default) {
	$node = $doc.aibench.SelectSingleNode($name)
	if ($node) { return $node.GetAttribute("value") }
	return $default
}

# working directory of one game instance: own logfiles/savegames, game data via junctions
function Initialize-Instance([string]$dir) {
	New-Item -ItemType Directory -Force $dir | Out-Null
	foreach ($name in "res", "config", "docs") {
		$link = Join-Path $dir $name
		if (-not (Test-Path $link)) {
			New-Item -ItemType Junction -Path $link -Target (Join-Path $GameDir $name) | Out-Null
		}
	}
	New-Item -ItemType Directory -Force (Join-Path $dir "logfiles"), (Join-Path $dir "savegames") | Out-Null
	# the game writes logs relative to its own exe directory: run a copy
	Copy-Item $exePath (Join-Path $dir $Exe) -Force
}

function Add-RunCsv([string]$runCsv, [string]$seriesCsv) {
	if (-not (Test-Path $runCsv)) { return }
	$lines = Get-Content $runCsv
	if ($lines.Count -lt 2) { return }
	if (-not (Test-Path $seriesCsv)) {
		$lines | Out-File -Encoding utf8 $seriesCsv
	} else {
		$lines | Select-Object -Skip 1 | Out-File -Append -Encoding utf8 $seriesCsv
	}
}

$configPath = (Resolve-Path $Config).Path
$exePath = Join-Path $GameDir $Exe
if (-not (Test-Path $exePath)) { throw "Game not found: $exePath" }

[xml]$base = Get-Content -Raw -Encoding UTF8 $configPath
if ($Days -gt 0) { Set-BenchValue $base "days" "$Days" }
if ($Speed -gt 0) { Set-BenchValue $base "speed" "$Speed" }
if ($OutCsv) { Set-BenchValue $base "outCsv" $OutCsv }
if ($Savegame) { Set-BenchValue $base "savegame" $Savegame }
if ($SaveAtDays) { Set-BenchValue $base "saveAtDays" $SaveAtDays }

$seriesCsv = Get-BenchValue $base "outCsv" ""
if (-not $seriesCsv) { throw "The bench xml needs outCsv." }
if (-not $OutDir) { $OutDir = Split-Path -Parent $seriesCsv }
foreach ($sub in "configs", "logs", "csv", "instances") { New-Item -ItemType Directory -Force (Join-Path $OutDir $sub) | Out-Null }
$runsCsv = Join-Path $OutDir "runs.csv"
if (-not (Test-Path $runsCsv)) { "run,rotate,seed,exitCode,seconds,errorLines,timedOut,config" | Out-File -Encoding utf8 $runsCsv }

$baseSeed = [int](Get-BenchValue $base "seed" "0")
$Parallel = [math]::Max(1, $Parallel)
for ($k = 1; $k -le $Parallel; $k++) { Initialize-Instance (Join-Path $OutDir "instances\inst$k") }

$seriesWatch = [Diagnostics.Stopwatch]::StartNew()
$pending = [System.Collections.Generic.Queue[int]]::new()
for ($run = $StartRun; $run -lt $StartRun + $Runs; $run++) { $pending.Enqueue($run) }
$active = @{}  # instance number -> job
$freeInstances = [System.Collections.Generic.Queue[int]]::new()
for ($k = 1; $k -le $Parallel; $k++) { $freeInstances.Enqueue($k) }

function Start-Run([int]$run, [int]$instance) {
	$rotate = 0
	if ($RotateSeats) { $rotate = ($run - 1) % 4 }
	# rotated runs of one round share the world seed (paired seats)
	$seed = 0
	if ($baseSeed -ne 0) {
		if ($RotateSeats) { $seed = $baseSeed + [math]::Floor(($run - 1) / 4) } else { $seed = $baseSeed + $run - 1 }
	}
	$runCsv = Join-Path $OutDir ("csv\run{0:D3}.csv" -f $run)
	if (Test-Path $runCsv) { Remove-Item $runCsv }
	Remove-Item "$runCsv.log" -ErrorAction SilentlyContinue

	[xml]$doc = $base.Clone()
	Set-BenchValue $doc "run" "$run"
	Set-BenchValue $doc "rotate" "$rotate"
	Set-BenchValue $doc "seed" "$seed"
	Set-BenchValue $doc "outCsv" ($runCsv -replace '\\', '/')
	$runConfig = Join-Path $OutDir ("configs\run{0:D3}.xml" -f $run)
	$doc.Save($runConfig)

	$instanceDir = Join-Path $OutDir "instances\inst$instance"
	$env:TVT_AI_BENCH = $runConfig
	$process = Start-Process -FilePath (Join-Path $instanceDir $Exe) -WorkingDirectory $instanceDir -WindowStyle Minimized -PassThru
	Remove-Item Env:\TVT_AI_BENCH
	Write-Host ("[{0:HH:mm:ss}] run {1} started (instance {2}, rotate {3}, seed {4})" -f (Get-Date), $run, $instance, $rotate, $seed)
	return @{ Run = $run; Rotate = $rotate; Seed = $seed; Process = $process; Watch = [Diagnostics.Stopwatch]::StartNew();
		Csv = $runCsv; Config = $runConfig; InstanceDir = $instanceDir }
}

function Complete-Run($job, [int]$timedOut) {
	$seconds = [math]::Round($job.Watch.Elapsed.TotalSeconds, 1)
	$errorLines = 0
	$errorLog = Join-Path $job.InstanceDir "logfiles\log.app.error.txt"
	if (Test-Path $errorLog) {
		$copy = Join-Path $OutDir ("logs\run{0:D3}-errors.txt" -f $job.Run)
		Copy-Item $errorLog $copy -Force
		# without the log headers ("App Log v2.0")
		$errorLines = @(Get-Content $copy | Where-Object { $_.Trim() -and $_ -notlike "App Log*" }).Count
	}
	Add-RunCsv $job.Csv $seriesCsv
	"$($job.Run),$($job.Rotate),$($job.Seed),$($job.Process.ExitCode),$seconds,$errorLines,$timedOut,$($job.Config)" | Out-File -Append -Encoding utf8 $runsCsv
	Write-Host ("[{0:HH:mm:ss}] run {1} done: {2} s, exit {3}, error lines {4}{5}" -f (Get-Date), $job.Run, $seconds, $job.Process.ExitCode, $errorLines, $(if ($timedOut) { ", TIMEOUT" } else { "" }))
}

while ($pending.Count -gt 0 -or $active.Count -gt 0) {
	# one start per round, staggered (database loading is the heaviest part)
	if ($pending.Count -gt 0 -and $freeInstances.Count -gt 0) {
		$instance = $freeInstances.Dequeue()
		$active[$instance] = Start-Run $pending.Dequeue() $instance
	}
	Start-Sleep -Seconds 1
	foreach ($instance in @($active.Keys)) {
		$job = $active[$instance]
		$timedOut = 0
		if (-not $job.Process.HasExited) {
			if ($job.Watch.Elapsed.TotalMinutes -lt $TimeoutMinutes) { continue }
			$timedOut = 1
			Stop-Process -Id $job.Process.Id -Force
			$job.Process.WaitForExit()
		}
		Complete-Run $job $timedOut
		$active.Remove($instance)
		$freeInstances.Enqueue($instance)
	}
}
Write-Host ("[{0:HH:mm:ss}] series done: {1} runs in {2:N0} s, CSV {3}" -f (Get-Date), $Runs, $seriesWatch.Elapsed.TotalSeconds, $seriesCsv)
