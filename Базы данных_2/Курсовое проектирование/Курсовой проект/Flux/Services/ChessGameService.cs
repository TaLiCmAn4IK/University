using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;
using Flux.Data;
using Flux.DTOs;
using Flux.Models;
using Flux.Services.Chess;
using Microsoft.Extensions.Logging;

namespace Flux.Services;

public interface IChessGameService
{
    Task<Match> FinishMatchAsync(User white, User black, ChessBoard finalBoard);
}

/// <summary>
/// Завершение шахматного матча. Расчёт Elo и запись матча выполняет
/// процедура flux_api.sp_match_add; здесь формируются только детали
/// партии (ходы, оценка качества ходов) и список участников.
/// </summary>
public class ChessGameService : IChessGameService
{
    private readonly IFluxApi _api;
    private readonly ILogger<ChessGameService> _logger;

    public ChessGameService(IFluxApi api, ILogger<ChessGameService> logger)
    {
        _api = api;
        _logger = logger;
    }

    public async Task<Match> FinishMatchAsync(User whiteIn, User blackIn, ChessBoard board)
    {
        var whiteQ = MoveClassifier.Summarize(
            board.History.Where(m => m.MovedBy == PieceColor.White).Select(m => m.Quality));
        var blackQ = MoveClassifier.Summarize(
            board.History.Where(m => m.MovedBy == PieceColor.Black).Select(m => m.Quality));

        var details = new ChessMatchDetails
        {
            Result = board.Result switch
            {
                GameResult.WhiteWins => "1-0",
                GameResult.BlackWins => "0-1",
                _ => "1/2-1/2"
            },
            EndReason = board.EndReason.ToString(),
            FinalFen = board.ToFen()
        };
        foreach (var m in board.History) details.Moves.Add(m.ToNotation());

        bool isDraw = board.Result == GameResult.Draw;
        int? winnerId = board.Result switch
        {
            GameResult.WhiteWins => whiteIn.Id,
            GameResult.BlackWins => blackIn.Id,
            _ => null
        };

        var players = new List<MatchPlayerInput>
        {
            new(whiteIn.Id, (int)TeamSide.Team1, board.Result == GameResult.WhiteWins,
                MoveCount: (board.History.Count + 1) / 2,
                GoodMoves: whiteQ.Good, BrilliantMoves: whiteQ.Brilliant,
                Inaccuracies: whiteQ.Inaccuracies, Mistakes: whiteQ.Mistakes, Blunders: whiteQ.Blunders),
            new(blackIn.Id, (int)TeamSide.Team2, board.Result == GameResult.BlackWins,
                MoveCount: board.History.Count / 2,
                GoodMoves: blackQ.Good, BrilliantMoves: blackQ.Brilliant,
                Inaccuracies: blackQ.Inaccuracies, Mistakes: blackQ.Mistakes, Blunders: blackQ.Blunders)
        };

        var matchId = await _api.AddMatchAsync(
            whiteIn.Id, GameType.Chess, isDraw, winnerId,
            JsonSerializer.Serialize(details), players);

        // Рейтинги обновила БД — читаем актуальные значения
        var white = await _api.GetUserAsync(whiteIn.Id);
        var black = await _api.GetUserAsync(blackIn.Id);
        if (white != null) whiteIn.EloChess = white.EloChess;
        if (black != null) blackIn.EloChess = black.EloChess;

        _logger.LogInformation("Chess match {Id} finished: {Result}", matchId, details.Result);

        return new Match
        {
            Id = (int)matchId,
            GameType = GameType.Chess,
            IsDraw = isDraw,
            WinnerId = winnerId,
            MatchDate = System.DateTime.UtcNow,
            ResultDetails = JsonSerializer.Serialize(details)
        };
    }
}
