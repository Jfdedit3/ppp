param([ValidateRange(10,120)][int]$Seconds=20)
$ErrorActionPreference='Stop'
Set-Location -LiteralPath $PSScriptRoot
$stamp=Get-Date -Format 'yyyyMMdd-HHmmss'
$dir=Join-Path $env:TEMP ("PPP-Diagnostics-"+[guid]::NewGuid().ToString('N'))
$zip=Join-Path $PSScriptRoot "PPP-Diagnostics-$stamp.zip"
New-Item $dir -ItemType Directory | Out-Null
$notes=New-Object 'System.Collections.Generic.List[string]'
function Note([string]$s) { $notes.Add($s); Write-Host $s }
try {
    $proc=Get-Process -Name 'PPP-PS2','pcsx2' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (!$proc) { throw 'Start PPP and load a slow gameplay scene first.' }
    $targetId=$proc.Id
    $cores=[Environment]::ProcessorCount
    $hw=[ordered]@{}
    try { $hw.CPU=@(Get-CimInstance Win32_Processor | Select-Object Name,NumberOfCores,NumberOfLogicalProcessors,MaxClockSpeed,CurrentClockSpeed) } catch { Note 'CPU information unavailable.' }
    try { $hw.GPU=@(Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion,VideoProcessor) } catch { Note 'GPU information unavailable.' }
    try { $hw.OS=@(Get-CimInstance Win32_OperatingSystem | Select-Object Caption,Version,BuildNumber,OSArchitecture,TotalVisibleMemorySize,FreePhysicalMemory) } catch { Note 'OS information unavailable.' }
    ConvertTo-Json -InputObject $hw -Depth 6 | Set-Content (Join-Path $dir 'hardware.json') -Encoding UTF8
    $hasTitles=$true
    try {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class PPPWindows {
    private delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetWindowText(IntPtr h, StringBuilder s, int max);
    public static string[] Titles(uint wanted) {
        var result = new List<string>();
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            uint p; GetWindowThreadProcessId(h, out p);
            if (p == wanted) {
                var s = new StringBuilder(1024);
                if (GetWindowText(h,s,s.Capacity)>0) result.Add(s.ToString());
            }
            return true;
        }, IntPtr.Zero);
        return result.ToArray();
    }
}
'@
    } catch { $hasTitles=$false; Note 'Window title enumeration unavailable.' }
    $gpuClass='Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine'
    $gpuAvailable=$true
    try { Get-CimClass -ClassName $gpuClass -ErrorAction Stop | Out-Null } catch { $gpuAvailable=$false; Note 'GPU engine counters unavailable (not equivalent to 0% load).' }
    $samples=New-Object 'System.Collections.Generic.List[object]'
    $gpuSamples=New-Object 'System.Collections.Generic.List[object]'
    $threadSamples=New-Object 'System.Collections.Generic.List[object]'
    $prev=@{}
    $proc.Refresh()
    $previousCPU=$proc.TotalProcessorTime.TotalSeconds
    foreach($t in $proc.Threads) { try { $prev[[string]$t.Id]=$t.TotalProcessorTime.TotalSeconds } catch {} }
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $previousTime=$clock.Elapsed.TotalSeconds
    Note "Recording for $Seconds seconds. Return to the game and keep playing."
    while($clock.Elapsed.TotalSeconds -lt $Seconds) {
        Start-Sleep -Seconds 2
        try { $proc.Refresh(); if($proc.HasExited){break}; $cpuNow=$proc.TotalProcessorTime.TotalSeconds } catch { Note 'Emulator exited during recording.'; break }
        $now=$clock.Elapsed.TotalSeconds
        $dt=$now-$previousTime
        $ts=(Get-Date).ToString('o')
        $perfTitle=''
        if($hasTitles) {
            $perfTitle=(@([PPPWindows]::Titles([uint32]$targetId)) | Where-Object { $_ -match '(?i)\b(EE|GS|FPS|Speed|VFPS)\s*[:=]' }) -join ' || '
        }
        $samples.Add([pscustomobject]@{
            timestamp=$ts; elapsed_s=[math]::Round($now,2)
            cpu_total_pct=[math]::Round(100*($cpuNow-$previousCPU)/$dt/$cores,1)
            cpu_one_core_equivalent_pct=[math]::Round(100*($cpuNow-$previousCPU)/$dt,1)
            ram_mb=[math]::Round($proc.WorkingSet64/1MB,1); title=$perfTitle
        })
        $next=@{}
        foreach($t in $proc.Threads) {
            try {
                $id=[string]$t.Id; $value=$t.TotalProcessorTime.TotalSeconds; $next[$id]=$value
                if($prev.ContainsKey($id)) {
                    $threadSamples.Add([pscustomobject]@{timestamp=$ts;thread_id=$id;cpu_one_core_pct=[math]::Round(100*($value-$prev[$id])/$dt,1)})
                }
            } catch {}
        }
        $prev=$next; $previousCPU=$cpuNow; $previousTime=$now
        if($gpuAvailable) {
            try {
                $engines=Get-CimInstance -ClassName $gpuClass -Filter ("Name LIKE 'pid_"+$targetId+"_%'") -ErrorAction Stop
                foreach($e in $engines) {
                    if($e.Name -match ('^pid_'+$targetId+'_')) {
                        $gpuSamples.Add([pscustomobject]@{timestamp=$ts;engine=$e.Name;utilization_pct=$e.UtilizationPercentage})
                    }
                }
            } catch { $gpuAvailable=$false; Note 'GPU query failed; GPU data may be incomplete.' }
        }
        Write-Host ("Elapsed: {0:N0}s" -f $now)
    }
    $samples | Export-Csv (Join-Path $dir 'performance.csv') -NoTypeInformation -Encoding UTF8
    $threadSamples | Export-Csv (Join-Path $dir 'cpu-threads.csv') -NoTypeInformation -Encoding UTF8
    if($gpuSamples.Count) { $gpuSamples | Export-Csv (Join-Path $dir 'gpu-engines.csv') -NoTypeInformation -Encoding UTF8 } else { Note 'No process GPU samples; GPU load unknown.' }
    $roots=@($PSScriptRoot)
    if($proc.Path) { $roots+=Split-Path -Parent $proc.Path }
    foreach($root in @($roots | Select-Object -Unique)) {
        $log=Join-Path $root 'logs\emuLog.txt'
        if(Test-Path $log) {
            try { Get-Content -LiteralPath $log -Tail 4000 | Set-Content (Join-Path $dir 'emuLog.txt') -Encoding UTF8 } catch { Note 'Could not read emuLog.txt while running.' }
            break
        }
    }
    foreach($name in @('GSdx.ini','PCSX2_vm.ini','PCSX2_ui.ini')) {
        foreach($root in @($roots | Select-Object -Unique)) {
            $path=Join-Path $root ('inis\'+$name)
            if(!(Test-Path $path)){continue}
            $lines=Get-Content -LiteralPath $path
            if($name -eq 'PCSX2_ui.ini') {
                $lines=$lines | Where-Object { $_ -match '^\s*(EnableSpeedHacks|EnablePresets|PresetIndex)\s*=' }
            } elseif($name -eq 'GSdx.ini') {
                $lines=$lines | Where-Object { $_ -match '^\s*(Renderer|Adapter|upscale_multiplier|extrathreads|accurate_blending_unit.*|UserHacks.*|mipmap.*|MaxAnisotropy|fxaa|aa1|vsync|osd_monitor_enabled)\s*=' }
            } else {
                $lines=$lines | Where-Object { $_ -match '^\s*\[' -or $_ -match '^\s*[\w.]+\s*=\s*(enabled|disabled|-?\d+(\.\d+)?)\s*$' }
            }
            $lines | Set-Content (Join-Path $dir $name) -Encoding UTF8
            break
        }
    }
    if(!(Test-Path (Join-Path $dir 'emuLog.txt'))) { Note 'Portable emuLog.txt not found; attach it separately if stored elsewhere.' }
    if(!($samples | Where-Object {$_.title})) { Note 'No FPS/EE/GS window title detected; repeat in windowed mode or report the on-screen values.' }
    Note 'GPU engines are reported separately, not summed. EE and GS title percentages refer to CPU threads, not GPU usage.'
    Note 'Review emuLog.txt before sharing: it can contain local paths, game names and device information.'
    $notes | Set-Content (Join-Path $dir 'notes.txt') -Encoding UTF8
    Compress-Archive -Path (Join-Path $dir '*') -DestinationPath $zip -Force
    Write-Host "ZIP: $zip"
} finally {
    if(Test-Path $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
}
