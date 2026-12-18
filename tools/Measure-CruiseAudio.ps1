#requires -Version 7.2
# Can also be run on a fetched CruiseAudio evidence directory.
param([Parameter(Mandatory)][string]$RunDirectory)
$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @'
using System;
public static class CruiseAudio {
    // Ignore recorder edges, then use the median of twenty 250 ms stereo windows
    // to limit the influence of brief cockpit noises and UI cues.
    public static double Level(byte[] pcm) {
        const int samples = 48000 * 2 / 4;
        var levels = new double[20];
        for (int i = 0; i < levels.Length; i++) {
            double energy = 0;
            int offset = (i + 2) * samples;
            for (int j = 0; j < samples; j++) {
                double x = BitConverter.ToInt16(pcm, (offset + j) * 2) / 32768.0;
                energy += x * x;
            }
            levels[i] = Math.Sqrt(energy / samples);
        }
        Array.Sort(levels);
        return 20 * Math.Log10((levels[9] + levels[10]) * 0.5);
    }
}
'@
$tolerance = 1.5
$levels = foreach ($name in 'baseline','after-1','after-2','after-3') {
    $dir = Join-Path $RunDirectory $name
    $meta = Get-Content -Raw -LiteralPath "$dir\recording.json" | ConvertFrom-Json
    $pcm = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath "$dir\stereo-s16le-48000.bin").Path)
    $audio = $meta.audio
    if (!$meta.completed -or $audio.method -ne 'wasapi-process-loopback' -or
        $audio.discontinuities -or $audio.timestampErrors -or $audio.format -ne 's16le' -or $audio.channels -ne 2 -or
        $audio.sampleRate -ne 48000 -or $audio.frames -lt 275000 -or $pcm.Length -ne 4 * $audio.frames) {
        throw "[blocked] Invalid audio capture for $name"
    }
    $level = [CruiseAudio]::Level($pcm)
    if ($name -eq 'baseline') {
        if ($level -lt -75) { throw '[blocked] Insufficient baseline signal' }
        $baseline = $level
        $gamePid = $meta.pid
    }
    if ($meta.pid -ne $gamePid) { throw '[blocked] Game process changed between recordings' }
    [pscustomobject]@{
        sample = $name
        dBFS = [Math]::Round($level, 3)
        deltaDb = [Math]::Round($level - $baseline, 3)
        passed = [Math]::Abs($level - $baseline) -le $tolerance
    }
}
[pscustomobject]@{
    pid = $gamePid
    toleranceDb = $tolerance
    levels = $levels
    passed = @($levels | Where-Object { !$_.passed }).Count -eq 0
}
