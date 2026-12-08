param([Parameter(Mandatory=$true)][string]$BindAddress,[int]$Port=8765,[string]$Cert,[string]$Key,[switch]$SyntheticTest)
$ErrorActionPreference = 'Stop'
$serverArgs = @('-3', (Join-Path $PSScriptRoot 'server.py'), '--host', $BindAddress, '--port', "$Port")
if ($Cert -and $Key) { $serverArgs += @('--cert', $Cert, '--key', $Key) }
elseif ($Cert -or $Key) { throw 'Supply both Cert and Key.' }
elseif ($SyntheticTest) { $serverArgs += '--allow-insecure-test' }
else { throw 'Use TLS or explicitly select -SyntheticTest for disposable data.' }
& py @serverArgs
exit $LASTEXITCODE
