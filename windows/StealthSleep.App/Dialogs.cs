using StealthSleep.Core;

namespace StealthSleep.App;

internal sealed class PasswordSetupDialog : Form
{
    private readonly TextBox _passBox;
    private readonly TextBox _confirmBox;
    private readonly Label _errorLabel;

    public string EnteredPassword { get; private set; } = "";

    public PasswordSetupDialog(bool isUpdating)
    {
        Text = L10n.Text(
            isUpdating ? "Change Unlock Password" : "Set Unlock Password",
            isUpdating ? "解除パスワードを変更" : "解除パスワードを設定");
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        TopMost = true;
        ClientSize = new Size(380, 210);

        var info = new Label
        {
            Text = L10n.Text(
                "Type this password blindly + Enter while the screen is pitch black to unlock.\n(Stored only as a salted PBKDF2-SHA256 hash; works even with IME active.)",
                "画面が真っ暗なままこのパスワード＋Enter を打つと解除されます。\n（PBKDF2-SHA256 ハッシュのみ保存 / 日本語 IME のままでも解除可）"),
            Location = new Point(16, 12),
            Size = new Size(348, 44)
        };

        var label1 = new Label
        {
            Text = L10n.Text("Password:", "パスワード:"),
            Location = new Point(16, 66),
            Size = new Size(100, 22)
        };
        _passBox = new TextBox
        {
            Location = new Point(120, 63),
            Size = new Size(242, 24),
            UseSystemPasswordChar = true
        };

        var label2 = new Label
        {
            Text = L10n.Text("Confirm:", "確認入力:"),
            Location = new Point(16, 100),
            Size = new Size(100, 22)
        };
        _confirmBox = new TextBox
        {
            Location = new Point(120, 97),
            Size = new Size(242, 24),
            UseSystemPasswordChar = true
        };

        _errorLabel = new Label
        {
            ForeColor = Color.Crimson,
            Location = new Point(16, 130),
            Size = new Size(348, 22)
        };

        var okBtn = new Button
        {
            Text = L10n.Text("Save", "保存"),
            Location = new Point(200, 162),
            Size = new Size(76, 30)
        };
        okBtn.Click += OnSaveClicked;

        var cancelBtn = new Button
        {
            Text = L10n.Text("Cancel", "キャンセル"),
            DialogResult = DialogResult.Cancel,
            Location = new Point(286, 162),
            Size = new Size(76, 30)
        };

        AcceptButton = okBtn;
        CancelButton = cancelBtn;

        Controls.AddRange(new Control[] { info, label1, _passBox, label2, _confirmBox, _errorLabel, okBtn, cancelBtn });
    }

    private void OnSaveClicked(object? sender, EventArgs e)
    {
        if (string.IsNullOrEmpty(_passBox.Text))
        {
            _errorLabel.Text = L10n.Text("Password cannot be empty.", "パスワードを入力してください。");
            return;
        }
        if (_passBox.Text != _confirmBox.Text)
        {
            _errorLabel.Text = L10n.Text("Passwords do not match.", "確認用パスワードが一致しません。");
            return;
        }

        EnteredPassword = _passBox.Text;
        DialogResult = DialogResult.OK;
        Close();
    }
}

internal sealed class ShortcutRecorderDialog : Form
{
    public ShortcutSettings ResultSettings { get; private set; }

    public ShortcutRecorderDialog(ShortcutSettings current)
    {
        ResultSettings = new ShortcutSettings
        {
            Enabled = current.Enabled,
            Modifiers = current.Modifiers,
            VirtualKey = current.VirtualKey
        };

        Text = L10n.Text("Set Launch Shortcut", "起動ショートカット設定");
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        TopMost = true;
        KeyPreview = true;
        ClientSize = new Size(390, 160);

        var title = new Label
        {
            Text = L10n.Text("Press your desired key combination now...", "設定したいショートカットキーを押してください..."),
            Font = new Font(Font, FontStyle.Bold),
            TextAlign = ContentAlignment.MiddleCenter,
            Location = new Point(16, 18),
            Size = new Size(358, 24)
        };

        var hint = new Label
        {
            Text = L10n.Text(
                $"Current: {current.FormatDisplay()} (Modifier + Key, or F1-F12 / Esc to cancel)",
                $"現在: {current.FormatDisplay()}（修飾キー＋キー、または Fキー / Esc でキャンセル）"),
            ForeColor = SystemColors.GrayText,
            TextAlign = ContentAlignment.MiddleCenter,
            Location = new Point(16, 48),
            Size = new Size(358, 36)
        };

        var resetBtn = new Button
        {
            Text = L10n.Text("Reset Default (Ctrl+Alt+L)", "初期値 (Ctrl+Alt+L)"),
            Location = new Point(18, 108),
            Size = new Size(168, 32)
        };
        resetBtn.Click += (_, _) =>
        {
            ResultSettings = new ShortcutSettings();
            DialogResult = DialogResult.OK;
            Close();
        };

        var disableBtn = new Button
        {
            Text = L10n.Text("Disable Shortcut", "ショートカット無効"),
            Location = new Point(200, 108),
            Size = new Size(172, 32)
        };
        disableBtn.Click += (_, _) =>
        {
            ResultSettings.Enabled = false;
            DialogResult = DialogResult.OK;
            Close();
        };

        Controls.AddRange(new Control[] { title, hint, resetBtn, disableBtn });
    }

    protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
    {
        Keys keyCode = keyData & Keys.KeyCode;
        if (keyCode == Keys.Escape)
        {
            DialogResult = DialogResult.Cancel;
            Close();
            return true;
        }

        if (keyCode is Keys.ControlKey or Keys.ShiftKey or Keys.Menu or Keys.LWin or Keys.RWin)
        {
            return true;
        }

        uint mods = 0;
        if ((keyData & Keys.Control) != 0) mods |= Win32Api.MOD_CONTROL;
        if ((keyData & Keys.Alt) != 0) mods |= Win32Api.MOD_ALT;
        if ((keyData & Keys.Shift) != 0) mods |= Win32Api.MOD_SHIFT;

        bool isFunctionKey = keyCode >= Keys.F1 && keyCode <= Keys.F24;
        if (mods == 0 && !isFunctionKey)
        {
            System.Media.SystemSounds.Beep.Play();
            return true;
        }

        ResultSettings = new ShortcutSettings
        {
            Enabled = true,
            Modifiers = mods,
            VirtualKey = (uint)keyCode
        };
        DialogResult = DialogResult.OK;
        Close();
        return true;
    }
}
