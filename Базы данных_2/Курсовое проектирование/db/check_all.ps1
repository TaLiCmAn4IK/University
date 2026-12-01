# =====================================================================
#  check_all.ps1 - полная неразрушающая проверка базы курсового проекта
#
#  Запуск из каталога db:
#      .\check_all.ps1
#      .\check_all.ps1 -SkipPerf -SkipNoSql     # быстрый вариант
#
#  Скрипт НЕ удаляет и не пересоздаёт базу. Только проверяет:
#    - структуру и объём данных;
#    - права ролей (главное требование задания);
#    - функциональный тест API (10_api_smoke_test.sql);
#    - планы запросов и производительность (12_perf_tests.sql);
#    - сравнение SQL и NoSQL (14_nosql_benchmark.sql);
#    - импорт/экспорт JSON (15_import_export.sql);
#    - при наличии - интеграционный тест приложения (47 проверок).
# =====================================================================
[CmdletBinding()]
param(
    [string]$PgHost   = "localhost",
    [int]   $Port     = 5432,
    [string]$PgUser   = "postgres",
    [string]$DbName   = "flux_tournament",
    [string]$Password = $env:PGPASSWORD,
    [switch]$SkipPerf,
    [switch]$SkipNoSql,
    [switch]$SkipApp
)

$ErrorActionPreference = 'Stop'

# PowerShell 5.1 читает вывод psql в локальной кодировке — из-за этого русский
# текст превращается в "кракозябры". Явно включаем UTF-8 для консоли и для
# потока вывода внешних команд (сан logs пишутся в UTF-8 и были нормальными).
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
try { $OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$logDir    = Join-Path $scriptDir 'logs'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
$logFile = Join-Path $logDir ('verify_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.log')

if (-not $Password) {
    $secure = Read-Host "Password for $PgUser" -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $Password = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
}
$env:PGPASSWORD = $Password
$env:PGCLIENTENCODING = 'UTF8'

# psql берёт свои служебные сообщения (\timing, NOTICE) из системной локали
# Windows (CP1251), а мы читаем вывод как UTF-8 — отсюда «ромбики с ?».
# Принудительно включаем C-локаль: служебные сообщения станут ASCII
# ("Time: ... ms"), а русский текст из самих SQL-файлов останется UTF-8.
$env:LC_ALL = 'C'
$env:LANG = 'C'

$psql = (Get-Command psql -ErrorAction SilentlyContinue)
if (-not $psql) { Write-Host 'psql not found in PATH' -ForegroundColor Red; exit 1 }

$script:passed = 0
$script:failed = 0

function Write-LogLine {
    param([string]$Line)
    $Line | Tee-Object -FilePath $logFile -Append | Out-Host
}

function Invoke-Psql {
    param([string[]]$Arguments)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $output = & $psql.Source @Arguments 2>&1 | ForEach-Object { $_.ToString() }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    return @{ Output = $output; Code = $code }
}

function Test-Script {
    param([string]$Name, [string]$File)
    $path = Join-Path $scriptDir $File
    if (-not (Test-Path $path)) {
        Write-LogLine ("  [FAIL] {0}: file not found ({1})" -f $Name, $File)
        $script:failed++
        return
    }
    # psql печатает имя файла в своих сообщениях. Если передать абсолютный
    # путь с кириллицей, PowerShell декодирует его неверно и получаются
    # «ромбики». Передаём только имя файла и запускаем psql из каталога db —
    # тогда префикс будет ASCII: "psql:10_api_smoke_test.sql:263:".
    Push-Location $scriptDir
    try {
        $r = Invoke-Psql @('-h', $PgHost, '-p', $Port, '-U', $PgUser, '-d', $DbName,
                           '-v', 'ON_ERROR_STOP=1', '-q', '-f', $File)
    }
    finally {
        Pop-Location
    }
    $r.Output | ForEach-Object { Write-LogLine ('    ' + $_) }
    if ($r.Code -eq 0) {
        Write-LogLine ("  [OK]   {0}" -f $Name)
        $script:passed++
    } else {
        Write-LogLine ("  [FAIL] {0} (psql exit {1})" -f $Name, $r.Code)
        $script:failed++
    }
}

function Test-Metric {
    param([string]$Name, [string]$Value, [scriptblock]$Condition)
    if (& $Condition $Value) {
        Write-LogLine ("  [OK]   {0} = {1}" -f $Name, $Value)
        $script:passed++
    } else {
        Write-LogLine ("  [FAIL] {0} = {1}" -f $Name, $Value)
        $script:failed++
    }
}

Write-LogLine "=== Flux DB verification $(Get-Date) ==="
Write-LogLine "Database: $DbName, host: $PgHost`:$Port, log: $logFile"

# --- 1. Структура и объём -------------------------------------------
Write-LogLine ''
Write-LogLine '[1] STRUCTURE AND DATA VOLUME'
$sql = @"
select 'tables_flux', count(*)::text from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='flux' and c.relkind='r'
union all select 'tables_nosql', count(*)::text from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='flux_nosql' and c.relkind='r'
union all select 'views', count(*)::text from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('flux','flux_nosql') and c.relkind='v'
union all select 'routines', count(*)::text from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='flux_api'
union all select 'procedures', count(*)::text from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='flux_api' and p.prokind='p'
union all select 'indexes', count(*)::text from pg_index i join pg_class c on c.oid=i.indexrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('flux','flux_nosql','flux_audit')
union all select 'triggers', count(*)::text from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('flux','flux_nosql','flux_audit') and not t.tgisinternal
union all select 'fkeys', count(*)::text from pg_constraint k join pg_namespace n on n.oid=k.connamespace where n.nspname in ('flux','flux_nosql') and k.contype='f'
union all select 'checks', count(*)::text from pg_constraint k join pg_namespace n on n.oid=k.connamespace where n.nspname in ('flux','flux_nosql','flux_audit') and k.contype='c'
union all select 'enums', count(*)::text from pg_type t join pg_namespace n on n.oid=t.typnamespace where n.nspname='flux' and t.typtype='e'
union all select 'domains', count(*)::text from pg_type t join pg_namespace n on n.oid=t.typnamespace where n.nspname='flux' and t.typtype='d'
union all select 'match_players', count(*)::text from flux.match_players
union all select 'matches', count(*)::text from flux.matches
union all select 'users', count(*)::text from flux.users
union all select 'doc_matches', count(*)::text from flux_nosql.doc_matches;
"@
$r = Invoke-Psql @('-h', $PgHost, '-p', $Port, '-U', $PgUser, '-d', $DbName, '-X', '-t', '-A', '-F', '|', '-c', $sql)
$metrics = @{}
foreach ($line in $r.Output) {
    if ($line -match '^([a-z_]+)\|(.+)$') { $metrics[$Matches[1]] = $Matches[2].Trim() }
}
if ($r.Code -ne 0) {
    Write-LogLine '  [FAIL] structure query'
    $script:failed++
} else {
    Test-Metric 'tables (flux)'   $metrics['tables_flux']  { param($v) [int]$v -ge 18 }
    Test-Metric 'tables (nosql)'  $metrics['tables_nosql'] { param($v) [int]$v -eq 3 }
    Test-Metric 'views'           $metrics['views']        { param($v) [int]$v -eq 9 }
    Test-Metric 'API routines'    $metrics['routines']     { param($v) [int]$v -eq 100 }
    Test-Metric 'PROCEDUREs'      $metrics['procedures']   { param($v) [int]$v -eq 18 }
    Test-Metric 'indexes'         $metrics['indexes']      { param($v) [int]$v -ge 70 }
    Test-Metric 'triggers'        $metrics['triggers']     { param($v) [int]$v -eq 10 }
    Test-Metric 'foreign keys'    $metrics['fkeys']        { param($v) [int]$v -eq 31 }
    Test-Metric 'CHECKs'          $metrics['checks']       { param($v) [int]$v -ge 34 }
    Test-Metric 'ENUMs'           $metrics['enums']        { param($v) [int]$v -eq 6 }
    Test-Metric 'domains'         $metrics['domains']      { param($v) [int]$v -eq 2 }
    Test-Metric 'match_players >= 100000' $metrics['match_players'] { param($v) [int]$v -ge 100000 }
    Test-Metric 'matches'         $metrics['matches']      { param($v) [int]$v -ge 1 }
    Test-Metric 'users'           $metrics['users']        { param($v) [int]$v -ge 5 }
    Test-Metric 'doc_matches'     $metrics['doc_matches']  { param($v) [int]$v -ge 1 }
}

# --- 2. Права --------------------------------------------------------
Write-LogLine ''
Write-LogLine '[2] PRIVILEGES (must be 0 | 100 | 0)'
$sql = @"
select (select count(*) from information_schema.table_privileges where grantee='flux_app'),
       (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='flux_api' and has_function_privilege('flux_app',p.oid,'EXECUTE')),
       (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='flux_api' and has_function_privilege('public',p.oid,'EXECUTE'));
"@
$r = Invoke-Psql @('-h', $PgHost, '-p', $Port, '-U', $PgUser, '-d', $DbName, '-X', '-t', '-A', '-F', '|', '-c', $sql)
$vals = ($r.Output -join '').Split('|')
if ($vals.Count -lt 3) {
    Write-LogLine '  [FAIL] privileges query'
    $script:failed++
} else {
    Test-Metric 'flux_app table privileges' $vals[0] { param($v) [int]$v -eq 0 }
    Test-Metric 'flux_app EXECUTE'          $vals[1] { param($v) [int]$v -eq 100 }
    Test-Metric 'PUBLIC EXECUTE'            $vals[2] { param($v) [int]$v -eq 0 }
}

# --- 3..7. Готовые скрипты проверки ---------------------------------
Write-LogLine ''
Write-LogLine '[3] FUNCTIONAL API TEST'
Test-Script 'API smoke test: 13 checks' '10_api_smoke_test.sql'

if (-not $SkipPerf) {
    Write-LogLine ''
    Write-LogLine '[4] PERFORMANCE (EXPLAIN ANALYZE, 100000+ rows)'
    Test-Script '12_perf_tests.sql' '12_perf_tests.sql'
} else {
    Write-LogLine '[4] PERFORMANCE skipped'
}

if (-not $SkipNoSql) {
    Write-LogLine ''
    Write-LogLine '[5] SQL vs NoSQL BENCHMARK'
    Test-Script '14_nosql_benchmark.sql' '14_nosql_benchmark.sql'
} else {
    Write-LogLine '[5] NoSQL benchmark skipped'
}

Write-LogLine ''
Write-LogLine '[6] JSON IMPORT / EXPORT'
Test-Script '15_import_export.sql' '15_import_export.sql'

# --- 8. Интеграционный тест приложения ------------------------------
if (-not $SkipApp) {
    Write-LogLine ''
    Write-LogLine '[7] APPLICATION INTEGRATION TEST (47 checks)'
    $runner = Join-Path (Split-Path $scriptDir -Parent) 'Курсовой проект\Flux.SmokeTest\run_smoke.ps1'
    if (Test-Path $runner) {
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $output = & powershell -ExecutionPolicy Bypass -File $runner 2>&1 | ForEach-Object { $_.ToString() }
        $code = $LASTEXITCODE
        $ErrorActionPreference = $prev
        $output | ForEach-Object { Write-LogLine ('    ' + $_) }
        $okCount = @($output | Where-Object { $_ -match '\[OK\]' }).Count
        if ($code -eq 0 -and $okCount -ge 47) {
            Write-LogLine ("  [OK]   Application smoke: {0} checks" -f $okCount)
            $script:passed++
        } else {
            Write-LogLine ("  [FAIL] Application smoke: {0} checks, exit {1}" -f $okCount, $code)
            $script:failed++
        }
    } else {
        Write-LogLine '  [SKIP] Flux.SmokeTest runner not found'
    }
}

Write-LogLine ''
Write-LogLine "=== RESULT: passed $($script:passed), failed $($script:failed) ==="
if ($script:failed -gt 0) { exit 1 }
exit 0
