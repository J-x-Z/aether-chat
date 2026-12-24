using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

// csc alone does not emit TargetFrameworkAttribute. Without this, Framework
// treats us as a legacy client and can limit HTTPS to SSL 3.0 / TLS 1.0.
[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.8")]
[assembly: System.Reflection.AssemblyVersion("1.5.1.0")]
[assembly: System.Reflection.AssemblyTitle("Aether Chat")]
[assembly: System.Reflection.AssemblyCompany("Fallenstar.Studio")]

namespace Aether {
    static class Core {
        const string Lib = "AetherCore.dll";
        [DllImport("kernel32.dll")] internal static extern bool SetDefaultDllDirectories(uint flags);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        internal delegate ulong Host(int op, ulong id, IntPtr ptr, ulong size);
        [DllImport(Lib)] internal static extern int ac_boot(Host host);
        [DllImport(Lib)] internal static extern void ac_refresh(IntPtr app);
        [DllImport(Lib)] internal static extern void ac_quit(IntPtr app);
        [DllImport(Lib)] internal static extern void ac_action(IntPtr app, byte[] bytes, ulong len);
        [DllImport(Lib)] internal static extern int ac_restore(IntPtr app, ulong id, byte[] bytes, ulong len);
        [DllImport(Lib)] internal static extern int ac_poll(IntPtr app, ulong id, int code, byte[] bytes, ulong len, int cancel);
        [DllImport(Lib)] internal static extern int ac_chunk(IntPtr app, byte[] bytes, ulong len);
        [DllImport(Lib)] internal static extern void ac_end(IntPtr app, int code, byte[] bytes, ulong len);
        [DllImport(Lib)] internal static extern void ac_limits(IntPtr app, byte[] bytes, ulong len);
        [DllImport(Lib)] internal static extern void ac_local_progress(IntPtr app, ulong id, byte[] bytes, ulong len);
        [DllImport(Lib)] internal static extern int ac_sky(double seconds, [Out] float[] data, ulong len);
        [DllImport(Lib)] internal static extern int ac_wave(double seconds, [Out] float[] data, ulong len);
        [DllImport(Lib)] internal static extern ulong ac_price(ulong input, ulong cached, ulong output);
        [DllImport(Lib)] internal static extern int ac_pause(ulong cost, ulong requests, ulong commands, ulong cents);

        public static readonly string Base = AppDomain.CurrentDomain.BaseDirectory;
        public static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
        public static readonly Host Callback = Dispatch;
        static Client current;
        static IntPtr Pin(string text) {
            byte[] b = Utf8.GetBytes(text + "\0");
            IntPtr p = Marshal.AllocHGlobal(b.Length);
            Marshal.Copy(b, 0, p, b.Length);
            return p;
        }
        static IntPtr toolchain, skill;
        static int Start(ulong id) {
            toolchain = Pin("Windows x64。应用已内置 AetherLang 运行时。外部编译器版本待用 aethc -V 检查。");
            skill = Pin(File.ReadAllText(Path.Combine(Base, "cocoa-way.md"), Utf8));
            try {
                using (current = new Client(new IntPtr(unchecked((long)id)))) {
#if AC_TEST
                    return current.Test();
#else
                    Application.Run(current);
                    return current.ExitCode;
#endif
                }
            } finally {
                current = null;
                Marshal.FreeHGlobal(toolchain);
                Marshal.FreeHGlobal(skill);
            }
        }
        static ulong Dispatch(int op, ulong id, IntPtr ptr, ulong n) {
            try {
                if (op == 0) return (ulong)Start(id);
                if (op == 1) return (ulong)DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                if (op == 13 || op == 14) return (ulong)(op == 13 ? toolchain : skill).ToInt64();
                if (op == 8) {
                    while (n < 16384 && Marshal.ReadByte(ptr, (int)n) != 0) ++n;
                }
                byte[] bytes = new byte[checked((int)n)];
                if (n > 0) Marshal.Copy(ptr, bytes, 0, bytes.Length);
                return current.Host(op, id, bytes);
            } catch (Exception e) {
#if AC_TEST
                Console.Error.WriteLine(e);
#endif
                if (op == 0) {
                    if (e is UnauthorizedAccessException) return 3;
                    return 2;
                }
                current?.HandleFailure(op);
                return 0;
            }
        }

        [STAThread] static int Main() {
            try {
                SetDefaultDllDirectories(0x1000);
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
#if AC_TEST
                return ac_boot(Callback);
#else
                using (var mutex = new System.Threading.Mutex(true, @"Local\Fallenstar.AetherChat", out bool first)) {
                    if (!first) {
                        MessageBox.Show("Aether Chat 已经打开。", "Aether Chat");
                        return 0;
                    }
                    int result = ac_boot(Callback);
                    if (result == 2 || result == 3) throw new IOException();
                    return result;
                }
#endif
            } catch (Exception e) {
#if AC_TEST
                Console.Error.WriteLine(e);
#else
                _ = e;
                MessageBox.Show("无法启动 Aether Chat。请确认已完整安装 x64 版，可写入本地应用数据目录，并安装 Microsoft Edge WebView2 运行时。", "Aether Chat");
#endif
                return 1;
            }
        }
    }

    sealed partial class Client : Form {
        internal int ExitCode = 0;
        readonly IntPtr app;
        readonly string home;
        readonly Dictionary<ulong, Resources> rooms = new Dictionary<ulong, Resources>();
        readonly Dictionary<ulong, Gate> gates = new Dictionary<ulong, Gate>();
        JObject snapshot = new JObject();
        ulong selected, busy;
        bool closing, ready, unreadable;
        Job active;
        JObject resume;
        string Threads => Path.Combine(home, "Threads");
        string ThreadPath(ulong id) => Path.Combine(Threads, id + ".json");
        string Images(ulong id) => Path.Combine(home, "Images", id.ToString());
        static JArray ListOf(JToken x) => x as JArray ?? new JArray();
        static string Str(JToken x) => x?.Type == JTokenType.String ? (string)x : "";
        static string Json(object x) => JsonConvert.SerializeObject(x, Formatting.None);
        static byte[] Encode(object obj) => Core.Utf8.GetBytes(Json(obj));
        static JObject Parse(string text) {
            using (var r = new JsonTextReader(new StringReader(text)) { DateParseHandling = DateParseHandling.None, MaxDepth = 96 }) {
                var obj = JObject.Load(r, new JsonLoadSettings { DuplicatePropertyNameHandling = DuplicatePropertyNameHandling.Error });
                if (r.Read()) throw new InvalidDataException();
                return obj;
            }
        }
        static string Cut(string s, int max) {
            if (s == null || s.Length <= max) return s ?? "";
            return s.Substring(0, max - (char.IsHighSurrogate(s[max-1]) ? 1 : 0)) + "…";
        }
        static bool Valid(string id, string prefix) => id != null && id.Length > prefix.Length &&
            id.Length <= 192 && id.StartsWith(prefix, StringComparison.Ordinal) && Regex.IsMatch(id, @"\A[A-Za-z0-9_-]+\z");
        Resources Room(ulong id) {
            if (!rooms.TryGetValue(id, out var r)) rooms[id] = r = new Resources();
            return r;
        }
        void ActionFor(object obj) {
            byte[] b = Encode(obj);
            Core.ac_action(app, b, (ulong)b.Length);
        }
        void RefreshState() { if (!closing) Core.ac_refresh(app); }
        void Note(string text) => Emit(new { type = "note", text });
        void UpdateSnapshot(JObject state) {
            ulong next = (ulong?)(state["chat"] as JObject)?["id"] ?? 0;
            if (next != 0 && selected == 0 && (bool?)state["sent"] == true && rooms.TryGetValue(0, out var draft)) {
                rooms[next] = draft;
                rooms.Remove(0);
            }
            selected = next;
            busy = (ulong?)state["busy"] ?? 0;
            snapshot = state;
            state["resources"] = Room(next).View();
            state["version"] = typeof(Client).Assembly.GetName().Version.ToString(3);
            if (gates.TryGetValue(next, out var g)) state["gate"] = g.Ticket;
            if (active != null && active.Id == next) {
                state["checkpoint"] = active.Point;
                state["localActivity"] = active.Activity;
            }
            Emit(new { type = "state", value = state });
        }
        internal ulong Host(int op, ulong id, byte[] b) {
            string TextOf() => Core.Utf8.GetString(b);
            switch (op) {
                case 2: return (ulong)keys.Mode;
                case 3: BeginInvoke(new Action(EditKey)); break;
                case 4: Watch(id, TextOf()); break;
                case 5: CancelBackground(id); break;
                case 6: UpdateSnapshot(Parse(TextOf())); break;
                case 7: Emit(new { type = "delta", id, text = TextOf() }); break;
                case 8: Note(TextOf()); break;
                case 9: SaveFile(ThreadPath(id), b); return 1;
                case 10:
                    File.Delete(ThreadPath(id));
                    rooms.Remove(id);
                    gates.Remove(id);
                    try {
                        var d = new DirectoryInfo(Images(id));
                        if (d.Exists && !d.Attributes.HasFlag(FileAttributes.ReparsePoint)) {
                            foreach (var f in d.EnumerateFiles("*.png")) {
                                if (Guid.TryParseExact(Path.GetFileNameWithoutExtension(f.Name), "N", out _)) f.Delete();
                            }
                            d.Delete(false);
                        }
                    } catch { Note("对话已删除，部分图片未能清理。"); }
                    return 1;
                case 11: Submit(id, resume ?? Parse(TextOf()), resume != null); break;
                case 12: StopActive(); break;
            }
            return 0;
        }
        internal void HandleFailure(int op) {
            try {
                if (closing || IsDisposed || !IsHandleCreated) return;
                BeginInvoke(new Action(() => {
                    if (closing) return;
                    if (op == 11 && busy != 0) {
                        resume = null;
                        Core.ac_end(app, -4, Array.Empty<byte>(), 0);
                    }
                    Note("未完成这次操作，已保留现有对话。");
                }));
            } catch { }
        }
        static void SaveFile(string path, byte[] bytes) {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            string tmp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                File.WriteAllBytes(tmp, bytes);
                if (File.Exists(path)) File.Replace(tmp, path, null);
                else File.Move(tmp, path);
            } finally { if (File.Exists(tmp)) File.Delete(tmp); }
        }
        void Restore() {
            Directory.CreateDirectory(Threads);
            foreach (FileInfo f in new DirectoryInfo(Threads).EnumerateFiles("*.json")) {
                try {
                    if (!ulong.TryParse(Path.GetFileNameWithoutExtension(f.Name), out var id) ||
                        f.Length > 16777216 || f.Attributes.HasFlag(FileAttributes.ReparsePoint)) { unreadable = true; continue; }
                    byte[] b = File.ReadAllBytes(f.FullName);
                    if (Core.ac_restore(app, id, b, (ulong)b.Length) == 0) unreadable = true;
                } catch { unreadable = true; }
            }
        }
    }
}
