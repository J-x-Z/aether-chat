// Compile with build.py --test. Place OfflineTests.exe beside the extracted
// app and run it from a console. No external network, API key or real profile.
#if AC_TEST
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Newtonsoft.Json.Linq;

namespace Aether {
    sealed partial class Client {
        sealed class FakeApi : HttpMessageHandler {
            public static readonly Queue<object> Queue=new Queue<object>();
            public static readonly List<JObject> Posts=new List<JObject>();
            public static readonly List<string> Gets=new List<string>();
            protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage m,CancellationToken ct) {
                if (m.RequestUri.Host!="api.openai.com" || m.Headers.Authorization==null) throw new Exception();
                if (m.Method==HttpMethod.Get) Gets.Add(m.RequestUri.AbsolutePath);
                else if (m.RequestUri.AbsolutePath=="/v1/responses") Posts.Add(Parse(await m.Content.ReadAsStringAsync()));
                var next=Queue.Dequeue();
                if (next is HttpResponseMessage reply) return reply;
                if (next is HttpStatusCode err) return new HttpResponseMessage(err) { Content=new StringContent("{}") };
                if (next is Exception e) throw e;
                var res=new HttpResponseMessage(HttpStatusCode.OK) { Content=next is string s?
                    new StringContent(s,Encoding.UTF8,"text/event-stream"):new StringContent(Json(next),Encoding.UTF8,"application/json") };
                res.Headers.Add("x-ratelimit-limit-tokens","654321");
                return res;
            }
        }
        static void Expect(bool truth,string test) {
            if (!truth) throw new Exception("FAIL "+test);
            Console.WriteLine("PASS "+test);
        }
        static async Task Until(Func<bool> done,string title,int timeout=30000) {
            var sw=Stopwatch.StartNew();
            while (!done() && sw.ElapsedMilliseconds<timeout) await Task.Delay(35);
            if (!done()) throw new TimeoutException(title);
        }
        public int Test() {
            try {
                Directory.CreateDirectory(home);
                _=Handle;
                SynchronizationContext.SetSynchronizationContext(new WindowsFormsSynchronizationContext());
                var test=Environment.GetCommandLineArgs().Contains("--web")?TestView():Exercise();
                var timer=Stopwatch.StartNew();
                while (!test.IsCompleted && timer.ElapsedMilliseconds<100000) {
                    Application.DoEvents();
                    Thread.Sleep(4);
                }
                if (!test.IsCompleted) throw new TimeoutException("UI pump");
                test.GetAwaiter().GetResult();
                return 0;
            } catch (Exception ex) { Console.Error.WriteLine(ex);return 1; }
            finally {
                closing=true;
                Core.ac_quit(app);
                web?.Dispose();
                for (int i=0;i<25 && Directory.Exists(home);i++) {
                    try { Directory.Delete(home,true); } catch { Thread.Sleep(120); }
                }
            }
        }
        static object AnswerMessage(string s) => new {type="message",phase="final_answer",content=new[]{new {type="output_text",text=s}}};
        static object Reply(string id,params object[] output) =>
            new {id="resp_"+id,status="completed",usage=new {input_tokens=100,output_tokens=8,input_tokens_details=new {cached_tokens=80},output_tokens_details=new {reasoning_tokens=3}},output};
        static object Prompt() => new {type="function_call",status="completed",call_id="call_ask",name="request_user_input",
            arguments=Json(new {questions=new[]{new {question="颜色？",options=new[]{"蓝色","白色"}}}})};
        static object Commands(int count,string id="call_shell") => new {type="shell_call",status="completed",call_id=id,
            environment=new {type="local"},action=new {commands=Enumerable.Repeat("Write-Output '天空'",count).ToArray()}};
        void SendTest(string q,int mask=0) => Receive(JObject.FromObject(new {action="send",id=selected,text=q,toolMask=mask}));
        void RespondTest() {
            var g=gates[selected];
            Workspace(JObject.FromObject(new {op="answer",ticket=g.Ticket,answers=new[]{"蓝色"}}));
        }
        static HttpRequestException Failure(WebExceptionStatus status) =>
            new HttpRequestException("fixture",new WebException("fixture",null,status,null));
        static HttpResponseMessage Refused(string code) => new HttpResponseMessage(HttpStatusCode.Forbidden) {
            Content=new StringContent(Json(new {error=new { code,message="never-echo-details" }}),Encoding.UTF8,"application/json")
        };
        async Task NetworkTests() {
            Expect(AppDomain.CurrentDomain.SetupInformation.TargetFrameworkName==".NETFramework,Version=v4.8" &&
                ServicePointManager.SecurityProtocol==SecurityProtocolType.SystemDefault,"Framework 4.8 target and OS TLS defaults");
            Expect(Str(snapshot["version"])=="1.5.1","Windows patch version displayed");
            int posts=FakeApi.Posts.Count,gets=FakeApi.Gets.Count;
            foreach (var pair in new (object reply,string expected)[] {
                (new { id="gpt-6.3-astra" },"HTTP 200"),(HttpStatusCode.Unauthorized,"401"),
                (Refused("unsupported_country_region_territory"),"国家或地区"),(Refused("forbidden"),"读取权限"),
                (HttpStatusCode.NotFound,"404"),((HttpStatusCode)429,"429"),
                (Failure(WebExceptionStatus.SecureChannelFailure),"TLS"),
                (Failure(WebExceptionStatus.NameResolutionFailure),"DNS"),
                (Failure(WebExceptionStatus.TrustFailure),"证书")
            }) {
                FakeApi.Queue.Enqueue(pair.reply);
                var result=await Probe("",CancellationToken.None);
                Expect(result.Contains(pair.expected) && !result.Contains("never-echo-details"),"read-only probe classification "+(FakeApi.Gets.Count-gets));
            }
            FakeApi.Queue.Enqueue(new {id="gpt-6.3-astra"});
            var changed=await Probe("temporary-fixture",CancellationToken.None);
            Expect(changed.Contains("HTTP 200") && keys.Filter("offline-placeholder")!="offline-placeholder" &&
                keys.Mode==1 && FakeApi.Posts.Count==posts && FakeApi.Gets.Count==gets+10 &&
                FakeApi.Gets.Skip(gets).All(x=>x=="/v1/models/gpt-6.3-astra"),"model lookup only, no key replacement or generation");
            Receive(new JObject {["action"]="new"});
            foreach (var pair in new (object reply,int status)[] {
                (Failure(WebExceptionStatus.SecureChannelFailure),38),
                (Failure(WebExceptionStatus.NameResolutionFailure),39),
                (Failure(WebExceptionStatus.ProxyNameResolutionFailure),40),
                (Failure(WebExceptionStatus.ConnectFailure),41),
                (Refused("unsupported_country_region_territory"),42),
                (Failure(WebExceptionStatus.TrustFailure),43),
                (HttpStatusCode.Unauthorized,7),(Refused("forbidden"),19),
                (Failure(WebExceptionStatus.ConnectionClosed),20)
            }) {
                FakeApi.Queue.Enqueue(pair.reply);
                SendTest("network probe");
                await Until(()=>!Working,"test submission");
                var saved=File.ReadAllText(ThreadPath(selected));
                Expect((int)Turns.Last["status"]==pair.status && !saved.Contains("never-echo-details") &&
                    !saved.Contains("offline-placeholder") && FakeApi.Posts.Count==++posts,"Persistent transport status "+pair.status);
            }
            Expect(FakeApi.Queue.Count==0,"no hidden network calls");
        }
        async Task Exercise() {
            keys.Set("offline-placeholder",false);
            Restore();RefreshState();
            Expect(Str(snapshot["effort"])=="persistent" && (int)snapshot["key"]==1,"AetherLang STA bridge and Persistent default");
            Expect(Core.ac_price(100,80,8)==5120 && Core.ac_price(300000,200000,10)==17606000 &&
                Core.ac_pause(0,9,15,50)==0 && Core.ac_pause(5000000,1,0,50)==1 && Core.ac_pause(0,10,0,200)==1,
                "per-call text price and pause intervals");
            var a=new float[128];var b=new float[128];
            Expect(Core.ac_sky(3,a,128)==0 && Core.ac_wave(3,b,128)==0 && Math.Abs(a.Sum(x=>x*x)-1)<0.001 &&
                Math.Abs(b.Sum(x=>x*x)-1)<0.001 && !a.SequenceEqual(b),"six-qubit dark and light frames");
            FakeApi.Queue.Enqueue(new {status="queued",id="resp_queued"});
            FakeApi.Queue.Enqueue(HttpStatusCode.ServiceUnavailable);
            FakeApi.Queue.Enqueue(Reply("queued",
                new {type="reasoning",summary=new[]{new {type="summary_text",text="visible"}},content="excluded",encrypted_content="opaque"},
                new {type="message",phase="commentary",content=new[]{new {type="output_text",text="progress"}}},Prompt()));
            SendTest("test",32);
            await Until(()=>!Working,"background task");
            var post=FakeApi.Posts.Single();
            Expect(!(post["tools"].Any(t=>Str(t["type"])=="shell")) && post["reasoning"]["summary"].ToString()=="auto" &&
                FakeApi.Gets.Count==2 && FakeApi.Gets[0]==FakeApi.Gets[1],"untrusted local flag discarded, GET retry without a paid POST");
            string saved=File.ReadAllText(ThreadPath(selected));
            Expect(!saved.Contains("opaque") && !saved.Contains("excluded") && !saved.Contains("offline-placeholder") &&
                saved.Contains("visible") && saved.Contains("progress") && saved.Contains("654321") && gates.Count==1,"summary, usage headers, question and history isolation");
            FakeApi.Queue.Enqueue(Reply("chosen",AnswerMessage("OK")));
            RespondTest();
            await Until(()=>!Working,"answer");
            Expect(Str(Turns.Last["a"])=="OK" && Str(FakeApi.Posts.Last()["previous_response_id"])=="resp_queued" &&
                Str(FakeApi.Posts.Last()["input"][0]["output"]).Contains("蓝色"),"stored follow-up and exact answer");
            Receive(new JObject {["action"]="new"});
            Receive(new JObject {["action"]="effort",["effort"]="low"});
            FakeApi.Queue.Enqueue("data: "+Json(new {type="response.reasoning_summary_text.delta",delta="visible"})+"\n\n"+
                "data: "+Json(new {type="response.completed",response=Reply("sse",Prompt())})+"\n\n");
            SendTest("stream");
            await Until(()=>!Working,"SSE");
            FakeApi.Queue.Enqueue("data: "+Json(new {type="response.output_text.delta",delta="上"})+"\n\n"+
                "data: "+Json(new {type="response.completed",response=Reply("end",AnswerMessage("上海"))})+"\n\n");
            RespondTest();
            await Until(()=>!Working,"SSE continuation");
            Expect(Str(Turns.Last["a"])=="上海" && FakeApi.Posts.Last()["previous_response_id"]==null &&
                FakeApi.Posts.Last()["input"].Count()==3,"stateless streaming and tool output");
            int initial=FakeApi.Posts.Count;
            FakeApi.Queue.Enqueue(new HttpRequestException("test only"));
            SendTest("cancel");
            await Until(()=>!Working,"network");
            Expect(FakeApi.Posts.Count==initial+1 && (int)Turns.Last["status"]!=0,"network failure never replays a POST");
            Receive(new JObject {["action"]="new"});
            Room(0).DirectoryPath=home;
            FakeApi.Queue.Enqueue(Reply("local_ask",Commands(1),Prompt()));
            SendTest("ask before command",11);
            await Until(()=>!Working,"local question");
            Expect(gates[selected].Deferred.Count==1 && (int)gates[selected].Deferred[0]["output"][0]["outcome"]["exit_code"]==125,
                "a question never approves a simultaneous shell operation");
            FakeApi.Queue.Enqueue(Reply("local_answer",AnswerMessage("received")));
            RespondTest();
            await Until(()=>!Working,"local continue");
            Expect(FakeApi.Posts.Last()["input"].Count()==2 && Str(Turns.Last["a"])=="received","deferred shell result and answer delivered together");
            FakeApi.Queue.Enqueue(Reply("local_many",Commands(17)));
            FakeApi.Queue.Enqueue(Reply("local_finished",AnswerMessage("done")));
            SendTest("check progress",11);
            await Until(()=>active?.Point!=null || !Working,"checkpoint",70000);
            Expect(active?.Commands==16 && active?.Failures==0 && (int?)active.Body["context_management"][0]["compact_threshold"]==32000,
                "16 Windows commands, compaction and checkpoint");
            Decide(new JObject {["choice"]="continue",["ticket"]="wrong"});
            Expect(!active.Decision.Task.IsCompleted,"stale checkpoint rejected");
            Decide(new JObject {["choice"]="continue",["ticket"]=active.Point["ticket"]});
            await Until(()=>!Working,"17th command");
            Expect(Str(Turns.Last["a"])=="done" && (int?)Turns.Last["input"]==200 && FakeApi.Posts.Last()["input"][0]["output"].Count()==17 &&
                Str(FakeApi.Posts.Last()["input"][0]["output"][0]["stdout"]).Trim()=="天空","resumed once, Unicode and cumulative usage");
            var costly=JObject.FromObject(Reply("cost",Commands(1)));
            costly["usage"]["input_tokens"]=100000;
            FakeApi.Queue.Enqueue(costly);
            initial=FakeApi.Posts.Count;
            SendTest("pause");
            await Until(()=>active?.Point!=null || !Working,"cost pause");
            Expect(active?.Point!=null && active.Commands==1,"cost checkpoint");
            Decide(new JObject {["choice"]="finish",["ticket"]=active.Point["ticket"]});
            await Until(()=>!Working,"finish");
            Expect(FakeApi.Posts.Count==initial+1 && (int)Turns.Last["status"]==0 && Str(Turns.Last["a"]).Contains("未再调用"),"finish without a second billable call");
            var exit=await Execute("exit 7",Room(selected),128,120000,CancellationToken.None);
            var timeout=await Execute("Start-Sleep -Seconds 10",Room(selected),128,500,CancellationToken.None);
            Expect((int?)exit["outcome"]["exit_code"]==7 && Str(timeout["outcome"]["type"])=="timeout","PowerShell exit code and timeout");
            Workspace(new JObject {["op"]="localOff"});
            Expect(!Room(selected).Local && FakeApi.Queue.Count==0,"permission revoked, no unconsumed fixtures");
            await NetworkTests();
        }
        async Task TestView() {
            keys.Set("offline-placeholder",false);
            ShowInTaskbar=false;
            Opacity=0;
            Show();
            await OpenView();
            await Until(()=>ready,"WebView2 UI ready");
            var view=web.CoreWebView2;
            async Task<bool> Inspect(string text) => (await view.ExecuteScriptAsync(text))=="true";
            await Task.Delay(400);
            Expect(await Inspect("!!window.chrome.webview && !document.querySelector('#usage,#credits') && document.querySelector('#updates kbd').textContent==='1.5.1' && matchMedia('(prefers-color-scheme:dark)').matches"),
                "real WebView2 dark UI and update link");
            FakeApi.Queue.Enqueue(Reply("web_ask",Prompt()));
            await view.ExecuteScriptAsync("input.value='离线测试';resizeInput();$('send').click()");
            await Until(()=>gates.Count==1,"ask");
            await Task.Delay(550);
            Expect(await Inspect("requestBox.open && document.querySelectorAll('.ask-choice').length===2 && !document.body.textContent.includes('offline-placeholder')"),"visible answer dialog, key isolated");
            FakeApi.Queue.Enqueue(Reply("web_chosen",AnswerMessage("OK")));
            await view.ExecuteScriptAsync("document.querySelector('.ask-choice').click();document.querySelector('#requestBox .primary-action').click()");
            await Until(()=>FakeApi.Posts.Count==2 && !Working,"web choice");
            await Task.Delay(400);
            Expect(await Inspect("!requestBox.open && current.chat.turns.at(-1).a==='OK'"),"answer returned via WebView2 and AetherLang");
            light=true;Theme();await Task.Delay(500);
            Expect(await Inspect("matchMedia('(prefers-color-scheme:light)').matches"),"light quantum-wave mode");
        }
    }
}
#endif
