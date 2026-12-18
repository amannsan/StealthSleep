using StealthSleep.Core;

namespace StealthSleep.App;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        ApplicationConfiguration.Initialize();

        // Prevent duplicate running tray instances
        if (PipeBridge.IsAnotherInstanceRunning())
        {
            return;
        }

        Application.Run(new TrayAppContext());
    }
}
