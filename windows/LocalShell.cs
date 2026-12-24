using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Newtonsoft.Json.Linq;

namespace Aether {
    sealed partial class Client {
        bool Grant(Resources r) {
            if (new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator)) {
                Note("请用普通权限重新启动 Aether Chat，再启用本机执行。");return false;
            }
            if (r.Files.Any(f=>f.Kind=="data")) { Note("请先移除云端计算数据附件。");return false; }
            using (var picker=new FolderBrowserDialog {
                Description="选择 PowerShell 起始目录。此目录不是文件访问边界。",
                SelectedPath=r.DirectoryPath??Environment.GetFolderPath(Environment.SpecialFolder.UserProfile) }) {
                if (picker.ShowDialog(this)!=DialogResult.OK || !Directory.Exists(picker.SelectedPath)) return false;
                var choice=MessageBox.Show(this,
                    "仅为当前对话开启本机完全访问？\n\nAstra 可以直接以当前账号运行 PowerShell、联网、读取、修改或删除文件，范围不限于所选目录。命令和输出会发送给 OpenAI，单条命令不再逐次询问。请只处理可信任务。\n\n起始目录为 "+
                    picker.SelectedPath+"\n\n退出应用或关闭此权限后失效。",
                    "开启本机完全访问",MessageBoxButtons.YesNo,MessageBoxIcon.Warning,MessageBoxDefaultButton.Button2);
                if (choice!=DialogResult.Yes) return false;
                r.DirectoryPath=picker.SelectedPath;
                return true;
            }
        }
        void Decide(JObject m) {
            var j=active;
            if (j==null || j.Id!=selected || j.Decision==null || j.Point==null ||
                Str(m["ticket"])!=Str(j.Point["ticket"]) || !Room(selected).Local) return;
            string choice=Str(m["choice"]);
            if (choice=="continue" || choice=="finish") j.Decision.TrySetResult(choice=="continue");
        }
        async Task<bool> Pause(Job j) {
            j.Point=JObject.FromObject(new {ticket=Guid.NewGuid().ToString("N"),requests=j.Requests,commands=j.Commands,
                failed=j.Failures,cost=j.Charge,partial=j.Missing,cents=j.Cents});
            j.Activity="已暂停计费请求 · 等待你决定是否继续";
            j.Decision=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            Progress(j,true);
            bool go=await j.Decision.Task;
            j.Point=null;j.Decision=null;
            j.Paid=j.Charge;j.RoundsAtCheck=j.Requests;j.CommandsAtCheck=j.Commands;
            return go;
        }
        static JObject FinishHere(Job j) {
            var result=new JObject { ["status"]="completed", ["output"]=new JArray(),
                ["ac_summary"]="已按你的选择收尾。已执行 "+j.Commands+" 条本机命令，"+j.Failures+" 条超时或返回非零状态。保留现有更改和执行记录，未再调用 API。" };
            Stamp(j,result);
            return result;
        }
        static bool Empty(JToken x) => x==null || x.Type==JTokenType.Null;
        static void CheckBatch(Job j,JObject[] calls) {
            foreach (var call in calls) {
                string id=Str(call["call_id"]);
                if (!Valid(id,"call_") || !j.Seen.Add(id) || Str(call["status"])!="completed" || !Empty(call["caller"]) ||
                    (!Empty(call["environment"]) && Str(call["environment"]?["type"])!="local")) throw new Problem(-6);
                var action=call["action"] as JObject;
                var commands=ListOf(action?["commands"]);
                if (commands.Count==0 || commands.Any(c=>Str(c).Length==0 || Str(c).Contains("\0") || Core.Utf8.GetByteCount(Str(c))>65536))
                    throw new Problem(-6);
                foreach (string k in new[]{"timeout_ms","max_output_length"})
                    if (!Empty(action[k]) && (action[k].Type!=JTokenType.Integer || (long)action[k]<=0)) throw new Problem(-6);
            }
        }
        static JObject Exit(int code,string stdout,string stderr) => JObject.FromObject(new { stdout,stderr,outcome=new { type="exit",exit_code=code } });
        async Task<JObject> LocalReply(Job j) {
            var raw=await Request(j,"responses",j.Body);
            string id=Str(raw["id"]);
            if (!Valid(id,"resp_") || !j.Seen.Add(id)) throw new Problem(-6);
            j.Remote=id;
            int polls=0,failures=0;
            while (Queued(raw)) {
                if (!Current(j)) throw new OperationCanceledException();
                ShowLive(j,raw);
                await Task.Delay(failures==0?Delay(++polls):Math.Min(30000,1500<<Math.Min(5,failures)),j.Stop.Token);
                try {
                    raw=await Request(j,"responses/"+id);
                    if (Str(raw["id"])!=id) throw new Problem(-6);
                    if (failures!=0) { j.Activity="连接已恢复 · 正在查询原任务";Progress(j,false); }
                    failures=0;
                } catch (Problem e) when (RetryGet(e.Status)) {
                    ++failures;
                    j.Activity="连接中断 · 正在重查原任务，不重复提交";
                    Progress(j,false);
                }
            }
            j.Remote=null;
            return raw;
        }
        async Task<JObject> RunLocal(Job j,Resources r) {
            var tools=ListOf(j.Body["tools"]);
            if (!r.Local || Str(j.Body["model"])!="gpt-6.3-astra" || (bool?)j.Body["store"]!=true ||
                (bool?)j.Body["stream"]==true || tools.Count(t=>Str(t["type"])=="shell")!=1 ||
                tools.Any(t=>Str(t["type"])=="code_interpreter" || (Str(t["type"])=="shell" && Str(t["environment"]?["type"])!="local")))
                throw new Problem(-6);
            while (Current(j) && r.Local) {
                j.Activity=j.Commands>0 ? "已执行 "+j.Commands+" 条命令 · 等待 Astra 继续" : "Astra 正在处理 · 本机工具已就绪";
                Progress(j,false);
                var raw=await LocalReply(j);
                if (!Current(j)) throw new OperationCanceledException();
                var output=ListOf(raw["output"]).OfType<JObject>().ToArray();
                if (output.Any(o=>Str(o["type"])=="shell_call_output")) throw new Problem(-6);
                var calls=output.Where(o=>Str(o["type"])=="shell_call").ToArray();
                var clean=Clean(j,raw);
                if (calls.Length==0 || Str(raw["status"])!="completed" || !Empty(raw["error"])) return clean;
                CheckBatch(j,calls);
                var batch=new JArray();
                bool defer=output.Any(o=>Str(o["type"])=="function_call" || Str(o["type"])=="mcp_approval_request");
                foreach (var call in calls) {
                    var action=call["action"];
                    var results=new JArray();
                    long max=(long?)action["max_output_length"]??4096, ms=(long?)action["timeout_ms"]??120000;
                    foreach (var entry in ListOf(action["commands"])) {
                        if (defer) { results.Add(Exit(125,"","Deferred pending user input."));continue; }
                        if (j.Commands-j.CommandsAtCheck>=16 && !await Pause(j)) return FinishHere(j);
                        if (!Current(j) || !r.Local) throw new OperationCanceledException();
                        string command=Str(entry);
                        string display=Cut(Redact(command,r).Replace("\r"," ").Replace("\n"," "),190);
                        ++j.Commands;
                        j.Activity="正在本机执行 · "+display;
                        Progress(j,true);
                        var result=await Execute(command,r,(int)Math.Min(max,6144),(int)Math.Min(ms,1800000),j.Stop.Token);
                        if (!Current(j)) throw new OperationCanceledException();
                        var outcome=result["outcome"];
                        string status=Str(outcome["type"])=="timeout"?"超时":"退出 "+outcome["exit_code"];
                        if ((int?)outcome["exit_code"]!=0) ++j.Failures;
                        j.Log.AppendLine("PS> "+display+"  ·  "+status);
                        while (j.Log.Length>9600) j.Log.Remove(0,j.Log.ToString().IndexOf('\n')+1);
                        results.Add(result);
                        Progress(j,true);
                    }
                    var reply=new JObject { ["type"]="shell_call_output",["call_id"]=call["call_id"],["output"]=results };
                    if (!Empty(action["max_output_length"])) reply["max_output_length"]=action["max_output_length"];
                    batch.Add(reply);
                }
                if (defer) {
                    if (gates.TryGetValue(j.Id,out var g)) g.Deferred=batch;
                    return clean;
                }
                if (Core.ac_pause(j.Charge-j.Paid,j.Requests-j.RoundsAtCheck,j.Commands-j.CommandsAtCheck,j.Cents)!=0 &&
                    !await Pause(j)) return FinishHere(j);
                if (!Current(j) || !r.Local) throw new OperationCanceledException();
                j.Body["previous_response_id"]=raw["id"];
                j.Body["input"]=batch;
            }
            throw new OperationCanceledException();
        }

        // Each command has a dedicated, non-elevated job object. Do not send
        // the script until the process belongs to that job. Bound both pipes.
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr attrs,string name);
        [DllImport("kernel32.dll")] static extern bool AssignProcessToJobObject(IntPtr job,IntPtr process);
        [DllImport("kernel32.dll")] static extern bool TerminateJobObject(IntPtr job,uint code);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
        static async Task<string> Drain(StreamReader stream,int limit) {
            var result=new StringBuilder();
            var b=new char[2048];
            int count;
            while ((count=await stream.ReadAsync(b,0,b.Length).ConfigureAwait(false))>0)
                if (result.Length<=limit) result.Append(b,0,Math.Min(count,limit+1-result.Length));
            return Cut(result.ToString(),limit);
        }
        string Redact(string s,Resources r) {
            s=keys.Filter(s);
            if (!string.IsNullOrEmpty(r.Token)) s=s.Replace(r.Token,"[已隐藏]");
            return Regex.Replace(s,@"\bsk-[A-Za-z0-9_-]{12,}","[已隐藏]");
        }
        async Task<JObject> Execute(string command,Resources r,int limit,int ms,CancellationToken stop) {
            var info=new ProcessStartInfo {
                FileName=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe"),
                Arguments="-NoLogo -NoProfile -NonInteractive -Command \"[Console]::InputEncoding=[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false); "+
                    "$script=[Console]::In.ReadToEnd(); & ([scriptblock]::Create($script)); if (!$?) { if ($LASTEXITCODE) { exit $LASTEXITCODE }; exit 1 }\"",
                WorkingDirectory=r.DirectoryPath,CreateNoWindow=true,UseShellExecute=false,
                RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true,
                StandardOutputEncoding=Encoding.UTF8,StandardErrorEncoding=Encoding.UTF8
            };
            foreach (var key in info.EnvironmentVariables.Keys.Cast<string>().ToArray())
                if (Regex.IsMatch(key,"(KEY|TOKEN|PASSWORD|SECRET|CREDENTIAL|AUTH|COOKIE)",RegexOptions.IgnoreCase)) info.EnvironmentVariables.Remove(key);
            IntPtr job=CreateJobObject(IntPtr.Zero,null);
            if (job==IntPtr.Zero) throw new Problem(-6);
            try {
                using (var p=new Process {StartInfo=info})
                using (var time=CancellationTokenSource.CreateLinkedTokenSource(stop)) {
                    stop.ThrowIfCancellationRequested();
                    if (!p.Start()) throw new Problem(-6);
                    if (!AssignProcessToJobObject(job,p.Handle)) { p.Kill();throw new Problem(-6); }
                    time.CancelAfter(ms);
                    using (time.Token.Register(()=>TerminateJobObject(job,1))) {
                        var stdout=Drain(p.StandardOutput,limit);
                        var stderr=Drain(p.StandardError,limit);
                        try {
                            byte[] b=Core.Utf8.GetBytes(command);
                            await p.StandardInput.BaseStream.WriteAsync(b,0,b.Length,time.Token);
                            p.StandardInput.Close();
                        } catch (Exception) when (time.IsCancellationRequested) {}
                        await Task.Run(()=>p.WaitForExit());
                        TerminateJobObject(job,1);
                        string output=Redact(await stdout,r),error=Redact(await stderr,r);
                        stop.ThrowIfCancellationRequested();
                        if (time.IsCancellationRequested) return JObject.FromObject(new { stdout=output,stderr=error,outcome=new {type="timeout"} });
                        return Exit(p.ExitCode,output,error);
                    }
                }
            } finally { TerminateJobObject(job,1);CloseHandle(job); }
        }
    }
}
