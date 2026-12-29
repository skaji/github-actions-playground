$ErrorActionPreference='Continue'
$env:TEMP=New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP (New-Guid).Guid)
$env:TMP=$env:TEMP
perl -V:version
perl -Inative-build/lib -Ilib xt/bridge.t
echo "exit $LASTEXITCODE"
Get-ChildItem $env:TEMP -Recurse
$env:NOCLONE='1'
perl -Inative-build/lib -Ilib xt/bridge.t
echo "exit $LASTEXITCODE"
$env:NOWORKER='1'
perl -Inative-build/lib -Ilib xt/bridge.t
echo "exit $LASTEXITCODE"
Get-ChildItem $env:TEMP -Recurse
exit 0
