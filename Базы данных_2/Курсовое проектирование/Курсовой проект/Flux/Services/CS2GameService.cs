using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;
using Flux.Data;
using Flux.DTOs;
using Flux.Models;
using Microsoft.Extensions.Logging;

namespace Flux.Services;

public interface ICS2GameService
{
    IReadOnlyList<string> MapPool { get; }
    IReadOnlyList<string> ServerPool { get; }
    Task<Match> SimulateAndSaveAsync(List<User> team1, List<User> team2, string map, string server,
        int mapPickerTeam, int serverPickerTeam, int? sourcePendingMatchId = null);
}

/// <summary>
/// Имитация и сохранение матча CS2.
///
/// Симуляция статистики выполняется на клиенте (это игровая логика),
/// а расчёт рейтинга Elo, запись матча и обновление таблицы рейтингов —
/// в БД, одной операцией flux_api.sp_match_add. Поэтому после сохранения
/// рейтинги заново читаются из БД, а не пересчитываются здесь.
/// </summary>
public class CS2GameService : ICS2GameService
{
    private readonly IFluxApi _api;
    private readonly IRatingService _rating;
    private readonly ILogger<CS2GameService> _logger;
    private readonly Random _rng = new();

    public IReadOnlyList<string> MapPool { get; } =
        new[] { "Mirage", "Inferno", "Dust2", "Nuke", "Ancient", "Vertigo" };
    public IReadOnlyList<string> ServerPool { get; } =
        new[] { "EU East", "EU West", "Stockholm", "Frankfurt" };

    public CS2GameService(IFluxApi api, IRatingService rating, ILogger<CS2GameService> logger)
    {
        _api = api;
        _rating = rating;
        _logger = logger;
    }

    public async Task<Match> SimulateAndSaveAsync(List<User> team1, List<User> team2, string map, string server,
        int mapPickerTeam, int serverPickerTeam, int? sourcePendingMatchId = null)
    {
        // Актуальные рейтинги участников — из БД
        var ids = team1.Select(u => u.Id).Concat(team2.Select(u => u.Id)).ToList();
        var users = await _api.GetUsersByIdsAsync(ids);
        var t1 = team1.Select(u => users.FirstOrDefault(x => x.UserId == u.Id))
                      .Where(u => u != null).Select(u => u!).ToList();
        var t2 = team2.Select(u => users.FirstOrDefault(x => x.UserId == u.Id))
                      .Where(u => u != null).Select(u => u!).ToList();

        int elo1 = (int)t1.Average(u => u.EloCs2);
        int elo2 = (int)t2.Average(u => u.EloCs2);
        double exp1 = _rating.ExpectedScore(elo1, elo2);
        double winProb1 = Math.Clamp(0.3 + 0.4 * exp1 + 0.15 * (exp1 - 0.5), 0.25, 0.85);
        bool team1Wins = _rng.NextDouble() < winProb1;

        int winnerScore = 13;
        int loserScore;
        if (_rng.NextDouble() < 0.25)
        {
            winnerScore = 16;
            loserScore = _rng.Next(12, 15);
        }
        else
        {
            double closeness = 1 - Math.Abs(exp1 - 0.5) * 2;
            int max = closeness > 0.6 ? 11 : 9;
            loserScore = _rng.Next(0, max + 1);
        }

        int scoreT1 = team1Wins ? winnerScore : loserScore;
        int scoreT2 = team1Wins ? loserScore : winnerScore;
        int totalRounds = scoreT1 + scoreT2;

        var details = new CS2MatchDetails
        {
            Map = map,
            Server = server,
            ScoreTeam1 = scoreT1,
            ScoreTeam2 = scoreT2,
            PickerTeam = mapPickerTeam,
            ServerPickerTeam = serverPickerTeam
        };

        var t1Rows = BuildPlayerRows(t1, TeamSide.Team1, team1Wins, totalRounds);
        var t2Rows = BuildPlayerRows(t2, TeamSide.Team2, !team1Wins, totalRounds);

        var players = new List<MatchPlayerInput>(t1Rows.Count + t2Rows.Count);
        players.AddRange(t1Rows.Select(r => new MatchPlayerInput(
            r.User.UserId, (int)TeamSide.Team1, team1Wins,
            r.Kills, r.Deaths, r.Assists, r.Headshots,
            (decimal)r.Adr, (decimal)r.Hltv)));
        players.AddRange(t2Rows.Select(r => new MatchPlayerInput(
            r.User.UserId, (int)TeamSide.Team2, !team1Wins,
            r.Kills, r.Deaths, r.Assists, r.Headshots,
            (decimal)r.Adr, (decimal)r.Hltv)));

        int winnerId = team1Wins ? t1[0].UserId : t2[0].UserId;

        // Один вызов процедуры: матч + статистика + рейтинги + очистка очереди
        var matchId = await _api.AddMatchAsync(
            t1[0].UserId, GameType.CS2, false, winnerId,
            JsonSerializer.Serialize(details), players,
            proposalId: sourcePendingMatchId);

        // Рейтинги после матча читаем из БД (их посчитала БД)
        var after = await _api.GetUsersByIdsAsync(ids);
        foreach (var u in team1.Concat(team2))
        {
            var fresh = after.FirstOrDefault(x => x.UserId == u.Id);
            if (fresh != null) u.EloCS2 = fresh.EloCs2;
        }

        _logger.LogInformation("CS2 match {Id} {S1}:{S2} on {Map}", matchId, scoreT1, scoreT2, map);

        return new Match
        {
            Id = (int)matchId,
            GameType = GameType.CS2,
            IsDraw = false,
            WinnerId = winnerId,
            MatchDate = DateTime.UtcNow,
            SourcePendingMatchId = sourcePendingMatchId,
            ResultDetails = JsonSerializer.Serialize(details)
        };
    }

    private sealed class PlayerStatRow
    {
        public UserShortRow User = null!;
        public TeamSide Side;
        public int Kills, Deaths, Assists, Headshots;
        public double Adr;
        public double Hltv;
        public double KD => Deaths == 0 ? Kills : (double)Kills / Deaths;
    }

    private List<PlayerStatRow> BuildPlayerRows(List<UserShortRow> team, TeamSide side, bool winners, int totalRounds)
    {
        var rows = new List<PlayerStatRow>(team.Count);
        foreach (var u in team)
        {
            double kd = winners
                ? 1.2 + _rng.NextDouble() * 0.4
                : 0.55 + _rng.NextDouble() * 0.35;

            int kills = (int)Math.Round(totalRounds * (winners ? 0.7 : 0.55) * (0.85 + _rng.NextDouble() * 0.3));
            int deaths = kd > 0 ? (int)Math.Round(kills / kd) : totalRounds;
            deaths = Math.Max(1, Math.Min(deaths, totalRounds + 5));
            int assists = (int)Math.Round(kills * (0.2 + _rng.NextDouble() * 0.3));
            int headshots = (int)Math.Round(kills * (0.35 + _rng.NextDouble() * 0.30));
            double adr = winners ? 80 + _rng.NextDouble() * 30 : 55 + _rng.NextDouble() * 25;
            double hltv = winners ? 1.05 + _rng.NextDouble() * 0.30 : 0.75 + _rng.NextDouble() * 0.25;

            rows.Add(new PlayerStatRow
            {
                User = u,
                Side = side,
                Kills = kills,
                Deaths = deaths,
                Assists = assists,
                Headshots = headshots,
                Adr = Math.Round(adr, 1),
                Hltv = Math.Round(hltv, 2)
            });
        }
        return rows;
    }
}
