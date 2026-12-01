using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Npgsql;
using NpgsqlTypes;

namespace Flux.Data;

/// <summary>
/// Низкоуровневый доступ к PostgreSQL.
///
/// ВАЖНО: это единственное место в приложении, где создаются команды SQL.
/// Все запросы представляют собой вызовы функций и процедур схемы flux_api —
/// прямых SELECT/INSERT/UPDATE/DELETE к таблицам приложение не выполняет,
/// что и требует задание на курсовой проект.
/// </summary>
public sealed class PgDatabase : IDisposable
{
    private readonly NpgsqlDataSource _dataSource;

    public PgDatabase(string connectionString)
    {
        var builder = new NpgsqlDataSourceBuilder(connectionString);
        // Тайм-ауты заданы на стороне сервера (ALTER ROLE flux_app ...)
        builder.ConnectionStringBuilder.Timeout = 15;
        builder.ConnectionStringBuilder.CommandTimeout = 30;
        builder.ConnectionStringBuilder.Pooling = true;
        builder.ConnectionStringBuilder.MaxPoolSize = 20;
        _dataSource = builder.Build();
    }

    public NpgsqlDataSource DataSource => _dataSource;

    /// <summary>Выполнить запрос и преобразовать каждую строку в объект.</summary>
    public async Task<List<T>> QueryAsync<T>(
        string sql,
        Func<NpgsqlDataReader, T> map,
        CancellationToken ct = default,
        params NpgsqlParameter[] parameters)
    {
        await using var cmd = CreateCommand(sql, parameters);
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        var result = new List<T>();
        while (await reader.ReadAsync(ct))
            result.Add(map(reader));
        return result;
    }

    /// <summary>Выполнить запрос и вернуть первое значение первого столбца.</summary>
    public async Task<T?> ScalarAsync<T>(
        string sql,
        CancellationToken ct = default,
        params NpgsqlParameter[] parameters)
    {
        await using var cmd = CreateCommand(sql, parameters);
        var value = await cmd.ExecuteScalarAsync(ct);
        if (value is null || value is DBNull) return default;
        return (T)Convert.ChangeType(value, typeof(T));
    }

    /// <summary>Выполнить команду без результата.</summary>
    public async Task ExecuteAsync(
        string sql,
        CancellationToken ct = default,
        params NpgsqlParameter[] parameters)
    {
        await using var cmd = CreateCommand(sql, parameters);
        await cmd.ExecuteNonQueryAsync(ct);
    }

    /// <summary>Проверка соединения с БД (используется при старте приложения).</summary>
    public async Task<bool> CanConnectAsync(CancellationToken ct = default)
    {
        try
        {
            await ExecuteAsync("SELECT 1", ct);
            return true;
        }
        catch
        {
            return false;
        }
    }

    private NpgsqlCommand CreateCommand(string sql, NpgsqlParameter[] parameters)
    {
        var cmd = _dataSource.CreateCommand(sql);
        if (parameters.Length > 0)
            cmd.Parameters.AddRange(parameters);
        return cmd;
    }

    public void Dispose() => _dataSource.Dispose();

    // ------------------------------------------------------------------
    //  Фабрики параметров: типы задаются явно, чтобы NULL передавался
    //  корректно (без этого PostgreSQL не может определить тип параметра).
    // ------------------------------------------------------------------
    public static NpgsqlParameter PText(string name, string? value)
        => new(name, NpgsqlDbType.Text) { Value = (object?)value ?? DBNull.Value };

    public static NpgsqlParameter PBigint(string name, long? value)
        => new(name, NpgsqlDbType.Bigint) { Value = (object?)value ?? DBNull.Value };

    public static NpgsqlParameter PInt(string name, int? value)
        => new(name, NpgsqlDbType.Integer) { Value = (object?)value ?? DBNull.Value };

    public static NpgsqlParameter PSmallint(string name, short? value)
        => new(name, NpgsqlDbType.Smallint) { Value = (object?)value ?? DBNull.Value };

    public static NpgsqlParameter PBool(string name, bool? value)
        => new(name, NpgsqlDbType.Boolean) { Value = (object?)value ?? DBNull.Value };

    public static NpgsqlParameter PJson(string name, string? json)
        => new(name, NpgsqlDbType.Jsonb) { Value = (object?)json ?? "{}" };

    public static NpgsqlParameter PUuid(string name, Guid? value)
        => new(name, NpgsqlDbType.Uuid) { Value = (object?)value ?? DBNull.Value };

    public static NpgsqlParameter PTimestamp(string name, DateTime? value)
        => new(name, NpgsqlDbType.TimestampTz)
           { Value = value.HasValue ? value.Value.ToUniversalTime() : DBNull.Value };

    public static NpgsqlParameter PBytea(string name, byte[]? value)
        => new(name, NpgsqlDbType.Bytea) { Value = (object?)value ?? DBNull.Value };

    public static NpgsqlParameter PBigintArray(string name, long[] values)
        => new(name, NpgsqlDbType.Array | NpgsqlDbType.Bigint) { Value = values };
}
