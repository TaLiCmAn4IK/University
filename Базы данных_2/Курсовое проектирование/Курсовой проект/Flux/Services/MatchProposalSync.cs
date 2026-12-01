using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Flux.Data;
using Flux.Models;

namespace Flux.Services;

public class ProposalSnapshot
{
    public int PendingMatchId { get; set; }
    public GameType GameType { get; set; }
    public List<int> Team1 { get; set; } = new();
    public List<int> Team2 { get; set; } = new();
    public List<int> RealUserIds { get; set; } = new();
    public string OwnerToken { get; set; } = string.Empty;
}

public class IncomingProposalEventArgs : EventArgs
{
    public int PendingMatchId { get; init; }
    public GameType GameType { get; init; }
    public List<User> Team1 { get; init; } = new();
    public List<User> Team2 { get; init; } = new();
    public List<int> RealUserIds { get; init; } = new();
    public string OwnerToken { get; init; } = string.Empty;
}

public class ProposalProgressEventArgs : EventArgs
{
    public int PendingMatchId { get; init; }
    public int Accepted { get; init; }
    public int Total { get; init; }
}

public interface IMatchProposalSync
{
    string MyToken { get; }

    event EventHandler<IncomingProposalEventArgs>? IncomingProposal;
    event EventHandler<ProposalProgressEventArgs>? ProgressChanged;
    event EventHandler<IncomingProposalEventArgs>? ProposalConfirmed;
    event EventHandler<int>? ProposalCancelled;

    void Start(int userId);
    void Stop();

    /// <summary>Публикует предложение матча в БД; возвращает идентификатор предложения.</summary>
    Task<int> PublishProposalAsync(ProposalSnapshot snapshot, IReadOnlyCollection<int> botUserIds);

    Task AcceptAsync(int pendingMatchId, int userId);
    Task DeclineAsync(int pendingMatchId, int userId);

    Task CleanupAsync(int pendingMatchId);
}

/// <summary>
/// Синхронизация окна готовности между клиентами.
///
/// Предложение матча и ответы игроков хранятся в БД (flux.match_proposals и
/// flux.match_acks), поэтому несколько экземпляров приложения видят одно и то же
/// состояние. Клиент раз в секунду опрашивает flux_api.fn_proposals_for_user.
/// </summary>
public class MatchProposalSync : IMatchProposalSync, IDisposable
{
    private readonly IFluxApi _api;
    private CancellationTokenSource? _cts;
    private int _userId;
    private readonly HashSet<int> _seenIncoming = new();
    private readonly HashSet<int> _seenConfirmed = new();
    private readonly HashSet<int> _seenCancelled = new();
    private readonly Dictionary<int, int> _lastAcceptedCount = new();

    public string MyToken { get; } = Guid.NewGuid().ToString("N");

    public event EventHandler<IncomingProposalEventArgs>? IncomingProposal;
    public event EventHandler<ProposalProgressEventArgs>? ProgressChanged;
    public event EventHandler<IncomingProposalEventArgs>? ProposalConfirmed;
    public event EventHandler<int>? ProposalCancelled;

    public MatchProposalSync(IFluxApi api) => _api = api;

    public void Start(int userId)
    {
        Stop();
        _userId = userId;
        _seenIncoming.Clear();
        _seenConfirmed.Clear();
        _seenCancelled.Clear();
        _lastAcceptedCount.Clear();
        _cts = new CancellationTokenSource();
        _ = PollLoopAsync(_cts.Token);
    }

    public void Stop()
    {
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = null;
    }

    public void Dispose() => Stop();

    private async Task PollLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try { await PollOnceAsync(); }
            catch { }
            try { await Task.Delay(TimeSpan.FromSeconds(1.0), ct); }
            catch (TaskCanceledException) { break; }
        }
    }

    // ------------------------------------------------------------------
    //  Разбор jsonb-ответа fn_proposals_for_user
    // ------------------------------------------------------------------
    private sealed record ProposalState(
        int Id, string GameCode, string Status, string ProposalJson,
        string MyStatus, int Accepted, int Total, int Declined);

    private static List<ProposalState> ParseStates(string? json, int userId)
    {
        var result = new List<ProposalState>();
        if (string.IsNullOrWhiteSpace(json)) return result;

        using var doc = JsonDocument.Parse(json);
        foreach (var e in doc.RootElement.EnumerateArray())
        {
            if (!e.TryGetProperty("proposalId", out var pid)) continue;

            var accepted = e.TryGetProperty("acceptedCount", out var ac) ? ac.GetInt32() : 0;
            var status = e.TryGetProperty("status", out var st) ? st.GetString() ?? "" : "";
            var proposalJson = e.TryGetProperty("proposal", out var pj)
                ? (pj.ValueKind == JsonValueKind.String ? pj.GetString() : pj.GetRawText())
                : "{}";

            var myStatus = "";
            var total = 0;
            var declined = 0;
            if (e.TryGetProperty("acks", out var acks) && acks.ValueKind == JsonValueKind.Array)
            {
                foreach (var a in acks.EnumerateArray())
                {
                    total++;
                    var st2 = a.TryGetProperty("status", out var s) ? s.GetString() : null;
                    if (st2 == "declined") declined++;
                    if (a.TryGetProperty("userId", out var u) && u.GetInt32() == userId)
                        myStatus = st2 ?? "";
                }
            }

            result.Add(new ProposalState(
                pid.GetInt32(), "", status, proposalJson ?? "{}", myStatus, accepted, total, declined));
        }
        return result;
    }

    private async Task PollOnceAsync()
    {
        if (_userId == 0) return;

        // уборка отработавших предложений
        try { await _api.CleanupProposalsAsync(120); } catch { }

        var json = await _api.ProposalsForUserAsync(_userId);
        var states = ParseStates(json, _userId);

        var liveSet = states.Select(s => s.Id).ToHashSet();

        foreach (var st in states)
        {
            if (_seenCancelled.Contains(st.Id) || _seenConfirmed.Contains(st.Id)) continue;

            if (st.Declined > 0)
            {
                _seenCancelled.Add(st.Id);
                ProposalCancelled?.Invoke(this, st.Id);
                continue;
            }

            if (st.Total > 0 && st.Accepted == st.Total)
            {
                _seenConfirmed.Add(st.Id);
                var args = await BuildIncomingAsync(st.Id, st.ProposalJson);
                if (args != null) ProposalConfirmed?.Invoke(this, args);
                continue;
            }

            if (st.MyStatus == "pending" && _seenIncoming.Add(st.Id))
            {
                var args = await BuildIncomingAsync(st.Id, st.ProposalJson);
                if (args != null) IncomingProposal?.Invoke(this, args);
            }

            if (!_lastAcceptedCount.TryGetValue(st.Id, out var prev) || prev != st.Accepted)
            {
                _lastAcceptedCount[st.Id] = st.Accepted;
                ProgressChanged?.Invoke(this, new ProposalProgressEventArgs
                {
                    PendingMatchId = st.Id,
                    Accepted = st.Accepted,
                    Total = st.Total
                });
            }
        }

        // предложение исчезло из БД (истекло или удалено) — считаем отменённым
        foreach (var pid in _seenIncoming.ToList())
        {
            if (_seenConfirmed.Contains(pid) || _seenCancelled.Contains(pid)) continue;
            if (!liveSet.Contains(pid))
            {
                _seenCancelled.Add(pid);
                ProposalCancelled?.Invoke(this, pid);
            }
        }
    }

    private async Task<IncomingProposalEventArgs?> BuildIncomingAsync(int pendingMatchId, string proposalJson)
    {
        ProposalSnapshot? snap;
        try { snap = JsonSerializer.Deserialize<ProposalSnapshot>(proposalJson); }
        catch { return null; }
        if (snap == null) return null;

        var allIds = snap.Team1.Concat(snap.Team2).Distinct().ToList();
        var rows = await _api.GetUsersByIdsAsync(allIds);
        User Get(int id)
        {
            var r = rows.FirstOrDefault(x => x.UserId == id);
            return r == null ? new User { Id = id, Nickname = "?" } : FluxApi.ToUser(r);
        }

        return new IncomingProposalEventArgs
        {
            PendingMatchId = pendingMatchId,
            GameType = snap.GameType,
            Team1 = snap.Team1.Select(Get).ToList(),
            Team2 = snap.Team2.Select(Get).ToList(),
            RealUserIds = snap.RealUserIds ?? new List<int>(),
            OwnerToken = snap.OwnerToken
        };
    }

    public async Task<int> PublishProposalAsync(ProposalSnapshot snapshot, IReadOnlyCollection<int> botUserIds)
    {
        var allIds = snapshot.Team1.Concat(snapshot.Team2).Distinct().ToList();
        var creator = snapshot.RealUserIds.FirstOrDefault();
        if (creator == 0) creator = allIds[0];

        // Снимок создаётся до вставки, поэтому идентификатор предложения
        // в него записывается после — процедурой sp_proposal_set_snapshot.
        var json = JsonSerializer.Serialize(snapshot);
        var proposalId = await _api.CreateProposalAsync(creator, snapshot.GameType, allIds, json, 30);

        snapshot.PendingMatchId = (int)proposalId;
        await _api.SetProposalSnapshotAsync(proposalId, JsonSerializer.Serialize(snapshot));

        return (int)proposalId;
    }

    public Task AcceptAsync(int pendingMatchId, int userId) =>
        _api.RespondProposalAsync(pendingMatchId, userId, true);

    public Task DeclineAsync(int pendingMatchId, int userId) =>
        _api.RespondProposalAsync(pendingMatchId, userId, false);

    public Task CleanupAsync(int pendingMatchId) => _api.DeleteProposalAsync(pendingMatchId);
}
