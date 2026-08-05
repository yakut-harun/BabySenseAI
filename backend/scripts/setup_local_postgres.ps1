param(
    [int]$Port = 5433,
    [string]$Database = "babysense",
    [string]$User = "babysense",
    [string]$Password = "babysense"
)

$ErrorActionPreference = "Stop"
$env:PGCONNECT_TIMEOUT = "5"

function Resolve-PgBin {
    $configured = $env:PG_BIN
    if ($configured -and (Test-Path "$configured\initdb.exe")) {
        return $configured
    }
    $installRoot = "C:\Program Files\PostgreSQL"
    if (Test-Path $installRoot) {
        $latest = Get-ChildItem $installRoot -Directory | Sort-Object Name -Descending | Select-Object -First 1
        if ($latest -and (Test-Path "$($latest.FullName)\bin\initdb.exe")) {
            return "$($latest.FullName)\bin"
        }
    }
    throw "PostgreSQL binaries not found. Install PostgreSQL 16+ or set PG_BIN."
}

$PgBin = Resolve-PgBin
$Root = Join-Path $env:LOCALAPPDATA "BabySenseAI\postgres"
$DataDir = Join-Path $Root "data"
$LogFile = Join-Path $Root "postgres.log"
$RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$BackendRoot = Join-Path $RepoRoot "backend"

New-Item -ItemType Directory -Force -Path $Root | Out-Null

if (-not (Test-Path "$DataDir\PG_VERSION")) {
    Write-Host "Initializing PostgreSQL cluster at $DataDir"
    $env:LC_ALL = "C"
    $env:LANG = "C"
    & "$PgBin\initdb.exe" -D $DataDir -U postgres -A trust -E UTF8 --locale=C --lc-collate=C --lc-ctype=C
}

$ready = & "$PgBin\pg_isready.exe" -h localhost -p $Port -U postgres 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host "Starting BabySense PostgreSQL on port $Port"
    & "$PgBin\pg_ctl.exe" -D $DataDir -o "-p $Port" -l $LogFile start
    Start-Sleep -Seconds 4
    & "$PgBin\pg_isready.exe" -h localhost -p $Port -U postgres
    if ($LASTEXITCODE -ne 0) {
        throw "PostgreSQL did not become ready on port $Port"
    }
}

$roleExists = (& "$PgBin\psql.exe" -h localhost -p $Port -U postgres -tAc `
    "SELECT 1 FROM pg_roles WHERE rolname = '$User'" 2>$null | Out-String).Trim()
if ($roleExists -ne "1") {
    & "$PgBin\psql.exe" -h localhost -p $Port -U postgres -v ON_ERROR_STOP=1 -c `
        "CREATE ROLE $User WITH LOGIN PASSWORD '$Password';"
}

$dbExists = (& "$PgBin\psql.exe" -h localhost -p $Port -U postgres -tAc `
    "SELECT 1 FROM pg_database WHERE datname = '$Database'" 2>$null | Out-String).Trim()
if ($dbExists -ne "1") {
    & "$PgBin\psql.exe" -h localhost -p $Port -U postgres -v ON_ERROR_STOP=1 -c `
        "CREATE DATABASE $Database OWNER $User;"
}

& "$PgBin\psql.exe" -h localhost -p $Port -U postgres -d $Database -v ON_ERROR_STOP=1 -c `
    "GRANT ALL ON SCHEMA public TO $User; ALTER DATABASE $Database OWNER TO $User;"

$databaseUrl = "postgresql+asyncpg://${User}:${Password}@localhost:${Port}/${Database}"
$env:DATABASE_URL = $databaseUrl
Push-Location $BackendRoot
try {
    Write-Host "Running Alembic migrations..."
    python -m alembic upgrade head
    Write-Host "Verifying schema..."
    $env:PGPASSWORD = $Password
    & "$PgBin\psql.exe" -h localhost -p $Port -U $User -d $Database -v ON_ERROR_STOP=1 `
        -f (Join-Path $RepoRoot "database\verify_schema.sql")
}
finally {
    Pop-Location
}

Write-Host ""
Write-Host "Local PostgreSQL is ready."
Write-Host "DATABASE_URL=$databaseUrl"
Write-Host "Data directory: $DataDir"
Write-Host "Log file: $LogFile"
