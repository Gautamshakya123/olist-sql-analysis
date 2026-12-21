# run_all.ps1 - builds the whole project in PostgreSQL with one command.
# Usage (from this folder):   .\run_all.ps1
#        other port/user:     .\run_all.ps1 -Port 5433 -User postgres
# psql asks for your password once per step (or set $env:PGPASSWORD yourself first).
param(
    [string]$PgBin = "C:\Program Files\PostgreSQL\18\bin",
    [string]$HostName = "localhost",
    [int]$Port = 5432,
    [string]$User = "postgres",
    [string]$Db = "olist_analysis"
)
# No $ErrorActionPreference = "Stop": PowerShell 5.1 would treat psql's NOTICE lines on stderr
# as errors. Failures are caught with psql's exit code (ON_ERROR_STOP) instead.
$env:PGOPTIONS = "-c client_min_messages=warning"   # hide routine NOTICE lines
Set-Location $PSScriptRoot   # \copy paths in 02_load_data.sql are relative to this folder
$psql = Join-Path $PgBin "psql.exe"
$conn = @("-h", $HostName, "-p", $Port, "-U", $User)

# Create the database if it does not exist yet
$exists = & $psql @conn -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = '$Db'"
if ($LASTEXITCODE -ne 0) { throw "Cannot connect to PostgreSQL on ${HostName}:$Port as $User" }
if ($exists -ne "1") {
    & $psql @conn -d postgres -c "CREATE DATABASE $Db"
    if ($LASTEXITCODE -ne 0) { throw "Could not create database $Db" }
}

New-Item -ItemType Directory -Force outputs | Out-Null
foreach ($f in Get-ChildItem sql\*.sql | Sort-Object Name) {
    Write-Host "`n=== $($f.Name) ===" -ForegroundColor Cyan
    & $psql @conn -d $Db -v ON_ERROR_STOP=1 -f $f.FullName
    if ($LASTEXITCODE -ne 0) { throw "$($f.Name) failed (exit $LASTEXITCODE)" }
}
Write-Host "`nDone. Query results are in the outputs folder." -ForegroundColor Green
