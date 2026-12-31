// Writes made-up accounts for account-test.ps1, encrypted with the key of the test profile (PCL_PATH_*).
//   test-profiles <file> offline:<name> | microsoft:<name>:<hours until the token expires> ...
// The Microsoft tokens are not real: nothing can be signed in with them.
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using PCL.Core.Utils.Secret;

var list = new JsonArray();
foreach (var entry in args.Skip(1))
{
    var parts = entry.Split(':');
    var uuid = Convert.ToHexString(MD5.HashData(Encoding.UTF8.GetBytes(parts[1]))).ToLowerInvariant();
    if (parts[0] == "offline")
    {
        list.Add(new JsonObject { ["type"] = "offline", ["uuid"] = uuid, ["username"] = parts[1], ["desc"] = "", ["skinHeadId"] = "" });
        continue;
    }
    var expires = DateTimeOffset.UtcNow.AddHours(double.Parse(parts[2], System.Globalization.CultureInfo.InvariantCulture)).ToUnixTimeSeconds();
    var token = "e30." + Convert.ToBase64String(Encoding.UTF8.GetBytes(JsonSerializer.Serialize(new { exp = expires }))).TrimEnd('=').Replace('+', '-').Replace('/', '_') + ".test";
    list.Add(new JsonObject
    {
        ["type"] = "microsoft", ["uuid"] = uuid, ["username"] = parts[1], ["accessToken"] = EncryptHelper.SecretEncrypt(token),
        ["refreshToken"] = EncryptHelper.SecretEncrypt("not-a-real-token"), ["expires"] = 0, ["desc"] = "",
        ["rawJson"] = EncryptHelper.SecretEncrypt("{}"), ["skinHeadId"] = ""
    });
}
Directory.CreateDirectory(Path.GetDirectoryName(args[0])!);
File.WriteAllText(args[0], new JsonObject { ["lastUsed"] = 0, ["profiles"] = list }.ToJsonString());
Console.WriteLine($"{list.Count} accounts");
