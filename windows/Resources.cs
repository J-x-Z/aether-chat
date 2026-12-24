using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Newtonsoft.Json.Linq;

namespace Aether {
    sealed partial class Client {
        sealed class Asset {
            public string Token=Guid.NewGuid().ToString("N"),Kind,PathName,Remote;
            public DateTime Modified,Uploaded;
            public long Size;
        }
        sealed class Resources {
            public readonly List<Asset> Files=new List<Asset>();
            public string Store,Index,DirectoryPath,Token;
            public Uri Server;
            public bool Deferred=true;
            public ulong Cents=50;
            public bool Local => DirectoryPath!=null;
            public bool Attached => Server!=null || Store!=null || Files.Count!=0;
            public void ResetUploads() { Index=null;foreach (var f in Files) f.Remote=null; }
            public JObject View() => JObject.FromObject(new {
                files=Files.Select(f=>new {name=Path.GetFileName(f.PathName),token=f.Token,kind=f.Kind,uploaded=f.Remote!=null}),
                local=Local, directory=DirectoryPath, budgetCents=Cents,
                store=Store!=null,server=Server?.Host,deferred=Deferred
            });
        }
        static readonly Dictionary<string,string> Types=new Dictionary<string,string> {
            ["video"]="mp4",["image"]="jpg jpeg png webp",
            ["search"]="pdf txt md doc docx pptx html json c cpp cs css go java js php py rb sh tex ts",
            ["data"]="csv tsv xls xlsx json txt md pdf png jpg jpeg webp py zip dat xml html sql"
        };
        static readonly Dictionary<string,string> Mimes=new Dictionary<string,string> {
            [".png"]="image/png",[".jpeg"]="image/jpeg",[".jpg"]="image/jpeg",[".webp"]="image/webp",[".mp4"]="video/mp4",
            [".txt"]="text/plain",[".pdf"]="application/pdf",[".md"]="text/markdown",[".csv"]="text/csv",[".json"]="application/json"
        };
        void Attach(Resources r,string kind) {
            if (kind=="mcp" || kind=="store") {
                bool mcp=kind=="mcp";
                using (var dlg=Sheet(mcp?"连接远程 MCP 服务":"连接向量库",mcp?257:173)) {
                    var address=new TextBox {Bounds=new Rectangle(20,55,462,28), MaxLength=800};
                    var secret=new TextBox {Bounds=new Rectangle(20,141,462,28), UseSystemPasswordChar=true, MaxLength=6000, Visible=mcp};
                    var ok=Choice("连接",DialogResult.OK,390,dlg.ClientSize.Height-55);
                    var cancel=Choice("取消",DialogResult.Cancel,287,dlg.ClientSize.Height-55);
                    dlg.Controls.AddRange(new Control[]{new Label { Text=mcp?"公开 HTTPS 地址，不含用户名、密钥或查询参数":"当前 API 项目可访问的向量库 ID（vs_…）",Bounds=new Rectangle(20,18,460,32) },
                        address,new Label { Text="可选的 MCP 访问令牌，仅本次连接使用。服务地址与令牌将发送给 OpenAI。请勿输入 OpenAI 密钥。",
                            Bounds=new Rectangle(20,92,460,46),Visible=mcp },secret,ok,cancel });
                    dlg.AcceptButton=ok;dlg.CancelButton=cancel;
                    if (dlg.ShowDialog(this)!=DialogResult.OK) return;
                    var s=address.Text.Trim();
                    if (mcp) {
                        Uri u=PublicLink(s);
                        if (u==null || u.Scheme!="https" || u.Query!="" || u.Fragment!="" || u.IsLoopback ||
                            u.HostNameType!=UriHostNameType.Dns || !u.Host.Contains(".") || u.Host.EndsWith(".local") ||
                            u.Host.EndsWith(".localhost") || s.Any(char.IsWhiteSpace) ||
                            secret.Text.Trim().StartsWith("sk-",StringComparison.OrdinalIgnoreCase)) {
                            Note("请检查 HTTPS 地址和服务专用令牌。"); return;
                        }
                        r.Server=u;r.Token=secret.Text.Trim();r.Deferred=true;
                    } else if (Valid(s,"vs_")) r.Store=s;
                    else { Note("请检查向量库 ID。"); return; }
                }
            } else if (Types.TryGetValue(kind,out var exts)) {
                if (r.Local && kind=="data") return;
                using (var dialog=new OpenFileDialog { Filter="支持的文件|"+string.Join(";",exts.Split(' ').Select(x=>"*."+x)),Multiselect=true,
                    Title="添加附件 · 发送时上传到 OpenAI",RestoreDirectory=true,CheckFileExists=true }) {
                    if (dialog.ShowDialog(this)!=DialogResult.OK) return;
                    foreach (string path in dialog.FileNames) {
                        var f=new FileInfo(path);
                        if (!f.Exists || f.Attributes.HasFlag(FileAttributes.ReparsePoint) || f.Length==0 ||
                            !exts.Split(' ').Contains(f.Extension.TrimStart('.').ToLowerInvariant()) ||
                            r.Files.Count>=8 || r.Files.Sum(x=>x.Size)+f.Length>192*1048576L || f.Length>(kind=="video"?128:32)*1048576L) {
                            Note("未添加部分文件。最多 8 份共 192 MB，视频每份 128 MB，其他文件每份 32 MB。");continue;
                        }
                        if (kind=="search") r.Index=null;
                        r.Files.Add(new Asset { PathName=f.FullName, Size=f.Length, Modified=f.LastWriteTimeUtc, Kind=kind });
                    }
                }
            }
        }
        void Workspace(JObject m) {
            string op=Str(m["op"]), kind=Str(m["kind"]);
            var r=Room(selected);
            if (op=="answer") { Answer(m); return; }
            if (op=="decision") { Decide(m); return; }
            if (op=="result") { Result(m); return; }
            if (op=="localOff") {
                if (!r.Local) return;
                r.DirectoryPath=null;
                gates.Remove(selected);
                if (active?.Id==selected && active.Local) ActionFor(new {action="stop",id=selected});
                RefreshState();return;
            }
            if (Working) { Note("请先等待此对话完成。"); return; }
            switch (op) {
                case "budget":
                    ulong cents=(ulong?)m["value"]??0;
                    if (new ulong[]{25,50,100,200}.Contains(cents)) r.Cents=cents;
                    RefreshState();return;
                case "localOn": case "directory":
                    if (!Grant(r)) return;
                    break;
                case "add": Attach(r,kind);break;
                case "docs": r.Server=new Uri("https://developers.openai.com/mcp");r.Token=null;r.Deferred=true;break;
                case "defer": r.Deferred=(bool?)m["value"]==true;break;
                case "remove":
                    if (kind=="mcp") { r.Server=null;r.Token=null; }
                    else if (kind=="store") r.Store=null;
                    else {
                        string token=Str(m["token"]);
                        if (r.Files.Any(x=>x.Token==token && x.Kind=="search")) r.Index=null;
                        r.Files.RemoveAll(x=>x.Token==token);
                    }
                    break;
                default:return;
            }
            gates.Remove(selected);
            RefreshState();
        }
        async Task Prepare(Job j,Resources r) {
            if (!r.Attached) return;
            foreach (var f in r.Files) {
                if (f.Remote!=null) {
                    if (DateTime.UtcNow-f.Uploaded>=TimeSpan.FromHours(48)) throw new Problem("client_upload_failed");
                    continue;
                }
                try {
                    var file=new FileInfo(f.PathName);
                    if (file.Attributes.HasFlag(FileAttributes.ReparsePoint) || file.LastWriteTimeUtc!=f.Modified || file.Length!=f.Size)
                        throw new Problem("client_upload_failed");
                    using (var form=new MultipartFormDataContent()) {
                        form.Add(new StringContent("user_data"),"purpose");
                        form.Add(new StringContent("created_at"),"expires_after[anchor]");
                        form.Add(new StringContent("172800"),"expires_after[seconds]");
                        var part=new StreamContent(file.Open(FileMode.Open,FileAccess.Read,FileShare.Read));
                        string ext=file.Extension.ToLowerInvariant();
                        part.Headers.ContentType=new MediaTypeHeaderValue(Mimes.TryGetValue(ext,out var mime)?mime:"application/octet-stream");
                        form.Add(part,"file",file.Name);
                        var record=await Request(j,"files",null,form);
                        if (!Valid(Str(record["id"]),"file-") && !Valid(Str(record["id"]),"file_")) throw new Problem("client_upload_failed");
                        f.Remote=Str(record["id"]);f.Uploaded=DateTime.UtcNow;
                    }
                } catch (OperationCanceledException) { throw; }
                catch { throw new Problem("client_upload_failed"); }
                if (!Current(j)) throw new OperationCanceledException();
                RefreshState();
            }
            var tools=ListOf(j.Body["tools"]);
            var docs=r.Files.Where(x=>x.Kind=="search").Select(x=>x.Remote).ToArray();
            var vectors=new JArray();
            if (r.Store!=null) vectors.Add(r.Store);
            if (docs.Length>0) {
                try {
                    for (int i=0;i<100;i++) {
                        if (r.Index==null) {
                            var res=await Request(j,"vector_stores",JObject.FromObject(new {
                                name="Aether Chat · Temporary",file_ids=docs,expires_after=new {anchor="last_active_at",days=1}
                            }));
                            if (!Valid(Str(res["id"]),"vs_")) throw new Problem("client_index_failed");
                            r.Index=Str(res["id"]);
                        }
                        var info=await Request(j,"vector_stores/"+r.Index);
                        if (Str(info["status"])=="expired" && i==0) { r.Index=null;continue; }
                        if ((int?)info["file_counts"]?["failed"]>0 || (int?)info["file_counts"]?["cancelled"]>0)
                            throw new Problem("client_index_failed");
                        if (Str(info["status"])=="completed" && (int?)info["file_counts"]?["completed"]==docs.Length) {
                            vectors.Add(r.Index);break;
                        }
                        if (i==99) throw new Problem("client_index_failed");
                        await Task.Delay(1500,j.Stop.Token);
                    }
                } catch (OperationCanceledException) { throw; }
                catch { throw new Problem("client_index_failed"); }
            }
            if (vectors.Count>0) tools.Add(JObject.FromObject(new {type="file_search",max_num_results=5,vector_store_ids=vectors}));
            var data=r.Files.Where(x=>x.Kind=="data").Select(x=>x.Remote).ToArray();
            if (data.Length>0) {
                var tool=tools.FirstOrDefault(t=>Str(t["type"])=="shell" || Str(t["type"])=="code_interpreter");
                if (tool==null || j.Local) throw new Problem("client_upload_failed");
                tool[Str(tool["type"])=="shell"?"environment":"container"]["file_ids"]=new JArray(data);
            }
            if (r.Files.Any(x=>x.Kind=="video" || x.Kind=="image")) {
                var message=ListOf(j.Body["input"]).Last;
                if (Str(message?["role"])!="user" || Str(message["content"]).Length==0) throw new Problem("client_upload_failed");
                var parts=new JArray(new JObject {["type"]="input_text",["text"]=message["content"]});
                if (r.Files.Any(x=>x.Kind=="video")) tools.Add(JObject.FromObject(new {type="video_read",execution="server"}));
                foreach (var f in r.Files) {
                    if (f.Kind=="video") parts.Add(JObject.FromObject(new {type="input_video_reference",execution="server",file_id=f.Remote}));
                    if (f.Kind=="image") parts.Add(JObject.FromObject(new {type="input_image",file_id=f.Remote,detail="auto"}));
                }
                message["content"]=parts;
            }
            if (r.Server!=null) {
                var server=JObject.FromObject(new {
                    type="mcp",server_label="connected_mcp",server_description="Remote tools from "+r.Server.Host,
                    server_url=r.Server.AbsoluteUri,require_approval="always"
                });
                if (!string.IsNullOrEmpty(r.Token)) server["authorization"]=r.Token;
                if (r.Deferred) {
                    server["defer_loading"]=true;
                    tools.Add(JObject.FromObject(new {type="tool_search",execution="server"}));
                }
                tools.Add(server);
                j.Body["store"]=true;
                j.Body.Remove("stream");
            }
            j.Body["tools"]=tools;
        }
        void Result(JObject m) {
            int turn=(int?)m["turn"]??-1,index=(int?)m["index"]??-1;
            if (turn<0 || turn>=Turns.Count || index<0) return;
            var cards=JArray.Parse(Str(Turns[turn]["details"]));
            if (index>=cards.Count || !(cards[index] is JObject c)) return;
            string op=Str(m["kind"]),kind=Str(c["kind"]);
            if (kind=="link" && op=="open") OpenLink(Str(c["url"]));
            else if (kind=="approval" && op=="review" && turn==Turns.Count-1) Review(Str(c["ticket"]));
            else if (kind=="image" && (op=="preview" || op=="save")) {
                string uuid=Str(c["uuid"]);
                if (!Guid.TryParseExact(uuid,"N",out _)) return;
                string path=Path.Combine(Images(selected),uuid+".png");
                if (op=="preview") {
                    string data=File.Exists(path)?Convert.ToBase64String(File.ReadAllBytes(path)):"";
                    Emit(new {type="picture",uuid,data});
                } else SaveAs("Aether-"+uuid.Substring(0,8)+".png",File.ReadAllBytes(path));
            } else if (kind=="download" && op=="download") _=Download(c);
        }
        void SaveAs(string file,byte[] data) {
            var safe=new string(file.Where(ch=>!Path.GetInvalidFileNameChars().Contains(ch)).ToArray()).Trim('.');
            using (var dialog=new SaveFileDialog { FileName=safe,OverwritePrompt=true,RestoreDirectory=true,AddExtension=false }) {
                if (dialog.ShowDialog(this)==DialogResult.OK) {
                    File.WriteAllBytes(dialog.FileName,data);
                    Note("已保存。");
                }
            }
        }
        async Task Download(JObject card) {
            string c=Str(card["container"]), f=Str(card["file"]);
            if (!Valid(c,"cntr_") || !Valid(f,"cfile_")) return;
            try {
                using (var msg=new HttpRequestMessage(HttpMethod.Get,"https://api.openai.com/v1/containers/"+c+"/files/"+f+"/content"))
                using (var cts=new CancellationTokenSource(TimeSpan.FromMinutes(4))) {
                    keys.Authorize(msg);
                    using (var res=await network.SendAsync(msg,HttpCompletionOption.ResponseHeadersRead,cts.Token)) {
                        res.EnsureSuccessStatusCode();
                        var data=await Bytes(res.Content,134217728,cts.Token);
                        if (!closing) SaveAs(Str(card["name"]),data);
                    }
                }
            } catch { Note("无法下载文件。请检查密钥及云端容器是否已过期。"); }
        }
    }
}
