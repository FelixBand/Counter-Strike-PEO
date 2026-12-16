param(
    [string]$SourceCstrikePath = 'C:\Games\Counter-Strike\cstrike',
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot)
)

$ffmpeg = Get-Command 'ffmpeg' -ErrorAction SilentlyContinue
if (-not $ffmpeg) {
    throw 'ffmpeg was not found on PATH. Install ffmpeg with libvorbis support before converting audio.'
}

$audioFiles = @(
    @{ Source = 'sound\weapons\usp1.wav'; Destination = 'sounds\cstrike\weapons\usp1.ogg' },
    @{ Source = 'sound\weapons\ak47-1.wav'; Destination = 'sounds\cstrike\weapons\ak47-1.ogg' },
    @{ Source = 'sound\weapons\m3-1.wav'; Destination = 'sounds\cstrike\weapons\m3-1.ogg' },
    @{ Source = 'sound\weapons\awp1.wav'; Destination = 'sounds\cstrike\weapons\awp1.ogg' },
    @{ Source = 'sound\weapons\usp_clipout.wav'; Destination = 'sounds\cstrike\weapons\usp_clipout.ogg' },
    @{ Source = 'sound\weapons\usp_clipin.wav'; Destination = 'sounds\cstrike\weapons\usp_clipin.ogg' },
    @{ Source = 'sound\weapons\usp_sliderelease.wav'; Destination = 'sounds\cstrike\weapons\usp_sliderelease.ogg' },
    @{ Source = 'sound\weapons\ak47_clipout.wav'; Destination = 'sounds\cstrike\weapons\ak47_clipout.ogg' },
    @{ Source = 'sound\weapons\ak47_clipin.wav'; Destination = 'sounds\cstrike\weapons\ak47_clipin.ogg' },
    @{ Source = 'sound\weapons\ak47_boltpull.wav'; Destination = 'sounds\cstrike\weapons\ak47_boltpull.ogg' },
    @{ Source = 'sound\weapons\m3_insertshell.wav'; Destination = 'sounds\cstrike\weapons\m3_insertshell.ogg' },
    @{ Source = 'sound\weapons\m3_pump.wav'; Destination = 'sounds\cstrike\weapons\m3_pump.ogg' },
    @{ Source = 'sound\weapons\awp_clipout.wav'; Destination = 'sounds\cstrike\weapons\awp_clipout.ogg' },
    @{ Source = 'sound\weapons\awp_clipin.wav'; Destination = 'sounds\cstrike\weapons\awp_clipin.ogg' },
    @{ Source = 'sound\weapons\boltpull1.wav'; Destination = 'sounds\cstrike\weapons\boltpull1.ogg' },
    @{ Source = 'sound\player\pl_jump1.wav'; Destination = 'sounds\cstrike\player\pl_jump1.ogg' },
    @{ Source = 'sound\player\pl_jump2.wav'; Destination = 'sounds\cstrike\player\pl_jump2.ogg' },
    @{ Source = 'sound\player\pl_step1.wav'; Destination = 'sounds\cstrike\player\pl_step1.ogg' },
    @{ Source = 'sound\player\pl_step2.wav'; Destination = 'sounds\cstrike\player\pl_step2.ogg' },
    @{ Source = 'sound\player\pl_step3.wav'; Destination = 'sounds\cstrike\player\pl_step3.ogg' },
    @{ Source = 'sound\player\pl_step4.wav'; Destination = 'sounds\cstrike\player\pl_step4.ogg' }
)

foreach ($audio in $audioFiles) {
    $source = Join-Path $SourceCstrikePath $audio.Source
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw "Required Counter-Strike sound is missing: $source"
    }

    $destination = Join-Path $ProjectRoot $audio.Destination
    $destinationDirectory = Split-Path -Parent $destination
    New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null
    & $ffmpeg.Source -hide_banner -loglevel error -y -i $source -c:a libvorbis -q:a 5 $destination
    if ($LASTEXITCODE -ne 0) {
        throw "ffmpeg failed to convert $source (exit code $LASTEXITCODE)."
    }

    Write-Output "Converted $($audio.Source)"
}
