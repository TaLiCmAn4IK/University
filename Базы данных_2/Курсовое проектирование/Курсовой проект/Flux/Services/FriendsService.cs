using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Flux.Data;
using Flux.Models;
using Npgsql;

namespace Flux.Services;

public enum FriendRequestResult { Sent, AlreadyFriends, AlreadyPending, UserNotFound, SameUser }

public class LobbyInviteEventArgs : EventArgs
{
    public int InviteId { get; set; }
    public int FromUserId { get; set; }
    public string FromNickname { get; set; } = string.Empty;
    public int ToUserId { get; set; }
}

public class FriendRequestEventArgs : EventArgs
{
    public int RequestId { get; set; }
    public int FromUserId { get; set; }
    public string FromNickname { get; set; } = string.Empty;
    public int ToUserId { get; set; }
}

public interface IFriendsService
{
    void Online(int userId);
    void Offline(int userId);
    bool IsOnline(int userId);

    Task<IReadOnlyList<User>> GetFriendsAsync(int userId);
    Task<IReadOnlyList<FriendRequest>> GetIncomingRequestsAsync(int userId);
    Task<FriendRequestResult> SendFriendRequestAsync(int fromUserId, int toUserId);
    Task<bool> AcceptRequestAsync(int requestId);
    Task<bool> DeclineRequestAsync(int requestId);
    Task<bool> RemoveFriendAsync(int userA, int userB);

    void SendLobbyInvite(int fromUserId, string fromNickname, int toUserId);
    void AcceptLobbyInvite(int inviteId);
    void DeclineLobbyInvite(int inviteId);

    event EventHandler<FriendRequestEventArgs>? FriendRequestReceived;
    event EventHandler<int>? FriendRequestAnswered;
    event EventHandler<LobbyInviteEventArgs>? LobbyInviteReceived;
    event EventHandler<int>? LobbyInviteAccepted;
    event EventHandler<int>? LobbyInviteDeclined;
}

/// <summary>
/// Друзья и заявки. Дружеские связи и заявки хранятся в БД и изменяются
/// процедурами flux_api.sp_friend_request_* и flux_api.sp_friend_remove;
/// список друзей читается функцией fn_friends.
/// Приглашения в лобби здесь остаются событием UI (лобби синхронизируется PartyService).
/// </summary>
public class FriendsService : IFriendsService
{
    private readonly IFluxApi _api;
    private readonly ConcurrentDictionary<int, byte> _online = new();
    private readonly ConcurrentDictionary<int, LobbyInviteEventArgs> _lobbyInvites = new();
    private int _nextInviteId = 1;

    public FriendsService(IFluxApi api) => _api = api;

    public void Online(int userId) => _online[userId] = 1;
    public void Offline(int userId) => _online.TryRemove(userId, out _);
    public bool IsOnline(int userId) => _online.ContainsKey(userId);

    public event EventHandler<FriendRequestEventArgs>? FriendRequestReceived;
    public event EventHandler<int>? FriendRequestAnswered;
    public event EventHandler<LobbyInviteEventArgs>? LobbyInviteReceived;
    public event EventHandler<int>? LobbyInviteAccepted;
    public event EventHandler<int>? LobbyInviteDeclined;

    public async Task<IReadOnlyList<User>> GetFriendsAsync(int userId)
    {
        var rows = await _api.FriendsAsync(userId);
        return rows.Select(r => new User
        {
            Id = r.UserId,
            Nickname = r.Nickname,
            EloCS2 = r.EloCs2,
            EloChess = r.EloChess
        }).ToList();
    }

    public async Task<IReadOnlyList<FriendRequest>> GetIncomingRequestsAsync(int userId)
    {
        var rows = await _api.IncomingFriendRequestsAsync(userId);
        return rows.Select(r => new FriendRequest
        {
            Id = (int)r.RequestId,
            FromUserId = r.FromUserId,
            ToUserId = userId,
            Status = FriendRequestStatus.Pending,
            CreatedAt = r.CreatedAt,
            FromUser = new User
            {
                Id = r.FromUserId,
                Nickname = r.FromNickname,
                EloCS2 = r.FromEloCs2
            }
        }).ToList();
    }

    public async Task<FriendRequestResult> SendFriendRequestAsync(int fromUserId, int toUserId)
    {
        if (fromUserId == toUserId) return FriendRequestResult.SameUser;

        var toUser = await _api.GetUserAsync(toUserId);
        if (toUser == null) return FriendRequestResult.UserNotFound;

        if (await _api.AreFriendsAsync(fromUserId, toUserId))
            return FriendRequestResult.AlreadyFriends;

        long? requestId;
        try
        {
            // Процедура отклоняет повторную заявку (возвращает NULL)
            requestId = await _api.SendFriendRequestAsync(fromUserId, toUserId);
        }
        catch (PostgresException ex) when (ex.SqlState == "23505")
        {
            return FriendRequestResult.AlreadyFriends;
        }

        if (requestId == null) return FriendRequestResult.AlreadyPending;

        var fromUser = await _api.GetUserAsync(fromUserId);

        FriendRequestReceived?.Invoke(this, new FriendRequestEventArgs
        {
            RequestId = (int)requestId.Value,
            FromUserId = fromUserId,
            FromNickname = fromUser?.Nickname ?? string.Empty,
            ToUserId = toUserId
        });
        return FriendRequestResult.Sent;
    }

    public async Task<bool> AcceptRequestAsync(int requestId)
    {
        var req = await _api.FriendRequestGetAsync(requestId);
        if (req == null || req.Status != "pending") return false;

        await _api.RespondFriendRequestAsync(requestId, req.ToUserId, true);
        FriendRequestAnswered?.Invoke(this, requestId);
        return true;
    }

    public async Task<bool> DeclineRequestAsync(int requestId)
    {
        var req = await _api.FriendRequestGetAsync(requestId);
        if (req == null || req.Status != "pending") return false;

        await _api.RespondFriendRequestAsync(requestId, req.ToUserId, false);
        FriendRequestAnswered?.Invoke(this, requestId);
        return true;
    }

    public async Task<bool> RemoveFriendAsync(int userA, int userB)
    {
        if (!await _api.AreFriendsAsync(userA, userB)) return false;
        await _api.RemoveFriendAsync(userA, userB);
        return true;
    }

    public void SendLobbyInvite(int fromUserId, string fromNickname, int toUserId)
    {
        if (!IsOnline(toUserId)) return;
        var inv = new LobbyInviteEventArgs
        {
            InviteId = System.Threading.Interlocked.Increment(ref _nextInviteId),
            FromUserId = fromUserId,
            FromNickname = fromNickname,
            ToUserId = toUserId
        };
        _lobbyInvites[inv.InviteId] = inv;
        LobbyInviteReceived?.Invoke(this, inv);
    }

    public void AcceptLobbyInvite(int inviteId)
    {
        if (_lobbyInvites.TryRemove(inviteId, out _))
            LobbyInviteAccepted?.Invoke(this, inviteId);
    }

    public void DeclineLobbyInvite(int inviteId)
    {
        if (_lobbyInvites.TryRemove(inviteId, out _))
            LobbyInviteDeclined?.Invoke(this, inviteId);
    }
}
