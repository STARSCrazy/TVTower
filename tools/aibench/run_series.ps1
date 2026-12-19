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
  (run, rotate, seed, exit code, real seconds, error lines, timeout, last
  CSV day, valid, reason).

  Invalid runs: a run is valid only if the game exited with code 0, did not
  time out and its CSV reaches the target day. Crashed (e.g. access
  violation), hung (timeout) or incomplete runs are not appended to the
  series CSV - even if their CSV covers an earlier checkpoint day. Their
  rows go to <series>.invalid.csv; evaluate.py also skips runs that
  runs.csv marks invalid.

  Crash and hang reports of the game (logfiles/crash-*.dmp/.txt,
  hang-*.dmp/.txt, see source/game.crashreport.c) are moved to
  <OutDir>/dumps/runNNN-<file>. Exit code 0x48414E47 means the game's hang
  watchdog ended it ("hang"), any other non-zero code is a "crash".

  Savegames (saveAtDays) are named <saveName>-runNNN-dayNNN, so parallel
  runs never overwrite each other.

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
	# default: the benchmark build with symbols (bmk makeapp -r -gdb ... -o TVTower.gdb.exe,
	# post.bmk derives TVTower.bench.exe + TVTower.gdb.exe.debug from it),
	# else the normal release build
	[string]$Exe = ""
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

if (-not $Exe) { $Exe = $(if (Test-Path (Join-Path $GameDir "TVTower.bench.exe")) { "TVTower.bench.exe" } else { "TVTower.exe" }) }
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
foreach ($sub in "configs", "logs", "csv", "instances", "dumps", "exe") { New-Item -ItemType Directory -Force (Join-Path $OutDir $sub) | Out-Null }
# keep the exe of this series (named by its link stamp) so the addresses in
# crash/hang reports stay resolvable (tools/aibench/symbolize.py)
$peBytes = [IO.File]::ReadAllBytes($exePath)
$linkStamp = [BitConverter]::ToUInt32($peBytes, [BitConverter]::ToInt32($peBytes, 0x3C) + 8)
# (with the debug info of a -gdb build under the name its debug link uses)
$keptDir = Join-Path $OutDir ("exe\{0:x8}" -f $linkStamp)
if (-not (Test-Path (Join-Path $keptDir $Exe))) {
	New-Item -ItemType Directory -Force $keptDir | Out-Null
	Copy-Item $exePath $keptDir
	$debugFile = $(if ($exePath -match '\.bench\.exe$') { $exePath -replace '\.bench\.exe$', '.gdb.exe.debug' } else { "$exePath.debug" })
	if (Test-Path $debugFile) { Copy-Item $debugFile $keptDir }
}
$runsCsv = Join-Path $OutDir "runs.csv"
$runsHeader = "run,rotate,seed,exitCode,seconds,errorLines,timedOut,lastDay,valid,reason,config"
if ((Test-Path $runsCsv) -and ((Get-Content $runsCsv -TotalCount 1) -ne $runsHeader)) {
	# runs.csv of an older script version: keep it aside
	Move-Item $runsCsv (Join-Path $OutDir ("runs.old-{0:yyyyMMdd-HHmmss}.csv" -f (Get-Date))) -Force
}
if (-not (Test-Path $runsCsv)) { $runsHeader | Out-File -Encoding utf8 $runsCsv }
$invalidCsv = [IO.Path]::ChangeExtension($seriesCsv, ".invalid.csv")
$targetDays = [int](Get-BenchValue $base "days" "28")
# stopAtLove: a run that ended early because Betty was won is complete
$stopAtLove = [int](Get-BenchValue $base "stopAtLove" "0")
$baseSaveName = Get-BenchValue $base "saveName" "phase"
$invalidRuns = [System.Collections.Generic.List[string]]::new()
$hangExitCode = 0x48414E47
$failures = @{ crash = 0; hang = 0; timeout = 0; incomplete = 0 }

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
	# own savegame names per run (parallel runs share saveDir)
	Set-BenchValue $doc "saveName" ("{0}-run{1:D3}" -f $baseSaveName, $run)
	# optional hourly CSV: one file per run next to the run CSV
	if (Get-BenchValue $base "hourlyCsv" "") { Set-BenchValue $doc "hourlyCsv" (($runCsv -replace '\.csv$', '.hourly.csv') -replace '\\', '/') }
	$doc.Save($runConfig)

	$instanceDir = Join-Path $OutDir "instances\inst$instance"
	$env:TVT_AI_BENCH = $runConfig
	$process = Start-Process -FilePath (Join-Path $instanceDir $Exe) -WorkingDirectory $instanceDir -WindowStyle Minimized -PassThru
	# keep the process handle open, else ExitCode may be empty after exit
	[void]$process.Handle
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
	# crash/hang reports of this run
	$reports = @(Get-ChildItem (Join-Path $job.InstanceDir "logfiles") -File -ErrorAction SilentlyContinue |
		Where-Object { $_.Name -match '^(crash|hang)-' })
	foreach ($file in $reports) {
		Move-Item $file.FullName (Join-Path $OutDir ("dumps\run{0:D3}-{1}" -f $job.Run, $file.Name)) -Force
	}
	$exitCode = $job.Process.ExitCode
	$lastDay = 0
	$loveReached = $false
	if (Test-Path $job.Csv) {
		foreach ($row in (Import-Csv $job.Csv)) {
			$lastDay = [math]::Max($lastDay, [int]$row.day)
			if ($stopAtLove -gt 0 -and [int]$row.bettyLove -ge $stopAtLove) { $loveReached = $true }
		}
	}
	$reason = ""
	if ($timedOut) { $reason = "timeout"; $failures.timeout++ }
	elseif ($exitCode -eq $hangExitCode) { $reason = "hang"; $failures.hang++ }
	elseif ($null -eq $exitCode -or $exitCode -ne 0) { $reason = ("crash (exit 0x{0:X8})" -f [int]$exitCode); $failures.crash++ }
	elseif ($lastDay -lt $targetDays -and -not $loveReached) { $reason = "incomplete (day $lastDay of $targetDays)"; $failures.incomplete++ }
	if ($reason -and $reports.Count -gt 0) { $reason += " [reports: $($reports.Count) files in dumps/]" }
	$valid = [int]($reason -eq "")
	if ($valid) {
		Add-RunCsv $job.Csv $seriesCsv
		# decision statistics of the current AI (one row per player, day and key)
		Add-RunCsv ($job.Csv -replace '\.csv$', '.decisions.csv') ($seriesCsv -replace '\.csv$', '.decisions.csv')
	} else {
		Add-RunCsv $job.Csv $invalidCsv
		$invalidRuns.Add("run $($job.Run): $reason")
	}
	"$($job.Run),$($job.Rotate),$($job.Seed),$exitCode,$seconds,$errorLines,$timedOut,$lastDay,$valid,$reason,$($job.Config)" | Out-File -Append -Encoding utf8 $runsCsv
	Write-Host ("[{0:HH:mm:ss}] run {1} done: {2} s, exit {3}, error lines {4}, last day {5}{6}" -f (Get-Date), $job.Run, $seconds, $exitCode, $errorLines, $lastDay, $(if ($valid) { "" } else { ", INVALID ($reason)" }))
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
Write-Host ("[{0:HH:mm:ss}] series done: {1} runs in {2:N0} s, {3} valid, {4} invalid, CSV {5}" -f (Get-Date), $Runs, $seriesWatch.Elapsed.TotalSeconds, ($Runs - $invalidRuns.Count), $invalidRuns.Count, $seriesCsv)
Write-Host ("  crashes {0}, hangs {1}, timeouts {2}, incomplete {3}" -f $failures.crash, $failures.hang, $failures.timeout, $failures.incomplete)
foreach ($line in $invalidRuns) { Write-Host "  invalid (not in the series CSV): $line" }
