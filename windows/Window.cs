using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Newtonsoft.Json.Linq;

namespace Aether {
    sealed partial class Client {
        const string HostName = "aetherchat.invalid";
        const string Page = "https://" + HostName + "/index.html";
        WebView2 web;
        bool light, modal;

        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr handle, int key, ref int value, int size);
        public Client(IntPtr a) {
            app = a;
#if AC_TEST
            home = Path.Combine(Path.GetTempPath(), "AetherChat-Test-" + Guid.NewGuid().ToString("N"));
#else
            home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Aether Chat");
#endif
            Text = "Aether Chat";
            Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            BackColor = Color.FromArgb(11,14,28);
            AutoScaleMode = AutoScaleMode.Dpi;
            AutoScaleDimensions = new SizeF(96,96);
            MinimumSize = new Size(740,560);
            ClientSize = new Size(1150,780);
            StartPosition = FormStartPosition.CenterScreen;
#if !AC_TEST
            Shown += async (s,e) => {
                try {
                    Size = new Size(Math.Min(Width, Screen.FromControl(this).WorkingArea.Width), Math.Min(Height, Screen.FromControl(this).WorkingArea.Height));
                    Directory.CreateDirectory(home);
                    light = File.Exists(Path.Combine(home, "Light"));
                    keys.Load();
                    await OpenView();
                } catch {
                    if (closing) return;
                    if (MessageBox.Show(this, "无法初始化窗口。请检查安装是否完整。需要打开 Microsoft 官方页面安装 WebView2 运行时吗？",
                        Text, MessageBoxButtons.YesNo,MessageBoxIcon.Warning) == DialogResult.Yes)
                        OpenLink("https://developer.microsoft.com/microsoft-edge/webview2/");
                    ExitCode = 1;
                    Close();
                }
            };
#endif
            FormClosing += (s,e) => {
                if (closing) return;
                if (active != null && e.CloseReason == CloseReason.UserClosing &&
                    MessageBox.Show(this, "尚有请求或本机操作未完成。退出会中止本机执行，已提交的 API 请求仍可能计费。确认退出？",
                    Text, MessageBoxButtons.YesNo,MessageBoxIcon.Warning,MessageBoxDefaultButton.Button2) != DialogResult.Yes) {
                    e.Cancel = true; return;
                }
                closing = true;
                Core.ac_quit(app);
                foreach (var j in watches.Values.ToArray()) j.Stop.Cancel();
                web?.Dispose();
            };
        }
        async Task OpenView() {
            var env = await CoreWebView2Environment.CreateAsync(null, Path.Combine(home,"WebView2"));
            if (closing) return;
            web = new WebView2 { Dock = DockStyle.Fill, DefaultBackgroundColor = BackColor, AllowExternalDrop = false };
            Controls.Add(web);
            _ = web.Handle;
            await web.EnsureCoreWebView2Async(env);
            if (closing) return;
            var view = web.CoreWebView2;
            view.Settings.AreDefaultContextMenusEnabled = false;
            view.Settings.AreDevToolsEnabled = false;
            view.Settings.IsStatusBarEnabled = false;
            view.Settings.IsPasswordAutosaveEnabled = false;
            view.Settings.IsGeneralAutofillEnabled = false;
            view.Settings.AreHostObjectsAllowed = false;
            view.Settings.AreBrowserAcceleratorKeysEnabled = false;
            view.Settings.IsWebMessageEnabled = true;
            view.Settings.IsZoomControlEnabled = false;
            view.SetVirtualHostNameToFolderMapping(HostName, Path.Combine(Core.Base,"ui"), CoreWebView2HostResourceAccessKind.Deny);
            view.NavigationStarting += (s,e) => { if (e.Uri != Page) e.Cancel = true; };
            view.NewWindowRequested += (s,e) => e.Handled = true;
            view.PermissionRequested += (s,e) => e.State = CoreWebView2PermissionState.Deny;
            view.DownloadStarting += (s,e) => e.Cancel = true;
            view.WebMessageReceived += (s,e) => {
                if (e.Source != Page || closing || e.WebMessageAsJson.Length > 5000000) return;
                var msg = e.WebMessageAsJson;
                // WinForms must leave WebView2's event callback before opening a modal sheet.
                BeginInvoke(new Action(() => {
                    if (closing || modal) return;
                    try { modal = true; Receive(Parse(msg)); }
                    catch { Note("操作未完成。请检查输入、文件或系统权限。"); }
                    finally { modal = false; }
                }));
            };
            Theme();
            view.Navigate(Page);
        }
        void Theme() {
            int flag = light ? 0 : 1;
            DwmSetWindowAttribute(Handle, 20, ref flag, sizeof(int));
            web.CoreWebView2.Profile.PreferredColorScheme = light ?
                CoreWebView2PreferredColorScheme.Light : CoreWebView2PreferredColorScheme.Dark;
        }
        void Emit(object obj) {
            if (!ready || closing) return;
            try { web?.CoreWebView2?.PostWebMessageAsJson(Json(obj)); } catch (InvalidOperationException) { }
        }
        static Uri PublicLink(string s) {
            if (string.IsNullOrEmpty(s) || s.Length > 4096 || s.Any(char.IsControl) || s.Contains("\\") ||
                !Uri.TryCreate(s,UriKind.Absolute,out var u) || (u.Scheme != "https" && u.Scheme != "http") ||
                u.UserInfo.Length != 0 || u.Host.Length == 0) return null;
            return u;
        }
        void OpenLink(string url) {
            var link = PublicLink(url);
            if (link == null) return;
            try { Process.Start(new ProcessStartInfo(link.AbsoluteUri) { UseShellExecute = true }); }
            catch { Note("无法打开系统默认浏览器。"); }
        }
        bool Working => (bool?)(snapshot["chat"] as JObject)?["working"] == true;
        JArray Turns => ListOf((snapshot["chat"] as JObject)?["turns"]);
        void Receive(JObject m) {
            string action = Str(m["action"]);
            switch (action) {
                case "ready":
                    if (!ready) {
                        ready = true;
                        Restore();
                    }
                    RefreshState();
                    if (unreadable) Note("有些本地对话无法读取，原始文件已保留。");
                    else if (keys.Failed) Note("无法读取 Windows 凭据管理器，请重新设置密钥。");
                    return;
                case "sky":
                    double at = (double?)m["at"] ?? 0;
                    if (double.IsInfinity(at) || double.IsNaN(at) || Math.Abs(at)>1e10) return;
                    bool wave = Str(m["style"]) == "wave";
                    float[] frame = new float[128];
                    if ((wave ? Core.ac_wave(at,frame,128) : Core.ac_sky(at,frame,128)) != 0) return;
                    byte[] b = new byte[512];
                    Buffer.BlockCopy(frame,0,b,0,512);
                    Emit(new {type="sky",style=wave?"wave":"night",at,data=Convert.ToBase64String(b)});
                    return;
                case "copy": Clipboard.SetText(Str(m["text"])); Note("已复制"); return;
                case "theme":
                    light = !light;
                    Theme();
                    string file = Path.Combine(home,"Light");
                    if (light) File.WriteAllText(file,"1"); else File.Delete(file);
                    return;
                case "studio": OpenLink("https://fallenstar.studio/"); return;
                case "updates": OpenLink("https://github.com/J-x-Z/aether-chat/releases/latest"); return;
                case "workspace": if ((ulong?)m["id"] == selected) Workspace(m); return;
                case "new": case "open":
                    if (selected == 0) Room(0).DirectoryPath = null;
                    break;
                case "send": case "retry":
                    if ((ulong?)m["id"] != selected || Working || busy != 0) return;
                    Resources r = Room(selected);
                    int mask = ((int?)m["toolMask"] ?? 0) & 15;
                    if (r.Local) mask = (mask & ~6) | 32;
                    if (action == "retry") {
                        int old = (int?)Turns.Last?["toolMask"] ?? 0;
                        if ((old & 32) != 0 && !r.Local) { Note("请重新授权本机访问，或作为新消息发送。"); return; }
                        if ((old & 16) != 0 && !r.Attached) { Note("请重新添加附件或连接远程服务。"); return; }
                    }
                    if (r.Files.Any(x=>x.Kind=="data") && (mask & 6)==0) { Note("请开启一种云端计算环境或移除计算数据。"); return; }
                    m["toolMask"] = mask | (r.Attached ? 16 : 0);
                    break;
                case "key": case "effort": case "delete": case "rename": case "stop": break;
                default: return;
            }
            ActionFor(m);
        }
    }
}
