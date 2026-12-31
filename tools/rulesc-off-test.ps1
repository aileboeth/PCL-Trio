# The same as rulesc-test.ps1 with all the rules off.
param([Parameter(Mandatory)][string]$OutDir)
& "$PSScriptRoot\rulesc-test.ps1" -OutDir $OutDir -Off
exit $LASTEXITCODE
