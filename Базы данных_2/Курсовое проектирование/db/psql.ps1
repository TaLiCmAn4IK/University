# =====================================================================
#  psql.ps1 - запуск psql с правильной кодировкой вывода.
#
#  Проблема: на русской Windows psql печатает свои служебные сообщения
#  (\timing, "(1 строка)", NOTICE) в системной кодировке CP1251, а
#  PowerShell 5.1 читает их как UTF-8 — получаются «ромбики с ?».
#
#  Решение: включаем C-локаль для служебных сообщений psql (они станут
#  ASCII: "Time: ... ms", "(1 row)") и UTF-8 для потока вывода PowerShell.
#  Русский текст из самих SQL-файлов (\echo, RAISE NOTICE из БД) остаётся
#  нормальным, потому что он уже в UTF-8.
#
#  Использование:
#      .\psql.ps1                         - войти в psql
#      .\psql.ps1 -f 12_perf_tests.sql    - выполнить скрипт
#      .\psql.ps1 -c "select 1;"          - выполнить команду
# =====================================================================
[CmdletBinding()]
param(
    [string]$DbName = 'flux_tournament',
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$PsqlArgs
)

$ErrorActionPreference = 'Stop'

try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
try { $OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$env:LC_ALL = 'C'
$env:LANG = 'C'
$env:PGCLIENTENCODING = 'UTF8'
if (-not $env:PGPASSWORD) { $env:PGPASSWORD = 'postgres' }

# Если передан -f с путём, содержащим кириллицу, psql напечатает этот путь
# в своих сообщениях «ромбиками». Заходим в каталог файла и передаём psql
# только имя файла — тогда префикс сообщений будет ASCII.
$psqlArgs = @($PsqlArgs)
$pushed = $false
$idx = [Array]::IndexOf($psqlArgs, '-f')
if ($idx -ge 0 -and ($idx + 1) -lt $psqlArgs.Count) {
    $candidate = $psqlArgs[$idx + 1]
    if (Test-Path -LiteralPath $candidate) {
        $full = (Resolve-Path -LiteralPath $candidate).Path
        $dir  = Split-Path -Path $full -Parent
        $leaf = Split-Path -Path $full -Leaf
        $psqlArgs[$idx + 1] = $leaf
        Push-Location -LiteralPath $dir
        $pushed = $true
    }
}

try {
    & psql -U postgres -d $DbName @psqlArgs
    $code = $LASTEXITCODE
}
finally {
    if ($pushed) { Pop-Location }
}
exit $code
