#!/usr/bin/env python3
"""Check the local Cocoa-Way MCP catalog without enabling control or launching a guest."""
import json
import platform
import select
import shutil
import subprocess
import sys

def main():
    if platform.system() != "Darwin":
        print("此技能只在 Mac 上检查 Cocoa-Way。")
        return 1
    exe = shutil.which("cocoa-way-mcp", path="/opt/homebrew/bin:/usr/local/bin")
    if not exe:
        print("未在标准安装目录找到 cocoa-way-mcp。请核对安装路径或查看 https://github.com/J-x-Z/cocoa-way#installation")
        return 1
    p = subprocess.Popen([exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, bufsize=0)
    def send(method, args, rid=None):
        body = dict(jsonrpc="2.0", method=method, params=args)
        if rid is not None:
            body["id"] = rid
        p.stdin.write((json.dumps(body)+"\n").encode())
        if rid is None:
            return
        if not select.select([p.stdout], [], [], 6)[0]:
            raise TimeoutError()
        reply = json.loads(p.stdout.readline(1048576))
        if reply.get("id") != rid or "result" not in reply:
            raise ValueError()
        return reply["result"]
    try:
        hello = send("initialize", {"protocolVersion":"2025-11-25", "capabilities":{},
                     "clientInfo":{"name":"cocoa-way-probe","version":"1.0"}}, 1)
        send("notifications/initialized", {})
        items = send("tools/list", {}, 2)["tools"]
        tools = sorted(i["name"] for i in items if i["name"].startswith("cocoa_way_"))
        print(json.dumps({"version":hello["serverInfo"]["version"],"tools":tools},ensure_ascii=False))
        return 0 if tools else 1
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        print("未能读取 Cocoa-Way 的本机工具清单。")
        return 2
    finally:
        p.stdin.close()
        try:
            p.wait(timeout=2)
        except subprocess.TimeoutExpired:
            p.terminate()
            p.wait(timeout=2)

if __name__ == "__main__":
    sys.exit(main())
