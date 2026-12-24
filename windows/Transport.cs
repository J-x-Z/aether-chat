using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Newtonsoft.Json.Linq;

namespace Aether {
    sealed partial class Client {
        sealed class Job {
            public ulong Id;
            public string Remote, Activity;
            public JObject Body, Point;
            public bool Local, CancelPending, SkipPreparation;
            public CancellationTokenSource Stop = new CancellationTokenSource();
            public CancellationTokenSource Wait;
            public TaskCompletionSource<bool> Decision;
            public readonly HashSet<string> Seen = new HashSet<string>();
            public readonly List<JObject> Cards = new List<JObject>();
            public readonly StringBuilder Log = new StringBuilder();
            public string LastProgress;
            public ulong Input, Output, Cached, Thinking, Charge, Requests, Commands, Failures;
            public ulong Paid, RoundsAtCheck, CommandsAtCheck, Cents = 50;
            public bool Missing, Measured;
        }
        sealed class Problem : Exception {
            public readonly int Status;
            public readonly JObject DataBody;
            public Problem(int status, JObject data = null) { Status = status; DataBody = data; }
            public Problem(string code) : this(400, JObject.FromObject(new {error=new {code}})) {}
        }
#if AC_TEST
        readonly HttpClient network = new HttpClient(new FakeApi());
#else
        readonly HttpClient network = new HttpClient(new HttpClientHandler {
            AllowAutoRedirect = false, UseCookies = false, UseDefaultCredentials = false,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
        }) { Timeout = Timeout.InfiniteTimeSpan };
#endif
        readonly Dictionary<ulong,Job> watches = new Dictionary<ulong,Job>();
        Job transfer;
        static bool Queued(JObject raw) => Str(raw["status"]) == "queued" || Str(raw["status"]) == "in_progress";
        static bool RetryGet(int code) => code == -1 || code == -2 || code == 408 || code == 429 || code >= 500;
        static int Delay(int n) => n < 8 ? 1500 : n < 40 ? 4000 : 12000;
        bool Current(Job j) => !closing && !j.Stop.IsCancellationRequested &&
            (active == j || (watches.TryGetValue(j.Id, out var old) && old == j));
        // Preserve only known failures that precede the HTTP exchange. A send
        // failure or disconnect is ambiguous and must not encourage a paid retry.
        static string HandshakeFailure(Exception e) {
            for (var cause=e;cause!=null;cause=cause.InnerException) {
                if (cause is WebException webError) {
                    switch (webError.Status) {
                        case WebExceptionStatus.NameResolutionFailure: return "client_dns_failed";
                        case WebExceptionStatus.ProxyNameResolutionFailure: return "client_proxy_failed";
                        case WebExceptionStatus.ConnectFailure: return "client_connect_failed";
                        case WebExceptionStatus.TrustFailure: return "client_cert_failed";
                        case WebExceptionStatus.SecureChannelFailure: return "client_tls_failed";
                    }
                }
                if (cause is System.Security.Authentication.AuthenticationException) return "client_tls_failed";
            }
            return null;
        }
        static JObject CleanError(string json, JObject body) {
            try {
                var doc=Parse(json);
                var error = doc["error"] as JObject ?? doc;
                string code = Str(error?["code"]), type = Str(error?["type"]), param = Str(error?["param"]);
                var index = Regex.Match(param, @"^tools\[(\d{1,3})\]");
                if (index.Success && body != null) {
                    var tool = ListOf(body["tools"]).ElementAtOrDefault(int.Parse(index.Groups[1].Value)) as JObject;
                    if (tool != null) {
                        var name = Str(tool["type"]);
                        if (name == "shell" && Str(tool["environment"]?["type"]) == "local") name = "local";
                        code = "client_param_" + name;
                    }
                } else if (Regex.IsMatch(param, @"^input\[\d+\]\.(reasoning\.experimental\.persistent|tools)"))
                    code = "client_param_persistent";
                return JObject.FromObject(new { error = new { code = Cut(code,100), type = Cut(type,100), param = Cut(param,140) } });
            } catch { return new JObject(); }
        }
        void Limits(HttpResponseMessage response) {
            var caps = new JObject();
            foreach (var pair in new[] { ("tokens","Tokens"),("requests","Requests"),("project-tokens","Project") })
                foreach (var key in new[] { "limit", "remaining" })
                    if (response.Headers.TryGetValues("x-ratelimit-" + key + "-" + pair.Item1, out var values) &&
                        ulong.TryParse(values.FirstOrDefault(),out var n) && n<=9007199254740991)
                        caps[key + pair.Item2] = n;
            if (caps.Count==0) return;
            byte[] b = Encode(caps);
            Core.ac_limits(app,b,(ulong)b.Length);
        }
        static async Task<byte[]> Bytes(HttpContent content, int max, CancellationToken token) {
            if (content.Headers.ContentLength > max) throw new Problem(-3);
            using (var stream = await content.ReadAsStreamAsync())
            using (var memory = new MemoryStream())
            using (token.Register(stream.Dispose)) {
                var b = new byte[65536];
                int n;
                while ((n = await stream.ReadAsync(b,0,b.Length,token)) > 0) {
                    if (memory.Length + n > max) throw new Problem(-3);
                    memory.Write(b,0,n);
                }
                token.ThrowIfCancellationRequested();
                return memory.ToArray();
            }
        }
        async Task<JObject> Request(Job j, string path, JObject body = null, HttpContent upload = null) {
            bool submit = path == "responses" && body != null;
            bool get = body == null && upload == null;
            using (var span = CancellationTokenSource.CreateLinkedTokenSource(j.Stop.Token))
            using (var message = new HttpRequestMessage(get?HttpMethod.Get:HttpMethod.Post, "https://api.openai.com/v1/"+path)) {
                span.CancelAfter(TimeSpan.FromSeconds(get ? 75 : 1800));
                if (upload != null) message.Content = upload;
                else if (body != null) message.Content = new StringContent(Json(body), Encoding.UTF8, "application/json");
                keys.Authorize(message);
                try {
                    using (var response = await network.SendAsync(message,HttpCompletionOption.ResponseHeadersRead,span.Token)) {
                        if (!Current(j)) throw new OperationCanceledException();
                        if (submit) Limits(response);
                        if (!response.IsSuccessStatusCode) {
                            string error = "";
                            try { error = Core.Utf8.GetString(await Bytes(response.Content,1048576,span.Token)); } catch { }
                            throw new Problem((int)response.StatusCode,CleanError(error,body));
                        }
                        if (submit && response.Content.Headers.ContentType?.MediaType == "text/event-stream")
                            return await ReadEvents(j,response.Content,span.Token);
                        return Parse(Core.Utf8.GetString(await Bytes(response.Content,67108864,span.Token)));
                    }
                } catch (Problem) { throw; }
                catch (Exception) when (j.Stop.IsCancellationRequested || closing) { throw new OperationCanceledException(); }
                catch (Exception) when (span.IsCancellationRequested) { throw new Problem(-2); }
                catch (Exception e) when (e is HttpRequestException || e is WebException ||
                                           e is System.Security.Authentication.AuthenticationException) {
                    var reason=HandshakeFailure(e);
                    // Retrieval of an existing response keeps its original GET retry path.
                    if (submit && reason!=null) throw new Problem(reason);
                    throw new Problem(-1);
                }
                catch (IOException) { throw new Problem(-1); }
                catch (Newtonsoft.Json.JsonException) { throw new Problem(-4); }
            }
        }
        async Task<JObject> ReadEvents(Job j, HttpContent content, CancellationToken token) {
            using (var stream = await content.ReadAsStreamAsync())
            using (var reader = new StreamReader(stream,Core.Utf8))
            using (token.Register(stream.Dispose)) {
                var data = new StringBuilder();
                var report = new StringBuilder();
                string phase = "", label = "";
                long updated = 0;
                while (true) {
                    string line = await reader.ReadLineAsync();
                    token.ThrowIfCancellationRequested();
                    if (!Current(j)) throw new OperationCanceledException();
                    if (line != null && line.Length != 0) {
                        if (line.StartsWith("data:",StringComparison.Ordinal)) data.AppendLine(line.Substring(5).TrimStart(' '));
                        if (data.Length > 67108864) throw new Problem(-3);
                        continue;
                    }
                    if (data.Length==0) { if (line==null) break; continue; }
                    string frame = data.ToString().Trim();
                    data.Clear();
                    if (frame=="[DONE]") break;
                    JObject ev = Parse(frame);
                    string kind = Str(ev["type"]);
                    if (kind == "response.completed" || kind == "response.failed" || kind == "response.incomplete") {
                        return ev["response"] as JObject ?? throw new Problem(-4);
                    }
                    if (kind == "error") throw new Problem(400,CleanError(frame,j.Body));
                    if (kind == "response.output_item.added") phase = Str(ev["item"]?["phase"]);
                    bool summary = kind == "response.reasoning_summary_text.delta";
                    bool text = kind == "response.output_text.delta" || kind == "response.refusal.delta";
                    if (summary || (text && phase == "commentary")) {
                        string currentLabel = summary ? "reasoning" : "progress";
                        if (currentLabel != label) {
                            if (report.Length>0) j.Cards.Add(Card(label,report.ToString()));
                            label = currentLabel;report.Clear();
                        }
                        if (report.Length<9000) report.Append(Str(ev["delta"]));
                        long now = DateTime.UtcNow.Ticks;
                        if (now-updated>2500000) {
                            updated=now;
                            Progress(j,false,new[]{Card(label,report.ToString())});
                        }
                    } else if (text) {
                        byte[] b = Core.Utf8.GetBytes("data: " + Json(new { type = kind, delta = Str(ev["delta"]) }) + "\n\n");
                        if (Core.ac_chunk(app,b,(ulong)b.Length)!=0) throw new Problem(-4);
                    }
                }
            }
            throw new Problem(-4);
        }
        void Watch(ulong id, string remote) {
            if (!Valid(remote,"resp_") || watches.ContainsKey(id)) return;
            var j = transfer ?? new Job { Id=id };
            j.Remote = remote;
            watches[id] = j;
            _ = Poll(j);
        }
        void CancelBackground(ulong id) {
            Job j;
            if (!watches.TryGetValue(id,out j)) j = active?.Id==id ? active : null;
            if (j == null) return;
            j.CancelPending = true;
            j.Wait?.Cancel();
        }
        void StopActive() {
            var j = active;
            if (j == null) return;
            active = null;
            j.Stop.Cancel();
            j.Decision?.TrySetCanceled();
            if (j.Local && Valid(j.Remote,"resp_") && !closing) _ = CancelRemote(j.Remote);
        }
        async Task CancelRemote(string id) {
            try {
                using (var req = new HttpRequestMessage(HttpMethod.Post,"https://api.openai.com/v1/responses/"+id+"/cancel"))
                using (var cts = new CancellationTokenSource(TimeSpan.FromSeconds(15))) {
                    req.Content = new StringContent("{}",Encoding.UTF8,"application/json");
                    keys.Authorize(req);
                    using (var response = await network.SendAsync(req,cts.Token)) {
                        if (!response.IsSuccessStatusCode) Note("本机执行已停，未能确认云端取消。");
                    }
                }
            } catch { Note("本机执行已停，未能确认云端取消。"); }
        }
        async Task Poll(Job j) {
            await Task.Yield();
            int count=0, delay=0;
            while (Current(j)) {
                bool cancel = false;
                int code = 200;
                JObject value = null;
                try {
                    if (keys.Mode==0) { await Task.Delay(1500,j.Stop.Token);continue; }
                    if (!j.CancelPending && delay>0) {
                        using (var wait = CancellationTokenSource.CreateLinkedTokenSource(j.Stop.Token)) {
                            j.Wait = wait;
                            try { await Task.Delay(delay,wait.Token); } catch (OperationCanceledException) { }
                            j.Wait = null;
                        }
                    }
                    if (!Current(j)) return;
                    cancel = j.CancelPending;j.CancelPending = false;
                    var raw = await Request(j,"responses/"+j.Remote+(cancel?"/cancel":""),cancel?new JObject():null);
                    if (!Current(j)) return;
                    if (Str(raw["id"])!=j.Remote) throw new Problem(-4);
                    if (Queued(raw)) {
                        ShowLive(j,raw);
                        value = Pending(raw);
                    } else value = Clean(j,raw);
                } catch (Problem ex) { code=ex.Status;value=ex.DataBody; }
                catch { code=-1; }
                if (!Current(j)) return;
                byte[] b = value==null ? Array.Empty<byte>() : Encode(value);
                int r = Core.ac_poll(app,j.Id,code,b,(ulong)b.Length,cancel?1:0);
                if (r==0) { watches.Remove(j.Id); return; }
                delay = r==2 ? Math.Min(60000,Math.Max(3000,delay*2)) : Delay(++count);
            }
        }
        static JObject Pending(JObject raw) => new JObject {["status"]=raw["status"],["id"]=raw["id"]};
        void Submit(ulong id,JObject body,bool continuation) {
            resume = null;
            var r = Room(id);
            gates.Remove(id);
            var j = new Job { Id=id, Body=body, Local=r.Local, Cents=r.Cents, SkipPreparation=continuation };
            active = j;
            _ = Run(j,r);
        }
        async Task Run(Job j,Resources r) {
            await Task.Yield();
            JObject result=null;
            int code=200;
            try {
                if (!Current(j)) return;
                if (!j.SkipPreparation) await Prepare(j,r);
                if (!Current(j)) return;
                if (j.Local) result = await RunLocal(j,r);
                else {
                    var raw = await Request(j,"responses",j.Body);
                    if (!Current(j)) return;
                    if (Queued(raw)) {
                        if ((bool?)j.Body["background"]!=true || !Valid(Str(raw["id"]),"resp_")) throw new Problem(-4);
                        result = Pending(raw);
                    } else result = Clean(j,raw);
                }
            } catch (Problem ex) { code=ex.Status;result=ex.DataBody; }
            catch (OperationCanceledException) { code=-5; }
            catch { code=j.Local ? -6 : -4; }
            if (!Current(j)) return;
            if (code!=200 && j.Local) Progress(j,true);
            active = null;
            byte[] b = result==null ? Array.Empty<byte>() : Encode(result);
            transfer = j;
            try { Core.ac_end(app,code,b,(ulong)b.Length); }
            finally { transfer=null; }
        }
    }
}
