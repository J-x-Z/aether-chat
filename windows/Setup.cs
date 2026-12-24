using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyVersion("1.5.1.0")]
[assembly: AssemblyTitle("Aether Chat Setup")]
[assembly: AssemblyCompany("Fallenstar.Studio")]

namespace Aether {
    static class Setup {
        const string Title="Aether Chat";
        const string Version="1.5.1";
        const string UninstallKey=@"Software\Microsoft\Windows\CurrentVersion\Uninstall\Fallenstar.AetherChat";
        static readonly string ProgramDir=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Programs",Title);
        static readonly string Shortcut=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs),Title+".lnk");
        static readonly string[] Files={
            "AetherChat.exe","AetherChat.exe.config","Uninstall.exe","Uninstall.exe.config","AetherCore.dll",
            "Microsoft.Web.WebView2.Core.dll","Microsoft.Web.WebView2.WinForms.dll","WebView2Loader.dll","Newtonsoft.Json.dll",
            "LICENSE.txt","cocoa-way.md","Licenses/WebView2-LICENSE.txt","Licenses/WebView2-NOTICE.txt",
            "Licenses/Newtonsoft.Json-LICENSE.md","Licenses/AetherLang-Apache-2.0.txt",
            "ui/agent.js","ui/agent.css","ui/chat.css","ui/chat.js","ui/format.js","ui/index.html","ui/mark-night.svg",
            "ui/sky.js","ui/tools.css","ui/tools.js"
        };
        static bool Confirm(string message) => MessageBox.Show(message,Title+" "+Version,MessageBoxButtons.YesNo,
            MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)==DialogResult.Yes;
        static void Check(string root,bool strict) {
            if (!Directory.Exists(root)) return;
            foreach (var dir in new[]{root,Path.Combine(root,"Licenses"),Path.Combine(root,"ui")})
                if (Directory.Exists(dir) && File.GetAttributes(dir).HasFlag(FileAttributes.ReparsePoint)) throw new IOException();
            if (!strict) return;
            foreach (var p in Directory.EnumerateFileSystemEntries(root,"*",SearchOption.TopDirectoryOnly)) {
                string file=Path.GetFileName(p);
                if (Directory.Exists(p)) {
                    if (file!="ui" && file!="Licenses") throw new IOException();
                    foreach (var child in Directory.EnumerateFileSystemEntries(p)) {
                        if (Directory.Exists(child) || !Files.Contains(file+"/"+Path.GetFileName(child))) throw new IOException();
                    }
                } else if (!Files.Contains(file)) throw new IOException();
            }
            if (Directory.EnumerateFileSystemEntries(root).Any() && !File.Exists(Path.Combine(root,"AetherChat.exe"))) throw new IOException();
        }
        // Never remove an unrecognized file or touch the user's profile, threads or credentials.
        static void RemoveFiles(string root) {
            if (!Directory.Exists(root)) return;
            Check(root,false);
            foreach (string name in Files) File.Delete(Path.Combine(root,name));
            foreach (string name in new[]{"ui","Licenses",""}) {
                string d=Path.Combine(root,name);
                if (Directory.Exists(d) && !Directory.EnumerateFileSystemEntries(d).Any()) Directory.Delete(d);
            }
        }
#if REMOVE
        static int Remove() {
            if (!string.Equals(Path.GetFullPath(Application.ExecutablePath),
                Path.Combine(ProgramDir,"Uninstall.exe"),StringComparison.OrdinalIgnoreCase)) {
                MessageBox.Show("免安装版无需卸载。退出应用后移除解压的程序文件夹即可。",Title);
                return 0;
            }
            if (!Confirm("卸载 Aether Chat？\n\n本地对话与 Windows 凭据管理器中的密钥会保留。如需删除密钥，请在卸载前到应用中移除。")) return 0;
            Check(ProgramDir,false);
            // Windows allows renaming a running executable on the same volume.
            string moved=Path.Combine(Path.GetDirectoryName(ProgramDir),".aether-remove-"+Guid.NewGuid().ToString("N")+".exe");
            File.Move(Application.ExecutablePath,moved);
            RemoveFiles(ProgramDir);
            File.Delete(Shortcut);
            Registry.CurrentUser.DeleteSubKeyTree(UninstallKey,false);
            var start=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"cmd.exe"),
                "/d /q /c \"for /L %i in (1,1,8) do @(if exist \"%AC_REMOVE%\" (ping.exe -n 2 127.0.0.1 >nul & del /q \"%AC_REMOVE%\"))\"") {
                UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=Environment.SystemDirectory };
            start.EnvironmentVariables["AC_REMOVE"]=moved;
            Process.Start(start);
            return 0;
        }
#else
        static void Extract(string directory) {
            if (Directory.Exists(directory)) throw new IOException();
            Directory.CreateDirectory(directory);
            using (var data=Assembly.GetExecutingAssembly().GetManifestResourceStream("Payload.zip")) {
                using (var sha=SHA256.Create()) {
                    string digest=BitConverter.ToString(sha.ComputeHash(data)).Replace("-","").ToLowerInvariant();
                    if (digest!=Payload.Hash) throw new InvalidDataException();
                }
                data.Position=0;
                var allowed=new HashSet<string>(Files,StringComparer.Ordinal);
                using (var zip=new ZipArchive(data,ZipArchiveMode.Read)) {
                    foreach (var part in zip.Entries) {
                        if (!allowed.Remove(part.FullName)) throw new InvalidDataException();
                        string target=Path.Combine(directory,part.FullName);
                        Directory.CreateDirectory(Path.GetDirectoryName(target));
                        using (var f=new FileStream(target,FileMode.CreateNew,FileAccess.Write))
                        using (var src=part.Open()) src.CopyTo(f);
                    }
                }
                if (allowed.Count!=0) throw new InvalidDataException();
            }
        }
        static void Register(string root,string link,bool test) {
            string exe=Path.Combine(root,"AetherChat.exe");
            Directory.CreateDirectory(Path.GetDirectoryName(link));
            dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell",true));
            dynamic shortcut=shell.CreateShortcut(link);
            try {
                shortcut.TargetPath=exe;
                shortcut.WorkingDirectory=root;
                shortcut.IconLocation=exe+",0";
                shortcut.Description=Title;
                shortcut.Save();
            } finally { Marshal.FinalReleaseComObject(shortcut);Marshal.FinalReleaseComObject(shell); }
            if (test) return;
            using (var reg=Registry.CurrentUser.CreateSubKey(UninstallKey)) {
                reg.SetValue("DisplayName",Title);
                reg.SetValue("Publisher","Fallenstar.Studio");
                reg.SetValue("DisplayIcon",exe);
                reg.SetValue("DisplayVersion",Version);
                reg.SetValue("InstallLocation",root);
                reg.SetValue("URLUpdateInfo","https://github.com/J-x-Z/aether-chat/releases/latest");
                reg.SetValue("UninstallString","\""+Path.Combine(root,"Uninstall.exe")+"\"");
                reg.SetValue("NoModify",1);
                reg.SetValue("NoRepair",1);
            }
        }
        static void Install(string root,string link,bool test) {
            string suffix=Guid.NewGuid().ToString("N");
            string stage=root+".stage-"+suffix,old=root+".prior-"+suffix;
            Check(root,true);
            bool previous=Directory.Exists(root);
            try {
                Extract(stage);
                if (previous) Directory.Move(root,old);
                try {
                    Directory.Move(stage,root);
                    Register(root,link,test);
                } catch {
                    if (Directory.Exists(root)) Directory.Move(root,stage);
                    if (previous) Directory.Move(old,root);
                    throw;
                }
                if (previous) RemoveFiles(old);
            } finally { if (Directory.Exists(stage)) RemoveFiles(stage); }
        }
        // Exercise the real payload, upgrade path, shortcut and cleanup in an
        // isolated temporary tree. Never register or launch an application.
        static int Verify() {
            string dir=Path.Combine(Path.GetTempPath(),"Aether-Verify-"+Guid.NewGuid().ToString("N"));
            string root=Path.Combine(dir,Title),link=Path.Combine(dir,Title+".lnk");
            Directory.CreateDirectory(dir);
            try {
                Install(root,link,true);
                Install(root,link,true);
                if (Files.Any(f=>!File.Exists(Path.Combine(root,f))) || !File.Exists(link)) return 4;
                if (AssemblyName.GetAssemblyName(Path.Combine(root,"AetherChat.exe")).Version.ToString(3)!=Version) return 5;
                return 0;
            } finally {
                RemoveFiles(root);
                File.Delete(link);
                Directory.Delete(dir);
            }
        }
#endif
        [STAThread] static int Main(string[] args) {
            bool verify=args.Length==1 && args[0]=="--verify";
            try {
#if !REMOVE
                if (verify) return Verify();
#endif
                if (args.Length!=0) return 1;
                Application.EnableVisualStyles();
                if (new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator)) {
                    MessageBox.Show("请使用普通权限启动，安装程序仅为当前账号修改设置。",Title);return 1;
                }
                using (var mutex=new Mutex(true,@"Local\Fallenstar.AetherChat",out bool first)) {
                    if (!first) { MessageBox.Show("请先退出正在运行的 Aether Chat。",Title);return 2; }
#if REMOVE
                    return Remove();
#else
                    bool update=File.Exists(Path.Combine(ProgramDir,"AetherChat.exe"));
                    string action=update?"更新":"安装";
                    if (!Confirm("为当前用户"+action+" Aether Chat "+Version+"？\n\n"+ProgramDir+
                        "\n\n将在开始菜单创建快捷方式。聊天记录和密钥设置将保留。需要 Microsoft Edge WebView2 运行时。")) return 0;
                    Install(ProgramDir,Shortcut,false);
                    mutex.ReleaseMutex();
                    if (MessageBox.Show(action+"完成。现在打开 Aether Chat？",Title,MessageBoxButtons.YesNo,MessageBoxIcon.Information)==DialogResult.Yes)
                        Process.Start(new ProcessStartInfo(Path.Combine(ProgramDir,"AetherChat.exe")) {WorkingDirectory=ProgramDir,UseShellExecute=false});
                    return 0;
#endif
                }
            } catch {
                if (!verify) MessageBox.Show("操作未完成。请退出 Aether Chat 并检查程序目录、写入权限和下载文件完整性。",Title);
                return 3;
            }
        }
    }
}
