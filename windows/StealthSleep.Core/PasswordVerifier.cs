using System.Security.Cryptography;

namespace StealthSleep.Core;

public sealed record PasswordRecord(string SaltBase64, string HashBase64, int Iterations);

/// <summary>
/// Hashes and verifies the user's unlock passphrase using PBKDF2-SHA256 with constant-time comparison.
/// Plaintext passwords are never written to disk.
/// </summary>
public static class PasswordVerifier
{
    public const int DefaultIterations = 120_000;
    private const int SaltBytes = 16;
    private const int HashBytes = 32;

    public static PasswordRecord CreateRecord(string password, int iterations = DefaultIterations)
    {
        if (string.IsNullOrEmpty(password))
        {
            throw new ArgumentException("Password must not be empty.", nameof(password));
        }

        byte[] salt = RandomNumberGenerator.GetBytes(SaltBytes);
        byte[] derived = Rfc2898DeriveBytes.Pbkdf2(
            password,
            salt,
            iterations,
            HashAlgorithmName.SHA256,
            HashBytes);

        return new PasswordRecord(
            Convert.ToBase64String(salt),
            Convert.ToBase64String(derived),
            iterations);
    }

    public static bool Verify(string candidate, PasswordRecord? record)
    {
        if (string.IsNullOrEmpty(candidate) || record is null)
        {
            return false;
        }

        try
        {
            byte[] salt = Convert.FromBase64String(record.SaltBase64);
            byte[] expected = Convert.FromBase64String(record.HashBase64);
            int iterations = record.Iterations > 0 ? record.Iterations : DefaultIterations;

            byte[] actual = Rfc2898DeriveBytes.Pbkdf2(
                candidate,
                salt,
                iterations,
                HashAlgorithmName.SHA256,
                expected.Length);

            return CryptographicOperations.FixedTimeEquals(actual, expected);
        }
        catch (FormatException)
        {
            return false;
        }
    }
}
