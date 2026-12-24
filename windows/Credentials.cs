using System;
using System.Drawing;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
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
        // Explicit, read-only probe. A typed key is temporary until the user
        // chooses to save it. Never display raw HTTP bodies or exception text.
        async Task<string> Probe(string typed, CancellationToken stop) {
            var auth=keys;
            if (!string.IsNullOrWhiteSpace(typed)) {
                auth=new Credentials();
                if (!auth.Set(typed.Trim(),false)) return "请检查粘贴的密钥格式。";
            }
            if (auth.Mode==0) return "请先输入密钥。";
            using (var timeout=CancellationTokenSource.CreateLinkedTokenSource(stop))
            using (var request=new HttpRequestMessage(HttpMethod.Get,"https://api.openai.com/v1/models/gpt-6.3-astra")) {
                timeout.CancelAfter(TimeSpan.FromSeconds(16));
                try {
                    auth.Authorize(request);
                    using (var response=await network.SendAsync(request,HttpCompletionOption.ResponseHeadersRead,timeout.Token)) {
                        int http=(int)response.StatusCode;
                        string body="";
                        try { body=Core.Utf8.GetString(await Bytes(response.Content,262144,timeout.Token)); }
                        catch (Exception) when (!response.IsSuccessStatusCode) { }
                        if (http==200) {
                            return Str(Parse(body)["id"])=="gpt-6.3-astra" ?
                                "HTTP 200 · 已验证密钥，可查询 GPT-6.3 Astra。未测试生成权限或额度。" :
                                "HTTP 200 · 未收到预期的模型信息，请检查网络。";
                        }
                        var error=CleanError(body,null)["error"];
                        string code=Str(error?["code"]), type=Str(error?["type"]);
                        string prefix="HTTP "+http+" · ";
                        if (code=="unsupported_country_region_territory" || type=="unsupported_country_region_territory")
                            return prefix+"OpenAI 不支持当前网络所在的国家或地区。请核对 API 支持范围。";
                        if (http==401) return prefix+"认证未通过，请核对 API 密钥和项目的访问限制。";
                        if (http==403) return prefix+"访问被拒绝。请检查网络、项目以及密钥的模型读取权限。";
                        if (http==404) return prefix+"当前项目未找到 GPT-6.3 Astra，或没有该模型的访问权限。";
                        if (http==407) return prefix+"请检查系统代理的认证设置。";
                        if (code=="insufficient_quota" || type=="insufficient_quota")
                            return prefix+"当前 API 项目额度不足，请检查项目余额和用量上限。";
                        if (http==429) return prefix+"请求过于频繁，请稍后测试。";
                        if (http>=500) return prefix+"服务器暂时不可用，请稍后测试。";
                        return prefix+"未能确认密钥或模型权限，请检查网络设置。";
                    }
                } catch (Newtonsoft.Json.JsonException) {
                    return "未收到有效的模型信息，请检查网络是否需要登录。";
                } catch (Exception ex) {
                    if (timeout.IsCancellationRequested) return "连接测试超时，请检查网络。";
                    switch (HandshakeFailure(ex)) {
                        case "client_tls_failed": return "TLS 握手失败。请检查系统更新和网络设置。";
                        case "client_cert_failed": return "HTTPS 证书校验失败。请检查系统时间和受信任的证书。";
                        case "client_dns_failed": return "无法解析 api.openai.com。请检查网络及 DNS 设置。";
                        case "client_proxy_failed": return "系统代理不可用，请检查代理设置。";
                        default: return "无法连接到 api.openai.com，请检查网络及防火墙。";
                    }
                }
            }
        }
        void EditKey() {
            if (active != null) { Note("请等待任务结束或先停止任务，再更改密钥。"); return; }
            using (var dlg=Sheet("OpenAI API 密钥",310))
            using (var stop=new CancellationTokenSource()) {
                // Size controls from the actual font so per-user text scaling
                // cannot hide the last character of a security-sensitive action.
                int unit=TextRenderer.MeasureText("密钥",dlg.Font).Height;
                int width=Math.Max(460,unit*25);
                dlg.AutoScaleMode=AutoScaleMode.None;
                dlg.AutoSize=true;
                dlg.AutoSizeMode=AutoSizeMode.GrowAndShrink;
                var layout=new TableLayoutPanel { AutoSize=true,AutoSizeMode=AutoSizeMode.GrowAndShrink,
                    ColumnCount=1,Padding=new Padding(unit),Margin=Padding.Empty };
                Label Caption(string text) => new Label { AutoSize=true,Text=text,MaximumSize=new Size(width,0),
                    Margin=new Padding(0,0,0,unit/2),UseMnemonic=false };
                Button KeyAction(string label,DialogResult value) => new Button { Text=label,AutoSize=true,
                    Margin=new Padding(0,0,unit/2,0),Padding=new Padding(8,3,8,3),DialogResult=value };
                var header=Caption(keys.Mode==0 ? "密钥只会发送给 OpenAI API。" :
                    (keys.Mode==2 ? "已从 Windows 凭据管理器读取密钥。" : "本次运行已设置密钥。")+
                    "留空可测试现有密钥，输入可更换。");
                var edit=new TextBox { Width=width,UseSystemPasswordChar=true,MaxLength=1280,AccessibleName="OpenAI API 密钥",
                    Margin=new Padding(0,0,0,unit/2) };
                var remember=new CheckBox { Text="保存到这台电脑的 Windows 凭据管理器",AutoSize=true,
                    Margin=new Padding(0,0,0,unit/3),Checked=keys.Mode==2 };
                var hint=Caption("未勾选时仅本次使用，原有凭据保持不变。");
                hint.ForeColor=SystemColors.GrayText;
                const string initial="测试只查询模型信息，不会发送聊天内容或生成回复。";
                var diagnostic=Caption(initial);
                diagnostic.MinimumSize=new Size(width,unit*3);
                diagnostic.AccessibleName="测试结果";
                var controls=new FlowLayoutPanel { AutoSize=true,AutoSizeMode=AutoSizeMode.GrowAndShrink,WrapContents=false,Margin=Padding.Empty };
                var test=KeyAction("测试连接",DialogResult.None);
                var save=KeyAction("使用密钥",DialogResult.OK);
                var cancel=KeyAction("取消",DialogResult.Cancel);
                var remove=KeyAction("移除密钥",DialogResult.No);
                remove.Visible=keys.Mode>0 || keys.Failed;
                save.Enabled=false;
                test.Enabled=keys.Mode>0;
                edit.TextChanged+=(s,e)=>{
                    diagnostic.Text=initial;
                    save.Enabled=!string.IsNullOrWhiteSpace(edit.Text);
                    test.Enabled=keys.Mode>0 || save.Enabled;
                };
                test.Click+=async (s,e)=>{
                    test.Enabled=save.Enabled=remove.Enabled=edit.Enabled=remember.Enabled=false;
                    diagnostic.Text="正在查询 GPT-6.3 Astra…";
                    string message=await Probe(edit.Text,stop.Token);
                    if (stop.IsCancellationRequested || dlg.IsDisposed) return;
                    diagnostic.Text=message;
                    test.Enabled=remove.Enabled=edit.Enabled=remember.Enabled=true;
                    save.Enabled=!string.IsNullOrWhiteSpace(edit.Text);
                };
                dlg.FormClosed+=(s,e)=>stop.Cancel();
                controls.Controls.AddRange(new Control[]{test,remove,cancel,save});
                layout.Controls.AddRange(new Control[]{header,edit,remember,hint,diagnostic,controls});
                dlg.Controls.Add(layout);
                dlg.AcceptButton=save;dlg.CancelButton=cancel;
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
