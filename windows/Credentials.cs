using System;
using System.Drawing;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

namespace Aether {
    // Only this native host reads the key. The embedded UI sees the mode number.
    sealed class Credentials {
        const string Target = "Fallenstar.AetherChat.OpenAI";
        [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
        struct Credential {
            public uint Flags, Type;
            public string TargetName, Comment;
            public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
            public uint Size;
            public IntPtr Data;
            public uint Persist, AttributeCount;
            public IntPtr Attributes;
            public string Alias, UserName;
        }
        [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool CredWriteW(ref Credential c, uint flags);
        [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool CredReadW(string name, uint type, uint flags, out IntPtr data);
        [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool CredDeleteW(string target, uint type, uint flags);
        [DllImport("advapi32.dll")] static extern void CredFree(IntPtr p);
        string value;
        public int Mode { get; private set; }
        public bool Failed { get; private set; }
        public void Load() {
            if (!CredReadW(Target, 1, 0, out var p)) { Failed = Marshal.GetLastWin32Error() != 1168; return; }
            try {
                var c = Marshal.PtrToStructure<Credential>(p);
                if (c.Size <= 2560 && c.Size > 0 && c.Size % 2 == 0) {
                    value = Marshal.PtrToStringUni(c.Data, (int)c.Size / 2);
                    Mode = 2;
                } else Failed = true;
            } finally { CredFree(p); }
        }
        public bool Set(string text, bool remember) {
            if (text.Length < 10 || text.Length > 1280 || Array.Exists(text.ToCharArray(), x => x <= ' ' || x >= 127)) return false;
            if (remember) {
                var c = new Credential {
                    Type = 1, TargetName = Target, UserName = "OpenAI", Persist = 2,
                    Size = (uint)Encoding.Unicode.GetByteCount(text), Data = Marshal.StringToCoTaskMemUni(text)
                };
                try { if (!CredWriteW(ref c, 0)) return false; }
                finally { Marshal.ZeroFreeCoTaskMemUnicode(c.Data); }
            }
            value = text;
            Mode = remember ? 2 : 1;
            Failed = false;
            return true;
        }
        public bool Remove() {
            if (!CredDeleteW(Target, 1, 0) && Marshal.GetLastWin32Error() != 1168) return false;
            value = null; Mode = 0; Failed = false;
            return true;
        }
        public string Filter(string s) => string.IsNullOrEmpty(value) ? s : s.Replace(value,"[已隐藏]");
        public void Authorize(HttpRequestMessage request) {
            Uri u = request.RequestUri;
            if (Mode == 0 || u.Scheme != "https" || u.Host != "api.openai.com" || !u.IsDefaultPort ||
                u.UserInfo.Length > 0 || !u.AbsolutePath.StartsWith("/v1/", StringComparison.Ordinal))
                throw new InvalidOperationException();
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", value);
        }
    }

    sealed partial class Client {
        readonly Credentials keys = new Credentials();
        static Button Choice(string label, DialogResult result, int x, int y, int width = 92) =>
            new Button { Text = label, DialogResult = result, Bounds = new Rectangle(x,y,width,34) };
        static Form Sheet(string title, int height) => new Form {
            Text = title, ClientSize = new Size(504,height), FormBorderStyle = FormBorderStyle.FixedDialog,
            AutoScaleMode = AutoScaleMode.Dpi, AutoScaleDimensions = new SizeF(96,96),
            Font = new Font("Microsoft YaHei UI", 9.5f), MaximizeBox = false, MinimizeBox = false,
            ShowInTaskbar = false, StartPosition = FormStartPosition.CenterParent, ShowIcon = false
        };
        void EditKey() {
            if (active != null) { Note("请等待任务结束或先停止任务，再更改密钥。"); return; }
            using (var dlg = Sheet("OpenAI API 密钥", 220)) {
                var edit = new TextBox { Bounds = new Rectangle(22,64,460,30), UseSystemPasswordChar = true, MaxLength = 1280 };
                var remember = new CheckBox { Text = "保存到这台电脑的 Windows 凭据管理器", Bounds = new Rectangle(22,102,455,25), Checked = keys.Mode == 2 };
                var save = Choice("使用密钥", DialogResult.OK,390,164);
                var cancel = Choice("取消", DialogResult.Cancel,288,164);
                var remove = Choice("移除密钥", DialogResult.No,22,164);
                remove.Visible = keys.Mode > 0 || keys.Failed;
                dlg.Controls.AddRange(new Control[]{new Label { Text = keys.Mode == 0 ? "粘贴密钥后即可使用。密钥只会发往 OpenAI API。" : "已连接。输入新密钥可更换，留空并取消可保持原设置。", Bounds = new Rectangle(22,18,460,40) },
                    edit, remember, save, cancel, remove,
                    new Label { Text = "未勾选时仅用于本次运行，原有凭据保持不变。", Bounds = new Rectangle(23,129,455,26), ForeColor = Color.DimGray } });
                dlg.AcceptButton = save; dlg.CancelButton = cancel;
                var result = dlg.ShowDialog(this);
                if (result == DialogResult.No) {
                    if (MessageBox.Show(this,"移除此应用在当前 Windows 账号下保存的密钥？","移除密钥",
                        MessageBoxButtons.YesNo,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
                    if (!keys.Remove()) { Note("凭据管理器无法移除密钥。"); return; }
                } else if (result == DialogResult.OK) {
                    if (!keys.Set(edit.Text.Trim(), remember.Checked)) { Note("请检查密钥格式或凭据管理器的写入权限。"); return; }
                } else return;
                edit.Clear();
                gates.Clear();
                foreach (var r in rooms.Values) r.ResetUploads();
                RefreshState();
                Note(keys.Mode == 2 ? "密钥已保存到 Windows 凭据管理器。" : keys.Mode == 1 ? "密钥仅用于本次运行。" : "密钥已移除。");
            }
        }
    }
}
