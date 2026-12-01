using System;

namespace Flux.Data;

/// <summary>
/// Строки, которые возвращают функции схемы flux_api.
/// Это «плоские» DTO: они повторяют структуру RETURN TABLE соответствующих
/// функций БД и не содержат никакой логики.
/// </summary>
public sealed record AuthUserRow(
    int UserId, string Login, string Nickname, string Email,
    string RoleCode, string RoleTitle, bool IsBanned, bool HasAvatar, string RatingsJson);

public sealed record UserRow(
    int UserId, string Login, string Nickname, string Email, string RoleCode,
    bool IsBanned, int EloCs2, int EloChess, long MatchesPlayed,
    DateTime? LastMatchAt, DateTime CreatedAt);

public sealed record UserShortRow(
    int UserId, string Login, string Nickname, string Email, string RoleCode,
    bool IsBanned, bool HasAvatar, int EloCs2, int EloChess, DateTime CreatedAt);

public sealed record UserSearchRow(
    int UserId, string Nickname, int EloCs2, int EloChess, bool IsBanned, bool IsFriend);

public sealed record LeaderRow(
    int Rank, int UserId, string Nickname, int Elo, short Level,
    int MatchesPlayed, int Wins, int Losses, int Draws, decimal WinRate);

public sealed record PlayerStatRow(
    string GameCode, long MatchesPlayed, long Wins, long Losses, long Draws,
    long TotalKills, long TotalDeaths, decimal? KdRatio, decimal? AvgAdr,
    decimal? AvgHltvRating, decimal? AvgEloChange,
    DateTime? FirstMatchAt, DateTime? LastMatchAt);

public sealed record RecentMatchRow(
    long MatchId, string GameCode, DateTime MatchDate, bool IsDraw, bool IsWinner, short Team,
    int Kills, int Deaths, int Assists, int Headshots, decimal Adr, decimal HltvRating,
    int MoveCount, int GoodMoves, int BrilliantMoves, int Inaccuracies, int Mistakes, int Blunders,
    int EloBefore, int EloAfter, int EloChange, string ResultDetails);

public sealed record EloPointRow(long MatchId, DateTime MatchDate, int Elo);

public sealed record MatchListRow(
    long MatchId, string GameCode, DateTime MatchDate, bool IsDraw,
    int? WinnerId, string? WinnerNickname, string? Score,
    int PlayersCount, string ResultDetails);

public sealed record QueueUserRow(
    long QueueId, int UserId, string Nickname, string Login, string RoleCode,
    bool IsBanned, int Elo, DateTime CreatedAt);

public sealed record PlayerPoolRow(int UserId, string Nickname, string Login, bool IsBanned, int Elo);

public sealed record QueueListItemRow(
    long QueueId, int UserId, string Nickname, int Elo, int WaitingSeconds, DateTime CreatedAt);

public sealed record CandidateRow(
    int UserId, string Nickname, int Elo, int EloDiff, int WaitingSeconds);

public sealed record FriendRow(
    int UserId, string Nickname, int EloCs2, int EloChess, bool IsOnline, DateTime FriendsSince);

public sealed record FriendRequestRow(
    long RequestId, int FromUserId, string FromNickname, int FromEloCs2, DateTime CreatedAt);

public sealed record InvitationRow(
    long InvitationId, long? LobbyId, int FromUserId, string FromNickname,
    string GameCode, DateTime CreatedAt, DateTime ExpiresAt, int SecondsLeft);

public sealed record AcceptedInvitationRow(
    long InvitationId, long? LobbyId, int ToUserId, string ToNickname, DateTime? RespondedAt);

public sealed record InvitationLookupRow(
    long InvitationId, long? LobbyId, int FromUserId, int ToUserId,
    string GameCode, string Status, DateTime CreatedAt, DateTime ExpiresAt);

public sealed record FriendRequestLookupRow(
    long RequestId, int FromUserId, int ToUserId, string Status, DateTime CreatedAt);

public sealed record LobbyRow(
    long LobbyId, string Name, string GameCode, string Status,
    int LeaderId, string LeaderNickname, short MaxMembers,
    int MembersCount, int FreeSlots,
    DateTime? ReservedAt, DateTime? ReservedUntil, bool IsReserved,
    string MembersJson, string PendingInvitationsJson, DateTime CreatedAt);

public sealed record OpenLobbyRow(
    long LobbyId, string Name, string GameCode, string LeaderNickname,
    int MembersCount, int FreeSlots, string Status, DateTime CreatedAt);

public sealed record TournamentRow(
    long TournamentId, string Name, string GameCode, string Status, short MaxPlayers,
    int ParticipantsCount, int SlotsLeft, string CreatorNickname, string? WinnerNickname,
    DateTime EndTime, DateTime? FinishedAt, string ParticipantsJson);

public sealed record AuditRow(
    long Id, string TableName, string Operation, string? RowPk,
    string? OldData, string? NewData, long? ChangedBy, string? ClientAddr, DateTime ChangedAt);

public sealed record ProposalAckRow(
    int UserId, string Nickname, bool IsBot, string Status, DateTime? RespondedAt);

public sealed record MatchPlayerRow(
    int UserId, string Nickname, short Team, bool IsWinner,
    int Kills, int Deaths, int Assists, int Headshots,
    decimal Adr, decimal HltvRating, int EloBefore, int EloAfter, int EloChange,
    int MoveCount, int GoodMoves, int BrilliantMoves,
    int Inaccuracies, int Mistakes, int Blunders);
