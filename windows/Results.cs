using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows.Forms;
using Newtonsoft.Json.Linq;

namespace Aether {
    sealed partial class Client {
        sealed class Gate {
            public string Ticket = Guid.NewGuid().ToString("N");
            public string Remote, Call;
            public JArray Questions, Approvals, Deferred = new JArray();
            public JObject Body;
        }
        static readonly Dictionary<string,string> Names = new Dictionary<string,string> {
            ["web_search_call"]="联网搜索", ["file_search_call"]="文件检索", ["code_interpreter_call"]="代码解释器",
            ["shell_call"]="托管 Shell", ["video_read_call"]="视频理解", ["video_metadata_call"]="视频元数据",
            ["tool_search_call"]="工具搜索", ["mcp_call"]="MCP", ["image_generation_call"]="图片生成"
        };
        static JObject Card(string kind,string text) => JObject.FromObject(new {kind,text=Cut(text,3000)});
        // Do not expose opaque items or private reasoning. Only summary_text and
        // assistant-facing commentary are valid entries in the progress panel.
        static IEnumerable<JObject> Reports(JObject raw) {
            foreach (var item in ListOf(raw["output"]).OfType<JObject>()) {
                bool reason = Str(item["type"])=="reasoning";
                if (!reason && (Str(item["type"])!="message" || Str(item["phase"])!="commentary")) continue;
                foreach (var part in ListOf(item[reason?"summary":"content"]).OfType<JObject>())
                    if (Str(part["type"])==(reason?"summary_text":"output_text") && Str(part["text"]).Length>0)
                        yield return Card(reason?"reasoning":"progress",Str(part["text"]));
            }
        }
        void ShowLive(Job j,JObject raw) {
            var reports = Reports(raw).Take(8).ToList();
            if (reports.Count==0) return;
            var text = Json(reports);
            if (text==j.LastProgress) return;
            j.LastProgress=text;
            Progress(j,false,reports);
        }
        static void Measure(Job j,JObject usage) {
            ++j.Requests;
            if (usage?["input_tokens"]?.Type!=JTokenType.Integer || usage?["output_tokens"]?.Type!=JTokenType.Integer) {
                j.Missing=true; return;
            }
            ulong input=(ulong)usage["input_tokens"], output=(ulong)usage["output_tokens"];
            ulong cached=(ulong?)(usage["input_tokens_details"] as JObject)?["cached_tokens"] ?? 0;
            if (cached>input || input>1000000000 || output>1000000000) { j.Missing=true; return; }
            j.Input+=input;j.Cached+=cached;j.Output+=output;
            j.Thinking+=(ulong?)(usage["output_tokens_details"] as JObject)?["reasoning_tokens"] ?? 0;
            j.Charge+=Core.ac_price(input,cached,output);
            j.Measured=true;
        }
        static void Stamp(Job j,JObject target,IEnumerable<JObject> extra=null) {
            var cards = new List<JObject>();
            if (j.Measured) {
                target["usage"]=JObject.FromObject(new {
                    input_tokens=j.Input,output_tokens=j.Output,total_tokens=j.Input+j.Output,
                    input_tokens_details=new {cached_tokens=j.Cached}, output_tokens_details=new {reasoning_tokens=j.Thinking}
                });
                cards.Add(JObject.FromObject(new {kind="meter",requests=j.Requests,cost=j.Charge,partial=j.Missing}));
            }
            if (j.Log.Length>0)
                cards.Add(JObject.FromObject(new {kind="code",name="本机 Shell · "+j.Commands+" 条命令",text=j.Log.ToString()}));
            if (extra!=null) cards.AddRange(extra);
            cards.AddRange(j.Cards.Where(c=>Str(c["kind"])=="question" || Str(c["kind"])=="approval"));
            // Keep recent activity, with a bounded receipt even for multi-day jobs.
            int bytes = Core.Utf8.GetByteCount(Json(cards));
            var more = new List<JObject>();
            foreach (var c in j.Cards.AsEnumerable().Reverse()) {
                if (Str(c["kind"])=="question" || Str(c["kind"])=="approval") continue;
                int n=Core.Utf8.GetByteCount(Json(c))+1;
                if (n+bytes>185000) continue;
                bytes+=n;more.Add(c);
            }
            more.Reverse();cards.AddRange(more);
            if (cards.Count>0) target["ac_details"]=Json(cards);
        }
        void Progress(Job j,bool save,IEnumerable<JObject> extra=null) {
            if (!Current(j)) return;
            var data = new JObject { ["checkpoint"]=save?1:0 };
            Stamp(j,data,extra);
            byte[] b=Encode(data);
            Core.ac_local_progress(app,j.Id,b,(ulong)b.Length);
        }
        static JArray Questions(JObject call) {
            if (!Valid(Str(call["call_id"]),"call_") || (call["status"]!=null && Str(call["status"])!="completed") ||
                Str(call["arguments"]).Length>14000) return null;
            try {
                var a=ListOf(Parse(Str(call["arguments"]))["questions"]);
                if (a.Count<1 || a.Count>3) return null;
                var result=new JArray();
                foreach (var q in a) {
                    string question=Str(q["question"]).Trim();
                    if (question.Length<1 || question.Length>900 || !(q["options"] is JArray opts) || opts.Count>4 ||
                        opts.Any(x=>Str(x).Trim().Length==0 || Str(x).Length>350)) return null;
                    result.Add(new JObject {["question"]=question,["options"]=opts});
                }
                return result;
            } catch { return null; }
        }
        static void Citations(Job j,JArray refs,HashSet<string> known) {
            foreach (var c in refs.OfType<JObject>()) {
                if (known.Count>=40) break;
                string kind=Str(c["type"]);
                if (kind=="url_citation") {
                    var u=PublicLink(Str(c["url"]));
                    if (u!=null && known.Add(u.AbsoluteUri))
                        j.Cards.Add(JObject.FromObject(new {kind="link",url=Str(c["url"]),host=u.Host,title=Cut(Str(c["title"]),180)}));
                } else if (kind=="file_citation" || kind=="container_file_citation") {
                    string file=Str(c["file_id"]), container=Str(c["container_id"]);
                    string name=Cut(Str(c["filename"]).Split('/','\\').Last(),160);
                    if (name.Length==0 || !known.Add(file)) continue;
                    if (kind=="file_citation") j.Cards.Add(JObject.FromObject(new {kind="reference",name}));
                    else if (Valid(container,"cntr_") && Valid(file,"cfile_")) j.Cards.Add(JObject.FromObject(new {kind="download",name,file,container}));
                }
            }
        }
        JObject Clean(Job j,JObject raw) {
            string status=Str(raw["status"]),rid=Str(raw["id"]);
            var messages=new JArray();
            var result=new JObject {["id"]=rid,["status"]=status,["output"]=messages};
            if (raw["error"] is JObject error) result["error"]=CleanError(Json(new {error}),j.Body)["error"];
            if (raw["incomplete_details"] is JObject d) result["incomplete_details"]=new JObject { ["reason"]=Str(d["reason"]) };
            Measure(j,raw["usage"] as JObject);
            var used=new HashSet<string>();
            var known=new HashSet<string>();
            var asks=new List<JObject>();
            var approvals=new JArray();
            string fallback = "";
            var activity=Reports(raw).Take(8).ToList();
            if (!j.Local && activity.Count>0) j.Cards.RemoveAll(c=>Str(c["kind"])=="progress" || Str(c["kind"])=="reasoning");
            j.Cards.AddRange(activity);
            foreach (var item in ListOf(raw["output"]).OfType<JObject>()) {
                string kind=Str(item["type"]),phase=Str(item["phase"]);
                if (Names.TryGetValue(kind,out var caption)) used.Add(j.Local && kind=="shell_call"?"本机 Shell":caption);
                if (kind=="message" && phase!="commentary") {
                    var bits=new JArray();
                    foreach (var p in ListOf(item["content"]).OfType<JObject>()) {
                        string type=Str(p["type"]);
                        if (type=="output_text") bits.Add(new JObject {["type"]=type,["text"]=Str(p["text"])});
                        if (type=="refusal") bits.Add(new JObject {["type"]=type,["refusal"]=Str(p["refusal"])});
                        Citations(j,ListOf(p["annotations"]),known);
                    }
                    messages.Add(new JObject {["type"]="message",["phase"]=phase,["content"]=bits});
                } else if (kind=="image_generation_call") {
                    try {
                        var png=Convert.FromBase64String(Str(item["result"]));
                        if (png.Length<24 || png.Length>33554432 || !png.Take(8).SequenceEqual(new byte[]{137,80,78,71,13,10,26,10})) throw new InvalidDataException();
                        string uuid=Guid.NewGuid().ToString("N");
                        SaveFile(Path.Combine(Images(j.Id),uuid+".png"),png);
                        j.Cards.Add(JObject.FromObject(new {kind="image",uuid}));
                        fallback="已生成图片。";
                    } catch { j.Cards.Add(Card("issue","未能保存图片，请检查生成状态和磁盘空间。")); }
                } else if (kind=="function_call" && Str(item["name"])=="request_user_input") asks.Add(item);
                else if (kind=="mcp_approval_request") approvals.Add(item);
                else if (kind=="code_interpreter_call" || (kind=="shell_call" && !j.Local)) {
                    string code=kind=="shell_call" ? string.Join("\n",ListOf(item["action"]?["commands"]).Select(Str)) : Str(item["code"]);
                    if (code.Length>0) j.Cards.Add(JObject.FromObject(new {kind="code",name=caption,text=Cut(code,2500)}));
                }
                if (Str(item["status"])=="failed" && caption!=null) j.Cards.Add(Card("issue",caption+" 未完成，请核对工具权限和输入。"));
            }
            if (used.Count>0) j.Cards.Add(JObject.FromObject(new {kind="used",names=used}));
            bool canContinue=j.Body!=null && Valid(rid,"resp_") && status=="completed" && !(raw["error"] is JObject);
            if (asks.Count>0 && status=="completed") {
                var questions=asks.Count==1?Questions(asks[0]):null;
                if (questions!=null) {
                    var call=asks[0];
                    var g=new Gate { Questions=questions,Call=Str(call["call_id"]),Remote=rid };
                    if (canContinue && approvals.Count==0) {
                        g.Body=(JObject)j.Body.DeepClone();
                        if ((bool?)g.Body["store"]!=true)
                            ListOf(g.Body["input"]).Add(new JObject {["type"]="function_call",["call_id"]=g.Call,["name"]="request_user_input",["arguments"]=call["arguments"]});
                        gates[j.Id]=g;
                    }
                    j.Cards.Add(JObject.FromObject(new {kind="question",questions,ticket=g.Ticket}));
                    fallback=string.Join("\n",questions.Select(q=>Str(q["question"])));
                } else fallback="无法读取提问格式，请让 Astra 重新提问。";
                if (approvals.Count>0) j.Cards.Add(Card("issue","未批准同时请求的远程操作。"));
            } else if (approvals.Count>0) {
                if (canContinue && approvals.Count<=30 && Room(j.Id).Server!=null &&
                    approvals.All(a=>Valid(Str(a["id"]),"mcpr_") && Str(a["server_label"])=="connected_mcp")) {
                    var g=new Gate { Approvals=approvals,Remote=rid,Body=(JObject)j.Body.DeepClone() };
                    gates[j.Id]=g;
                    j.Cards.Add(JObject.FromObject(new {kind="approval",ticket=g.Ticket,count=approvals.Count,name=Cut(Str(approvals[0]["name"]),100)}));
                    fallback="等待你审核远程 MCP 调用。";
                } else fallback="授权会话已结束或无效。未执行远程调用。";
            }
            if (fallback.Length>0) result["ac_summary"]=Cut(fallback,500);
            if (j.Cards.Count>140) j.Cards.RemoveRange(0,j.Cards.Count-140);
            Stamp(j,result);
            return result;
        }
        bool ReadyFor(Gate gate) => gate!=null && !Working && busy==0 && keys.Mode!=0 &&
            gates.TryGetValue(selected,out var currentGate) && currentGate==gate;
        void Continue(Gate gate,string label,JArray responses) {
            if (!ReadyFor(gate)) { Note("此次授权已失效，请检查密钥和当前对话。"); return; }
            var body=(JObject)gate.Body.DeepClone();
            if ((bool?)body["store"]==true) {
                body["previous_response_id"]=gate.Remote;
                body["input"]=new JArray();
            }
            var input=ListOf(body["input"]);
            foreach (var item in gate.Deferred) input.Add(item);
            foreach (var item in responses) input.Add(item);
            int mask=(int?)Turns.Last?["toolMask"]??0;
            if (((mask&32)!=0)!=Room(selected).Local) { Note("本机权限已更改，请重新发送。");return; }
            resume=body;
            try { ActionFor(new {action="send",id=selected,text=label,toolMask=mask}); }
            finally { resume=null; }
        }
        void Answer(JObject msg) {
            if (!gates.TryGetValue(selected,out var g) || g.Questions==null || g.Ticket!=Str(msg["ticket"])) return;
            var answers=ListOf(msg["answers"]);
            if (answers.Count!=g.Questions.Count || answers.Any(a=>Str(a).Trim().Length==0 || Str(a).Length>3000)) return;
            var output=new JObject {["type"]="function_call_output",["call_id"]=g.Call,["output"]=Json(new {answers})};
            Continue(g,string.Join("\n",answers.Select(Str)),new JArray(output));
        }
        void Review(string ticket) {
            if (!gates.TryGetValue(selected,out var g) || g.Ticket!=ticket || g.Approvals==null || !ReadyFor(g)) return;
            var responses=new JArray();
            int granted=0;
            foreach (var req in g.Approvals) {
                string args=Str(req["arguments"]);
                if (args.Length>50000 || args.IndexOf('\0')>=0) { Note("无法安全显示该请求，已停止授权。"); return; }
                using (var dialog=Sheet("审核 MCP 调用 · "+Room(selected).Server.Host,370)) {
                    var yes=Choice("允许一次",DialogResult.Yes,390,315);
                    var no=Choice("拒绝",DialogResult.No,285,315);
                    var cancel=Choice("稍后决定",DialogResult.Cancel,20,315);
                    dialog.Controls.AddRange(new Control[]{ new Label {Text="远程服务将收到下列参数，请检查工具名与全部内容。",Bounds=new System.Drawing.Rectangle(20,15,465,35)},
                        new TextBox { Multiline=true,ScrollBars=ScrollBars.Both,ReadOnly=true,WordWrap=false,Bounds=new System.Drawing.Rectangle(20,52,465,248),
                            Text=Json(new {server=Room(selected).Server.AbsoluteUri,name=Str(req["name"])})+"\r\n"+args },yes,no,cancel });
                    dialog.CancelButton=cancel;
                    var decision=dialog.ShowDialog(this);
                    if (decision!=DialogResult.Yes && decision!=DialogResult.No) return;
                    bool allow=decision==DialogResult.Yes;
                    if (allow) ++granted;
                    responses.Add(new JObject {["type"]="mcp_approval_response",["approval_request_id"]=req["id"],["approve"]=allow});
                }
            }
            Continue(g,"已审核 "+responses.Count+" 项 MCP 请求，允许 "+granted+" 项。",responses);
        }
    }
}
