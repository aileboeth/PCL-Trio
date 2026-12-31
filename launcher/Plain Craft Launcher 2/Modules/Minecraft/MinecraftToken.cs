using System.Text;
using System.Text.Json;

namespace PCL;

/// <summary>
///     正版登录令牌的有效期。令牌是 JWT，到期时间（一般是签发后 24 小时）就写在里面，不用另外记录，
///     所以重启启动器或切换账号后也能判断还能不能直接用。
/// </summary>
internal static class MinecraftToken
{
    /// <summary>剩余时间少于这个值就续期：进游戏后还要能玩很久、换服务器，不能快到期了才用。</summary>
    internal static readonly TimeSpan Reserve = TimeSpan.FromHours(12);

    internal static bool IsFresh(string? token) => IsFresh(token, DateTimeOffset.UtcNow);

    internal static bool IsFresh(string? token, DateTimeOffset now) => ExpiresAt(token) is { } expires && expires - now >= Reserve;

    /// <summary>读不出到期时间时返回 null，按需要续期处理。</summary>
    internal static DateTimeOffset? ExpiresAt(string? token)
    {
        if (token?.Split('.') is not [_, { Length: > 0 } body, _]) return null;
        try
        {
            var text = body.Replace('-', '+').Replace('_', '/');
            using var json = JsonDocument.Parse(Encoding.UTF8.GetString(Convert.FromBase64String(text.PadRight((text.Length + 3) / 4 * 4, '='))));
            return json.RootElement.ValueKind == JsonValueKind.Object && json.RootElement.TryGetProperty("exp", out var exp) &&
                   exp.TryGetInt64(out var seconds) ? DateTimeOffset.FromUnixTimeSeconds(seconds) : null;
        }
        catch (Exception ex) when (ex is FormatException or JsonException or InvalidOperationException or ArgumentException)
        {
            return null;
        }
    }
}
