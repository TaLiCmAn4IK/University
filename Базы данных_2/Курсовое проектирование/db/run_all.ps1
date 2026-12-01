# =====================================================================
#  run_all.ps1 — развёртывание базы данных курсового проекта
#  «Турнирная платформа с рейтингом: сравнение SQL и NoSQL решений»
#
#  Требования:
#    * PostgreSQL 16/17 (проверено на 17);
#    * psql в PATH (ставится вместе с PostgreSQL:
#      C:\Program Files\PostgreSQL\17\bin);
#    * запуск от имени пользователя с правами суперпользователя
#      (по умолчанию postgres) — нужны CREATE EXTENSION, создание ролей,
#      pg_read_file/COPY TO и отключение триггеров при массовой загрузке.
# =====================================================================
[CmdletBinding()]
param(
    [string]$PgHost   = "localhost",
    [int]   $Port     = 5432,
    [string]$PgUser   = "postgres",
    [string]$DbName   = "flux_tournament",
    [string]$Password = $env:PGPASSWORD,
    [switch]$SkipGenerate,
    [switch]$SkipPerf,
    [switch]$SkipNoSql,
    [switch]$SkipSeed
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$logDir    = Join-Path $scriptDir "logs"
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
$logFile = Join-Path $logDir ("deploy_" + (Get-Date -Format "yyyy-MM-dd_HH-mm-ss") + ".log")

# --- проверка psql ---------------------------------------------------
$psql = (Get-Command psql -ErrorAction SilentlyContinue)
if (-not $psql) {
    Write-Host "ОШИБКА: psql не найден в PATH." -ForegroundColor Red
    Write-Host "Добавьте в PATH каталог bin установленного PostgreSQL, например:" -ForegroundColor Yellow
    Write-Host '  C:\Program Files\PostgreSQL\17\bin' -ForegroundColor Yellow
    exit 1
}

# --- пароль ----------------------------------------------------------
if (-not $Password) {
    $secure = Read-Host "Пароль пользователя $PgUser" -AsSecureString
    $bstr   = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $Password = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
}
$env:PGPASSWORD      = $Password
$env:PGCLIENTENCODING = "UTF8"

function Invoke-SqlFile {
    param([string]$File, [string]$Database)

    $path = Join-Path $scriptDir $File
    if (-not (Test-Path $path)) { throw "Файл не найден: $path" }

    Write-Host ("  -> {0}" -f $File) -ForegroundColor Cyan
    $psqlArgs = @(
        "-h", $PgHost, "-p", $Port, "-U", $PgUser,
        "-d", $Database, "-v", "dbname=$DbName", "-v", "ON_ERROR_STOP=1", "-q", "-f", $path
    )

    # psql пишет сообщения RAISE NOTICE в поток stderr, а в Windows PowerShell 5.1
    # при $ErrorActionPreference = "Stop" любой вывод в stderr превращается в
    # исключение NativeCommandError. Поэтому на время вызова psql политика
    # ослабляется, а результат проверяется по коду возврата.
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $output = & $psql.Source @psqlArgs 2>&1 | ForEach-Object { $_.ToString() }
    $code   = $LASTEXITCODE
    $ErrorActionPreference = $prevEap

    $output | Tee-Object -FilePath $logFile -Append | Out-Host
    if ($code -ne 0) { throw "Ошибка при выполнении $File (код $code). Подробности в $logFile" }
}

Write-Host "=====================================================" -ForegroundColor Green
Write-Host " Развёртывание БД $DbName на $PgHost`:$Port" -ForegroundColor Green
Write-Host " Лог: $logFile" -ForegroundColor Green
Write-Host "=====================================================" -ForegroundColor Green

"=== Развёртывание начато $(Get-Date) ===" | Out-File $logFile -Encoding utf8

$steps = @(
    @{ File = "00_create_db.sql";          Db = "postgres" }      # база, схемы, роли, расширения
    @{ File = "01_types.sql";              Db = $DbName }         # домены, перечисления
    @{ File = "02_tables.sql";             Db = $DbName }         # таблицы
    @{ File = "03_indexes.sql";            Db = $DbName }         # базовые индексы
    @{ File = "04_views.sql";              Db = $DbName }         # представления
    @{ File = "05_functions.sql";          Db = $DbName }         # функции чтения, Elo
    @{ File = "06_procedures.sql";         Db = $DbName }         # procedures изменения
    @{ File = "07_triggers.sql";           Db = $DbName }         # триггеры
    @{ File = "08_security.sql";           Db = $DbName }         # права, RLS
)

if (-not $SkipSeed)     { $steps += @{ File = "09_seed.sql";                Db = $DbName } }
$steps += @{ File = "10_api_smoke_test.sql";       Db = $DbName }

if (-not $SkipGenerate) {
    $steps += @{ File = "11_generate_test_data.sql";     Db = $DbName }
}
if (-not $SkipPerf -and -not $SkipGenerate) {
    $steps += @{ File = "12_perf_tests.sql";             Db = $DbName }
}
if (-not $SkipNoSql -and -not $SkipGenerate) {
    $steps += @{ File = "13_nosql_document_model.sql";   Db = $DbName }
    $steps += @{ File = "14_nosql_benchmark.sql";        Db = $DbName }
}
$steps += @{ File = "15_import_export.sql";        Db = $DbName }
$steps += @{ File = "16_app_support.sql";          Db = $DbName }   # функции/процедуры для клиента Flux

foreach ($s in $steps) { Invoke-SqlFile -File $s.File -Database $s.Db }

Write-Host ""
Write-Host "Готово. Проверка подключения приложения:" -ForegroundColor Green
Write-Host "  psql -h $PgHost -p $Port -U flux_app -d $DbName" -ForegroundColor Gray
Write-Host "Строка подключения для приложения Flux (appsettings.json):" -ForegroundColor Green
Write-Host ("  Host={0};Port={1};Database={2};Username=flux_app;Password=flux_app_pwd" -f $PgHost, $Port, $DbName) -ForegroundColor Gray