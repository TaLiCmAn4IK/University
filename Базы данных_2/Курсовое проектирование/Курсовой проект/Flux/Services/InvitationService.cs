using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Flux.Data;
using Flux.Models;

namespace Flux.Services;

public class InvitationReceivedEventArgs : EventArgs
{
    public int InvitationId { get; init; }
    public int FromUserId { get; init; }
    public string FromNickname { get; init; } = string.Empty;
    public GameType GameType { get; init; }
}

public class InvitationAcceptedEventArgs : EventArgs
{
    public int InvitationId { get; init; }
    public int FromUserId { get; init; }
    public int ToUserId { get; init; }
    public string ToNickname { get; init; } = string.Empty;
}

public interface IInvitationService
{
    event EventHandler<InvitationReceivedEventArgs>? InvitationReceived;
    event EventHandler<InvitationAcceptedEventArgs>? InvitationAccepted;

    void Start(int userId);
    void Stop();

    Task<int> SendAsync(int fromUserId, int toUserId, GameType gameType);
    Task AcceptAsync(int invitationId);
    Task DeclineAsync(int invitationId);
    Task CancelAsync(int invitationId);
    Task ExpireOldAsync();
}

/// <summary>
/// Приглашения в лобби. Хранятся в БД (flux.lobby_invitations), живут две минуты;
/// клиент раз в две секунды опрашивает flux_api.fn_incoming_invitations и
/// flux_api.fn_accepted_invitations.
/// </summary>
public class InvitationService : IInvitationService, IDisposable
{
    private readonly IFluxApi _api;
    private CancellationTokenSource? _cts;
    private int _userId;
    private readonly HashSet<int> _seenIncoming = new();
    private readonly HashSet<int> _seenAccepted = new();

    public event EventHandler<InvitationReceivedEventArgs>? InvitationReceived;
    public event EventHandler<InvitationAcceptedEventArgs>? InvitationAccepted;

    public InvitationService(IFluxApi api) => _api = api;

    public void Start(int userId)
    {
        Stop();
        _userId = userId;
        _seenIncoming.Clear();
        _seenAccepted.Clear();
        _cts = new CancellationTokenSource();
        _ = PollLoopAsync(_cts.Token);
    }

    public void Stop()
    {
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = null;
        _userId = 0;
    }

    public void Dispose() => Stop();

    private async Task PollLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try { await PollOnceAsync(); }
            catch { }

            try { await Task.Delay(TimeSpan.FromSeconds(2), ct); }
            catch (TaskCanceledException) { break; }
        }
    }

    private async Task PollOnceAsync()
    {
        if (_userId == 0) return;

        var incoming = await _api.IncomingInvitationsAsync(_userId);
        foreach (var inv in incoming)
        {
            var id = (int)inv.InvitationId;
            if (_seenIncoming.Add(id))
            {
                InvitationReceived?.Invoke(this, new InvitationReceivedEventArgs
                {
                    InvitationId = id,
                    FromUserId = inv.FromUserId,
                    FromNickname = string.IsNullOrEmpty(inv.FromNickname) ? "?" : inv.FromNickname,
                    GameType = ApiCodes.ToGame(inv.GameCode)
                });
            }
        }

        var accepted = await _api.AcceptedInvitationsAsync(_userId);
        foreach (var inv in accepted)
        {
            var id = (int)inv.InvitationId;
            if (_seenAccepted.Add(id))
            {
                InvitationAccepted?.Invoke(this, new InvitationAcceptedEventArgs
                {
                    InvitationId = id,
                    FromUserId = _userId,
                    ToUserId = inv.ToUserId,
                    ToNickname = string.IsNullOrEmpty(inv.ToNickname) ? "?" : inv.ToNickname
                });
            }
        }
    }

    public async Task<int> SendAsync(int fromUserId, int toUserId, GameType gameType)
    {
        // Процедура сама снимает прежние активные приглашения этой пары
        var id = await _api.InviteToLobbyAsync(fromUserId, toUserId, gameType, null, 120);
        return (int)id;
    }

    public async Task AcceptAsync(int invitationId)
    {
        var inv = await _api.InvitationGetAsync(invitationId);
        if (inv == null) return;
        await _api.RespondInvitationAsync(invitationId, inv.ToUserId, true);
    }

    public async Task DeclineAsync(int invitationId)
    {
        var inv = await _api.InvitationGetAsync(invitationId);
        if (inv == null) return;
        await _api.RespondInvitationAsync(invitationId, inv.ToUserId, false);
    }

    public async Task CancelAsync(int invitationId)
    {
        var inv = await _api.InvitationGetAsync(invitationId);
        if (inv == null) return;
        await _api.CancelInvitationAsync(invitationId, inv.FromUserId);
    }

    public Task ExpireOldAsync() => _api.ExpireInvitationsAsync();
}
