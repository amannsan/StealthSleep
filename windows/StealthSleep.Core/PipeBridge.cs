using System.IO.Pipes;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;

namespace StealthSleep.Core;

/// <summary>
/// User-restricted Named Pipe IPC allowing `stealth-sleep.exe` CLI (and SSH sessions)
/// to control the running `StealthSleep.exe` tray app.
/// </summary>
public sealed class PipeBridge : IDisposable
{
    public static string PipeName
    {
        get
        {
            string sid = WindowsIdentity.GetCurrent().User?.Value ?? Environment.UserName;
            return $"StealthSleep_{sid}";
        }
    }

    private CancellationTokenSource? _cts;
    private Func<string, string>? _handler;

    public static bool IsAnotherInstanceRunning()
    {
        return SendCommand("ping", timeoutMs: 400) == "pong";
    }

    public void StartServer(Func<string, string> commandHandler)
    {
        StopServer();
        _handler = commandHandler;
        _cts = new CancellationTokenSource();
        CancellationToken token = _cts.Token;

        _ = Task.Run(() => AcceptLoopAsync(token), token);
    }

    public void StopServer()
    {
        if (_cts is not null)
        {
            try { _cts.Cancel(); } catch { }
            _cts.Dispose();
            _cts = null;
        }
    }

    private async Task AcceptLoopAsync(CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            NamedPipeServerStream? server = null;
            try
            {
                server = CreateSecuredServerStream();
                await server.WaitForConnectionAsync(token);
                await HandleClientAsync(server, token);
            }
            catch (OperationCanceledException)
            {
                break;
            }
            catch
            {
                await Task.Delay(150, token).ConfigureAwait(false);
            }
            finally
            {
                server?.Dispose();
            }
        }
    }

    private static NamedPipeServerStream CreateSecuredServerStream()
    {
        var security = new PipeSecurity();
        SecurityIdentifier? currentUser = WindowsIdentity.GetCurrent().User;
        if (currentUser is not null)
        {
            security.AddAccessRule(new PipeAccessRule(
                currentUser,
                PipeAccessRights.FullControl,
                AccessControlType.Allow));
        }

        return NamedPipeServerStreamAcl.Create(
            PipeName,
            PipeDirection.InOut,
            NamedPipeServerStream.MaxAllowedServerInstances,
            PipeTransmissionMode.Byte,
            PipeOptions.Asynchronous,
            4096,
            4096,
            security);
    }

    private async Task HandleClientAsync(NamedPipeServerStream server, CancellationToken token)
    {
        using var reader = new StreamReader(server, Encoding.UTF8, leaveOpen: true);
        using var writer = new StreamWriter(server, new UTF8Encoding(false), leaveOpen: true) { AutoFlush = true };

        string? line = await reader.ReadLineAsync(token);
        if (string.IsNullOrWhiteSpace(line)) return;

        string cmd = line.Trim();
        string response = cmd == "ping"
            ? "pong"
            : (_handler?.Invoke(cmd) ?? "error:no_handler");

        await writer.WriteLineAsync(response);
    }

    public static string? SendCommand(string command, int timeoutMs = 2000)
    {
        try
        {
            using var client = new NamedPipeClientStream(".", PipeName, PipeDirection.InOut);
            client.Connect(timeoutMs);

            using var writer = new StreamWriter(client, new UTF8Encoding(false), leaveOpen: true) { AutoFlush = true };
            using var reader = new StreamReader(client, Encoding.UTF8, leaveOpen: true);

            writer.WriteLine(command);
            return reader.ReadLine()?.Trim();
        }
        catch
        {
            return null;
        }
    }

    public void Dispose()
    {
        StopServer();
    }
}
