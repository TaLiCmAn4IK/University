using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using CommunityToolkit.Mvvm.ComponentModel;
using Flux.Data;
using Flux.Models;

namespace Flux.Infrastructure;

public class Party : ObservableObject
{
    private readonly List<User> _members = new();

    public IReadOnlyList<User> Members => _members;
    public int Count => _members.Count;

    public event EventHandler? Changed;

    private static bool SameAvatar(byte[]? a, byte[]? b)
    {
        if (ReferenceEquals(a, b)) return true;
        if (a == null || b == null) return false;
        return a.AsSpan().SequenceEqual(b);
    }

    public void Replace(IEnumerable<User> members)
    {
        var list = members.ToList();
        if (list.Count == _members.Count &&
            list.Zip(_members, (a, b) => a.Id == b.Id
                && a.EloCS2 == b.EloCS2
                && a.EloChess == b.EloChess
                && a.Nickname == b.Nickname
                && SameAvatar(a.AvatarBytes, b.AvatarBytes)).All(x => x))
            return;

        _members.Clear();
        _members.AddRange(list);
        OnPropertyChanged(nameof(Count));
        OnPropertyChanged(nameof(Members));
        Changed?.Invoke(this, EventArgs.Empty);
    }

    public void Reset(User leader)
    {
        _members.Clear();
        _members.Add(leader);
        OnPropertyChanged(nameof(Count));
        OnPropertyChanged(nameof(Members));
        Changed?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>Попытаться добавить пользователя в лобби</summary>
    public bool TryAdd(User user, int max)
    {
        if (_members.Any(u => u.Id == user.Id)) return false;
        if (_members.Count >= max) return false;
        _members.Add(user);
        OnPropertyChanged(nameof(Count));
        OnPropertyChanged(nameof(Members));
        Changed?.Invoke(this, EventArgs.Empty);
        return true;
    }

    public bool Remove(int userId)
    {
        var existing = _members.FirstOrDefault(u => u.Id == userId);
        if (existing == null) return false;
        // Лидер (слот 0) никогда не удаляется
        if (_members[0].Id == userId) return false;
        _members.Remove(existing);
        OnPropertyChanged(nameof(Count));
        OnPropertyChanged(nameof(Members));
        Changed?.Invoke(this, EventArgs.Empty);
        return true;
    }

    public double AverageElo(GameType game)
        => _members.Count == 0 ? 1000
           : _members.Average(u => game == GameType.CS2 ? u.EloCS2 : u.EloChess);
}

public interface IPartyService : INotifyPropertyChanged
{
    Party Party { get; }
    int CurrentLeaderId { get; }

    void Start(int userId);
    void Stop();

    Task EnsureLeaderAsync(User leader);
    Task JoinAsync(int leaderId, User self);

    Task RemoveAsync(int userId);

    Task DisbandAsync();

    bool Contains(int userId);
}

public class PartyService : ObservableObject, IPartyService, IDisposable
{
    private readonly IFluxApi _api;
    private readonly Application? _app;
    private CancellationTokenSource? _cts;
    private int _userId;

    public Party Party { get; } = new();
    public int CurrentLeaderId { get; private set; }

    public PartyService(IFluxApi api)
    {
        _api = api;
        _app = Application.Current;
    }

    public void Start(int userId)
    {
        Stop();
        _userId = userId;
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
            try { await SyncFromDbAsync(); }
            catch { }

            try { await Task.Delay(TimeSpan.FromSeconds(1.2), ct); }
            catch (TaskCanceledException) { break; }
        }
    }

    private async Task SyncFromDbAsync()
    {
        if (_userId == 0) return;

        // Лобби игрока (или его отсутствие) — из БД
        var lobby = await _api.LobbyOfUserAsync(_userId);
        if (lobby == null)
        {
            try
            {
                await _api.CreateLobbyAsync(_userId, GameType.CS2, "Party", 5);
                lobby = await _api.LobbyOfUserAsync(_userId);
            }
            catch { return; }
            if (lobby == null) return;
        }

        var leaderId = lobby.LeaderId;

        // Состав лобби хранится в документе members (см. v_lobby_state)
        var ids = new List<int>();
        using (var doc = JsonDocument.Parse(string.IsNullOrWhiteSpace(lobby.MembersJson)
                                              ? "[]" : lobby.MembersJson))
        {
            foreach (var e in doc.RootElement.EnumerateArray())
                if (e.TryGetProperty("userId", out var uid))
                    ids.Add(uid.GetInt32());
        }

        var rows = await _api.GetUsersByIdsAsync(ids);
        var members = ids.Select(id => rows.FirstOrDefault(r => r.UserId == id))
                         .Where(r => r != null)
                         .Select(r => FluxApi.ToUser(r!))
                         .ToList();

        // Аватары в списке участников (для карточек в UI)
        foreach (var m in members)
        {
            var bytes = await _api.GetAvatarAsync(m.Id);
            if (bytes != null && bytes.Length > 0) m.AvatarBytes = bytes;
        }

        _app?.Dispatcher.Invoke(() =>
        {
            CurrentLeaderId = leaderId;
            Party.Replace(members);
        });
    }

    public async Task EnsureLeaderAsync(User leader)
    {
        var lobby = await _api.LobbyOfUserAsync(leader.Id);
        if (lobby == null)
        {
            await _api.CreateLobbyAsync(leader.Id, GameType.CS2, "Party", 5);
        }

        await SyncFromDbAsync();
    }

    public async Task JoinAsync(int leaderId, User self)
    {
        // Своё прежнее лобби покидаем
        var mine = await _api.LobbyOfUserAsync(self.Id);
        if (mine != null)
        {
            if (mine.LeaderId == self.Id) await _api.CloseLobbyAsync(mine.LobbyId, self.Id);
            else await _api.LeaveLobbyAsync(mine.LobbyId, self.Id);
        }

        // Вступаем в лобби лидера
        var target = await _api.LobbyOfUserAsync(leaderId);
        if (target == null)
        {
            await _api.CreateLobbyAsync(leaderId, GameType.CS2, "Party", 5);
            target = await _api.LobbyOfUserAsync(leaderId);
        }
        if (target != null)
        {
            await _api.JoinLobbyAsync(target.LobbyId, self.Id);
        }

        await SyncFromDbAsync();
    }

    public async Task RemoveAsync(int userId)
    {
        var lobby = await _api.LobbyOfUserAsync(userId);
        if (lobby == null || lobby.LeaderId == userId) return;  // лидера не удаляем
        await _api.LeaveLobbyAsync(lobby.LobbyId, userId);
        await SyncFromDbAsync();
    }

    public async Task DisbandAsync()
    {
        if (CurrentLeaderId == 0) return;
        var lobby = await _api.LobbyOfUserAsync(CurrentLeaderId);
        if (lobby != null)
        {
            await _api.CloseLobbyAsync(lobby.LobbyId, CurrentLeaderId);
        }
        await SyncFromDbAsync();
    }

    public bool Contains(int userId) => Party.Members.Any(u => u.Id == userId);
}
