using Microsoft.Win32;

namespace StealthSleep.Core;

/// <summary>
/// Displays pitch-black, click-through, topmost curtain windows across ALL monitors using
/// WDA_EXCLUDEFROMCAPTURE so AI screen capture sees the real desktop underneath with zero interference,
/// while the physical screens look completely black.
/// </summary>
public sealed class CurtainOverlayManager : IDisposable
{
    private readonly List<CurtainForm> _forms = new();
    private bool _active;
    private SynchronizationContext? _uiContext;

    public bool IsActive => _active;
    public int MonitorCount => Screen.AllScreens.Length;

    /// <summary>
    /// Windows 10 2004 (build 19041) or Windows 11 is required for WDA_EXCLUDEFROMCAPTURE.
    /// </summary>
    public static bool IsExcludeFromCaptureSupportedByOS =>
        OperatingSystem.IsWindowsVersionAtLeast(10, 0, 19041);

    public bool ShowAll()
    {
        CloseAll();

        if (!IsExcludeFromCaptureSupportedByOS)
        {
            return false;
        }

        _uiContext = SynchronizationContext.Current;
        Screen[] screens = Screen.AllScreens;
        if (screens.Length == 0)
        {
            return false;
        }

        foreach (Screen screen in screens)
        {
            var form = new CurtainForm(screen.Bounds);
            form.Show();
            if (!form.ApplyStealthAttributes())
            {
                // Safety: never leave a curtain that would appear in AI screenshots
                form.Close();
                form.Dispose();
                CloseAll();
                return false;
            }
            _forms.Add(form);
        }

        _active = true;
        SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
        return true;
    }

    public void ReinforceTopMost()
    {
        if (!_active) return;

        Screen[] screens = Screen.AllScreens;
        bool needsRebuild = _forms.Count != screens.Length;

        if (!needsRebuild)
        {
            for (int i = 0; i < _forms.Count; i++)
            {
                CurtainForm form = _forms[i];
                if (form.IsDisposed || !form.Visible || form.Bounds != screens[i].Bounds)
                {
                    needsRebuild = true;
                    break;
                }
            }
        }

        if (needsRebuild)
        {
            StealthLogger.Shared.Warn("Curtain", $"Curtain state diverged (forms={_forms.Count}, screens={screens.Length}); rebuilding overlays.");
            ShowAll();
            return;
        }

        foreach (CurtainForm form in _forms)
        {
            form.EnsureTopMost();
        }
    }

    public void CloseAll()
    {
        SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
        _active = false;
        foreach (CurtainForm form in _forms)
        {
            try
            {
                form.Close();
                form.Dispose();
            }
            catch
            {
                // Best-effort cleanup
            }
        }
        _forms.Clear();
    }

    private void OnDisplaySettingsChanged(object? sender, EventArgs e)
    {
        if (!_active) return;
        if (_uiContext is not null)
        {
            _uiContext.Post(_ =>
            {
                if (_active)
                {
                    ShowAll();
                }
            }, null);
        }
    }

    public void Dispose()
    {
        CloseAll();
    }

    private sealed class CurtainForm : Form
    {
        private readonly Rectangle _targetBounds;

        public CurtainForm(Rectangle bounds)
        {
            _targetBounds = bounds;
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            Bounds = bounds;
            BackColor = Color.Black;
            ShowInTaskbar = false;
            TopMost = true;
            KeyPreview = false;
            Enabled = false;
        }

        protected override bool ShowWithoutActivation => true;

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= Win32Api.WS_EX_LAYERED
                            | Win32Api.WS_EX_TRANSPARENT
                            | Win32Api.WS_EX_TOPMOST
                            | Win32Api.WS_EX_TOOLWINDOW
                            | Win32Api.WS_EX_NOACTIVATE;
                return cp;
            }
        }

        public bool ApplyStealthAttributes()
        {
            // Required for WS_EX_LAYERED windows to render solid black (alpha 255)
            bool alphaOk = Win32Api.SetLayeredWindowAttributes(Handle, 0, 255, Win32Api.LWA_ALPHA);
            // Exclude this curtain from all screen capture APIs (DXGI, WGC, BitBlt)
            bool affinityOk = Win32Api.SetWindowDisplayAffinity(Handle, Win32Api.WDA_EXCLUDEFROMCAPTURE);
            EnsureTopMost();
            return alphaOk && affinityOk;
        }

        public void EnsureTopMost()
        {
            Win32Api.SetWindowPos(
                Handle,
                Win32Api.HWND_TOPMOST,
                _targetBounds.X,
                _targetBounds.Y,
                _targetBounds.Width,
                _targetBounds.Height,
                Win32Api.SWP_NOACTIVATE | Win32Api.SWP_SHOWWINDOW);
        }
    }
}
