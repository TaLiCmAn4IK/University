using System;

namespace Flux.Services;

/// <summary>
/// Ожидаемый счёт Elo — единственная часть формулы рейтинга, которая нужна
/// клиенту: по ней имитируется исход матча (кто победит, с каким счётом).
///
/// Само изменение рейтинга клиент НЕ считает: и прибавку/штраф Elo,
/// и модификатор за личную статистику вычисляет БД
/// (flux_api.fn_elo_delta и fn_elo_performance_modifier внутри
/// fn_calculate_match_ratings при вызове sp_match_add).
/// </summary>
public interface IRatingService
{
    double ExpectedScore(int playerRating, int opponentRating);
}

public class RatingService : IRatingService
{
    public double ExpectedScore(int playerRating, int opponentRating)
        => 1.0 / (1.0 + Math.Pow(10.0, (opponentRating - playerRating) / 400.0));
}
