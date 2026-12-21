param(
    [string]$SourceCstrikePath = 'C:\Games\Counter-Strike\cstrike',
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot)
)

$modelCopies = @(
    @{ Source = 'models\v_usp.mdl'; Destination = 'cstrike\models\v_usp.mdl' },
    @{ Source = 'models\v_ak47.mdl'; Destination = 'cstrike\models\v_ak47.mdl' },
    @{ Source = 'models\v_m3.mdl'; Destination = 'cstrike\models\v_m3.mdl' },
    @{ Source = 'models\v_awp.mdl'; Destination = 'cstrike\models\v_awp.mdl' },
    @{ Source = 'models\p_usp.mdl'; Destination = 'cstrike\models\p_usp.mdl' },
    @{ Source = 'models\p_ak47.mdl'; Destination = 'cstrike\models\p_ak47.mdl' },
    @{ Source = 'models\p_m3.mdl'; Destination = 'cstrike\models\p_m3.mdl' },
    @{ Source = 'models\p_awp.mdl'; Destination = 'cstrike\models\p_awp.mdl' },
    @{ Source = 'models\player\gign\gign.mdl'; Destination = 'cstrike\models\player.mdl' },
    @{ Source = 'models\player\guerilla\guerilla.mdl'; Destination = 'cstrike\models\guerilla.mdl' }
)

foreach ($copy in $modelCopies) {
    $source = Join-Path $SourceCstrikePath $copy.Source
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw "Required Counter-Strike model is missing: $source"
    }

    $destination = Join-Path $ProjectRoot $copy.Destination
    $destinationDirectory = Split-Path -Parent $destination
    New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null
    Copy-Item -LiteralPath $source -Destination $destination -Force
    Write-Output "Copied $($copy.Source)"
}
