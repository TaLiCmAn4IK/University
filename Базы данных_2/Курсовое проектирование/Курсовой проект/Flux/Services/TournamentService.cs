using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Flux.Data;
using Flux.Models;

namespace Flux.Services;

public interface ITournamentService
{
    Task<Tournament> CreateAsync(string name, GameType game, int maxPlayers, int durationMinutes, int creatorId);
    Task<bool> JoinAsync(int tournamentId, int userId);
    Task<bool> LeaveAsync(int tournamentId, int userId);
    Task<bool> CancelAsync(int tournamentId, int actorId);
    Task<List<Tournament>> GetAllAsync();

    void StartAutoRunner();
    void StopAutoRunner();
}

/// <summary>
/// Турниры. Все операции изменения выполняются процедурами схемы flux_api;
/// автозавершение турниров с истёкшей регистрацией — процедурой
/// sp_tournaments_expire (она же выбирает победителя случайным образом).
/// </summary>
public class TournamentService : ITournamentService, IDisposable
{
    private readonly IFluxApi _api;
    private CancellationTokenSource? _cts;

    public TournamentService(IFluxApi api) => _api = api;

    public async Task<Tournament> CreateAsync(string name, GameType game, int maxPlayers, int durationMinutes, int creatorId)
    {
        if (maxPlayers < 2) maxPlayers = 2;
        if (durationMinutes < 1) durationMinutes = 1;

        var id = await _api.CreateTournamentAsync(creatorId, name, game, maxPlayers, durationMinutes);
        var row = await _api.TournamentAsync(id);

        return row == null
            ? new Tournament { Id = (int)id, Name = name, GameType = game, MaxPlayers = maxPlayers }
            : ToModel(row);
    }

    public Task<bool> JoinAsync(int tournamentId, int userId) =>
        _api.JoinTournamentAsync(tournamentId, userId);

    public Task<bool> LeaveAsync(int tournamentId, int userId) =>
        _api.LeaveTournamentAsync(tournamentId, userId);

    public async Task<bool> CancelAsync(int tournamentId, int actorId)
    {
        try
        {
            // отмена доступна администратору; роль действующего пользователя
            // проверяет сама процедура sp_tournament_cancel
            await _api.CancelTournamentAsync(actorId, tournamentId);
            return true;
        }
        catch
        {
            return false;
        }
    }

    public async Task<List<Tournament>> GetAllAsync()
    {
        var rows = await _api.TournamentsAsync(null);
        return rows.Where(r => r.Status != "cancelled")
                   .Select(ToModel)
                   .OrderByDescending(t => t.CreatedAt)
                   .ToList();
    }

    public void StartAutoRunner()
    {
        StopAutoRunner();
        _cts = new CancellationTokenSource();
        _ = RunLoopAsync(_cts.Token);
    }

    public void StopAutoRunner()
    {
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = null;
    }

    public void Dispose() => StopAutoRunner();

    private async Task RunLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try { await _api.ExpireTournamentsAsync(); } catch { }
            try { await Task.Delay(TimeSpan.FromSeconds(3), ct); }
            catch (TaskCanceledException) { break; }
        }
    }

    private static Tournament ToModel(TournamentRow r)
    {
        var participants = new List<TournamentParticipant>();
        if (!string.IsNullOrWhiteSpace(r.ParticipantsJson))
        {
            try
            {
                using var doc = JsonDocument.Parse(r.ParticipantsJson);
                foreach (var e in doc.RootElement.EnumerateArray())
                {
                    var userId = e.TryGetProperty("userId", out var u) ? u.GetInt32() : 0;
                    var nick = e.TryGetProperty("nickname", out var n) && n.ValueKind != JsonValueKind.Null
                        ? n.GetString() ?? string.Empty : string.Empty;
                    participants.Add(new TournamentParticipant
                    {
                        TournamentId = (int)r.TournamentId,
                        UserId = userId,
                        JoinedAt = e.TryGetProperty("joinedAt", out var j) ? j.GetDateTime() : default,
                        User = new User { Id = userId, Nickname = nick }
                    });
                }
            }
            catch { /* некорректный JSON состава — показываем без участников */ }
        }

        return new Tournament
        {
            Id = (int)r.TournamentId,
            Name = r.Name,
            GameType = ApiCodes.ToGame(r.GameCode),
            MaxPlayers = r.MaxPlayers,
            Status = r.Status switch
            {
                "finished"  => TournamentStatus.Finished,
                "cancelled" => TournamentStatus.Cancelled,
                _           => TournamentStatus.Registration
            },
            Creator = new User { Nickname = r.CreatorNickname },
            Winner = r.WinnerNickname == null ? null : new User { Nickname = r.WinnerNickname },
            EndTime = r.EndTime,
            FinishedAt = r.FinishedAt,
            Participants = participants
        };
    }
}
