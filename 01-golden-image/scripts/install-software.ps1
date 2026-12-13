[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $StorageAccount,
    [Parameter(Mandatory)] [string] $Container,
    [Parameter(Mandatory)] [string] $ClientId
)
$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$work     = 'C:\buildartifacts'
$manifest = Get-Content (Join-Path $work 'manifest.json') -Raw | ConvertFrom-Json
# Token for Azure Storage from the build VM's user-assigned managed identity (no secrets anywhere)
$tokenUri = 'http://169.254.169.254/metadata/identity/oauth2/token' +
            '?api-version=2018-02-01&resource=https%3A%2F%2Fstorage.azure.com%2F&client_id=' + $ClientId
$token    = (Invoke-RestMethod -Uri $tokenUri -Headers @{ Metadata = 'true' }).access_token
$headers  = @{ Authorization = "Bearer $token"; 'x-ms-version' = '2023-11-03' }
foreach ($app in $manifest.applications) {
    Write-Host "=== Installing $($app.name) $($app.version) ==="
    $file = Join-Path $work $app.file
    $url  = "https://$StorageAccount.blob.core.windows.net/$Container/installers/$($app.file)"
    Invoke-WebRequest -Uri $url -Headers $headers -OutFile $file -UseBasicParsing
    if ($app.sha256) {
        $actual = (Get-FileHash -Path $file -Algorithm SHA256).Hash
        if ($actual -ne $app.sha256) { throw "Checksum mismatch for $($app.file)" }
    }
    switch ($app.type) {
        'msi'   { $p = Start-Process msiexec.exe -ArgumentList "/i `"$file`" $($app.args)" -Wait -PassThru }
        'exe'   { $p = Start-Process -FilePath $file -ArgumentList $app.args -Wait -PassThru }
        default { throw "Unsupported type '$($app.type)' for $($app.name)" }
    }
    $ok = if ($app.validExitCodes) { $app.validExitCodes } else { @(0, 3010) }
    if ($ok -notcontains $p.ExitCode) { throw "$($app.name) failed with exit code $($p.ExitCode)" }
    Remove-Item $file -Force
}
Write-Host 'All applications installed.'