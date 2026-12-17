"""Run the disposable local test host. No user history, network or credential access."""
import json
from pathlib import Path
import select
import subprocess
import sys
import time

program = sys.argv[1]
scratch = Path(sys.argv[2])
def start():
    global process
    process = subprocess.Popen([program, "--mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
    assert rpc("server/discover", {"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}})["error"]["code"] == -32601
    meta = rpc("initialize", {"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"probe","version":"1"}})["result"]
    assert "FileVeil" in meta["instructions"] and "模拟量子运行时" in meta["instructions"]
    assert meta["serverInfo"]["name"] == "aether_chat"
    process.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
def stop():
    process.stdin.close()
    assert process.wait(timeout=5)==0
def rpc(method, params):
    req={"jsonrpc":"2.0","id":1,"method":method,"params":params}
    process.stdin.write(json.dumps(req,ensure_ascii=False).encode()+b'\n')
    assert select.select([process.stdout],[],[],12)[0], method
    data=process.stdout.readline()
    assert data
    reply=json.loads(data)
    assert reply["id"]==1
    return reply
def call(name, **args):
    return rpc("tools/call", {"name":name,"arguments":args})
def check(out):
    assert out['status']=='completed' and out['answer']=='复核通过 ✓'
    assert out['rate_limits_at_submit']==dict(remaining_tokens=935,limit_tokens=1000,remaining_requests=0)
    assert out['usage']==dict(total_tokens=1065,input_tokens=1024,output_tokens=41,cached_tokens=512,reasoning_tokens=32)
    assert "private" not in str(out)
start()
assert {t['name'] for t in rpc('tools/list',{})['result']['tools']}=={'astra_review','astra_status','astra_cancel','aether_environment'}
for bad in ({"prompt":""},{"prompt":"x","effort":"ultra"},{"prompt":"x","wait_seconds":50},{"prompt":"x","base_url":"local"}):
    assert call("astra_review",**bad)['error']['code']==-32602
assert call("astra_status",job_id='../bad')['error']['code']==-32602
for e in ('low','medium','high','xhigh','max'):
    check(call('astra_review',prompt='仅测试',effort=e,wait_seconds=3)['result']['structuredContent'])
for tools in (["code_interpreter","shell"], ["web_search","web_search"], ["local_shell"], ["mcp"], [False], "shell"):
    assert call("astra_review",prompt="Offline tools",effort="low",tools=tools)['error']['code']==-32602
for mode in ('shell','code_interpreter'):
    resp=call('astra_review',prompt='Offline tools',tools=['web_search',mode,'image_generation'],effort='low',wait_seconds=4)['result']['structuredContent']
    assert resp['status']=='completed' and '323' in resp['answer'] and 'javascript:' not in str(resp)
    assert {d['kind'] for d in resp['tool_results']}=={'used','link','code','download'}
    assert resp['usage']['total_tokens']==1065
q="PRIVATE-PROMPT-DO-NOT-PERSIST"
pending=call('astra_review',prompt=q,wait_seconds=1)['result']['structuredContent']
assert pending['status']=='pending' and pending['effort']=='persistent' and pending['resumable']
token=pending['job_id']
assert q not in (scratch/(token+'.json')).read_text()
stop()
start()
check(call('astra_status',job_id=token,wait_seconds=5)['result']['structuredContent'])
ticket=call('astra_review',prompt=q,wait_seconds=1)['result']['structuredContent']['job_id']
assert call('astra_cancel',job_id=ticket)['result']['structuredContent']['status']=='cancelled'
stop()
print('PASS  MCP handshake, guarded tool inputs, 5 streamed modes, usage, Persistent resume across processes, cancellation')
