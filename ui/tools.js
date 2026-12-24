"use strict";
// A selection is scoped to the current desktop conversation and this run.
// Native panels own file access and optional MCP authorization.
const toolMasks=new Map(), panel=$("toolPanel");
const toolMask=()=>toolMasks.get(selected())??11;
function resources() {return current.resources||{};}
function workspace(op,data={}) {post("workspace",{id:selected(),op,...data});}
function chooseResource(kind) {
    panel.close();
    if(kind==="data" && !(toolMask()&6)) setMask(toolMask()|2);
    workspace("add",{kind});
}
function setMask(mask) {
    toolMasks.set(selected(),mask);
    drawToolBar(); if(panel.open) drawOptions();
}
function updateTools(prev,state) {
    const id=selected();
    if(state.sent&&prev===0&&id) {
        toolMasks.set(id,toolMasks.get(0)??11);toolMasks.delete(0);
    }
    if(id&&!toolMasks.has(id)) {
        const saved=state.chat?.turns.at(-1)?.toolMask;
        if(Number.isInteger(saved)) toolMasks.set(id,saved&15);
    }
    for (const k of toolMasks.keys()) if(k && !state.chats.some(c=>c.id===k)) toolMasks.delete(k);
    if(prev!==id && panel.open) panel.close();
    drawToolBar(); if(panel.open) drawOptions();
}
const fileNames={search:"文件检索",video:"视频理解",data:"计算数据",image:"参考图片"};
const fileIcons={search:"document",video:"video",data:"terminal",image:"picture"};
function drawToolBar() {
    const r=resources(), mask=toolMask(), files=r.files||[];
    const active=[mask&1,r.local||!!(mask&6),mask&8,r.store||files.some(f=>f.kind==="search"),
        files.some(f=>f.kind==="video"),r.server,r.server&&r.deferred].filter(Boolean).length;
    $("toolCount").textContent=String(active);
    $("toolSelect").title="当前对话可用 "+active+" 项工具，按需调用，可能另计费";
    $("toolSelect").setAttribute("aria-label","工具，已启用 "+active+" 项");
    $("attach").disabled=generating();
    const tokens=$("attachments"); tokens.replaceChildren();
    function chip(name,symbol,detail,remove) {
        const b=button("",symbol,remove,"resource-chip");
        b.append(el("span","",name),icon("cross")); b.title=detail+" · 点击移除";
        b.setAttribute("aria-label","移除 "+name); b.disabled=generating();tokens.append(b);
    }
    if(r.local) {
        const off=button("","desktop",()=>workspace("localOff"),"resource-chip local-chip");
        off.append(el("span","","本机完全访问 · "+r.directory),icon("cross"));
        off.title=generating()?"关闭本机完全访问并停止本轮":"关闭此对话的本机完全访问";
        off.setAttribute("aria-label",off.title);
        tokens.append(off);
    }
    for(const f of files) chip(f.name,fileIcons[f.kind],fileNames[f.kind]+" · "+(f.uploaded?"已上传":"发送时上传"),()=>workspace("remove",{token:f.token}));
    if(r.store) chip("已连接向量库","document","云端文件检索",()=>workspace("remove",{kind:"store"}));
    if(r.server) chip(r.server,"connect","已连接 MCP，本轮响应会在云端保存",()=>workspace("remove",{kind:"mcp"}));
    tokens.hidden=!tokens.childElementCount;
    $("modeNote").hidden=$("noteDivider").hidden=current.effort!=="persistent"&&!r.server&&!r.local;
    if(r.local) {
        $("modeNote").textContent="本机命令及输出将发送至 OpenAI";
        $("modeNote").title="本轮响应会保存在云端。请保持应用运行，退出后自动关闭本机访问。";
        return;
    }
    $("modeNote").textContent=current.effort==="persistent"?"后台最长 24 小时 · 云端保存本次响应":"MCP 授权 · 云端保存本次响应";
    $("modeNote").title=r.server?"启用 MCP 时云端保存本轮响应，以便继续审批。":"Persistent 会在 OpenAI 端保存本次响应，方便退出后取回。";
}
function toolRow(symbol,title,sub,action) {
    const line=el("div","capability"),copy=el("div","cap-copy");
    copy.append(el("strong","",title),el("small","",sub));
    line.append(icon(symbol),copy);
    if(action) line.append(action);
    return line;
}
function toggle(title,enabled,activate,disabled=false) {
    const sw=button("","",activate,"switch");
    sw.setAttribute("role","switch");sw.setAttribute("aria-checked",String(enabled));
    sw.setAttribute("aria-label",title);sw.disabled=disabled;
    return sw;
}
function drawOptions() {
    const r=resources(), mask=toolMask(), files=r.files||[], content=$("toolOptions");
    const focused=document.activeElement?.getAttribute("aria-label");
    const group=()=>{const g=el("div","cap-group");content.append(g);return g;};
    const action=(label,fn)=>{const b=button(label,"",fn,"small-action");b.disabled=generating();return b;};
    const buttons=(...bs)=>{const box=el("span","tool-buttons");box.append(...bs);return box;};
    content.replaceChildren();
    const basics=group();
    for (const [bit,symbol,title,hint] of [[1,"globe","联网搜索","搜索网页并在回复中列出来源"],[8,"picture","图片生成","生成或编辑图片，支持保存原图"]]) {
        basics.append(toolRow(symbol,title,hint,toggle(title,!!(mask&bit),()=>setMask(mask^bit))));
    }
    const localButtons=r.local?buttons(action("更改目录…",()=>{panel.close();workspace("directory");}),
        button("关闭","",()=>workspace("localOff"),"small-action local-disable")):
        action("开启…",()=>{panel.close();workspace("localOn");});
    const localRow=toolRow("desktop","本机完全访问",r.local?"已开启 · 起始目录 "+r.directory:windowsHost?"在此电脑上以当前账号执行 PowerShell":"在此 Mac 上以当前账号执行命令",localButtons);
    localRow.classList.add("local-option");
    if(r.local) localRow.classList.add("enabled");
    basics.append(localRow);
    if(r.local) basics.append(budgetRow(r));
    const compute=el("div","compute-choice");
    for(const [id,name] of [[0,"关闭"],[2,"代码解释器"],[4,"托管 Shell"]]) {
        const b=button(name,"",()=>setMask((mask&~6)|id));
        b.disabled=!!r.local;
        b.setAttribute("aria-pressed",String((r.local?0:mask&6)===id));b.setAttribute("aria-label",name);compute.append(b);
    }
    basics.append(toolRow("terminal","云端计算",r.local?"本机执行期间暂停":mask&2?"运行 Python、处理数据":mask&4?"仅在云端容器运行命令":"可选一种计算环境",compute));
    const docs=group(), count=k=>files.filter(f=>f.kind===k).length;
    docs.append(toolRow("document","文件检索",count("search")?count("search")+" 份文档 · 临时索引":r.store?"使用已连接的向量库":"搜索文档或已有知识库",
        buttons(action(r.store?"断开向量库":"向量库 ID",()=>r.store?workspace("remove",{kind:"store"}):chooseResource("store")),
                action("添加文档",()=>chooseResource("search")))));
    docs.append(toolRow("video","视频理解",count("video")?count("video")+" 个视频":"按需读取画面和声音",action("添加 MP4",()=>chooseResource("video"))));
    const peers=group();
    peers.append(toolRow("connect","MCP 服务器",r.server||"连接远程服务，逐次确认调用",r.server?
        action("断开",()=>workspace("remove",{kind:"mcp"})):
        buttons(action("OpenAI 文档",()=>workspace("docs")),action("自定义",()=>chooseResource("mcp")))));
    peers.append(toolRow("search","工具搜索",r.server?"按需发现该服务器的工具":"连接 MCP 后可用",
        toggle("工具搜索",!!r.server&&r.deferred,()=>workspace("defer",{value:!r.deferred}),!r.server||generating())));
    const text=(r.local?" 本机执行每 10 次请求或 16 条命令也会暂停，单次请求可能超过费用提醒值。":"")+(r.server?"MCP 会在云端保存本轮响应。每次向远程服务发送参数前都需确认。":"");
    content.append(el("div","tool-info","附件在发送时上传到 OpenAI，2 天后过期。临时索引在最后使用 1 天后过期。"+text));
    if(focused) [...content.querySelectorAll("button")].find(b=>b.getAttribute("aria-label")===focused)?.focus({preventScroll:true});
}
$("toolSelect").onclick=()=>{
    closeMenu();drawOptions();panel.showModal();$("toolOptions").scrollTop=0;
};
$("toolDone").onclick=()=>panel.close();
panel.onclick=e=>{
    if(e.target!==panel) return;
    const r=panel.getBoundingClientRect();
    if(e.clientX<r.left||e.clientX>r.right||e.clientY<r.top||e.clientY>r.bottom) panel.close();
};
$("attach").onclick=()=>{
    const items=[["search","检索文档","PDF、Word、文本等"],["data","计算数据","表格、代码或压缩包"],
        ["image","参考图片","PNG、JPEG、WebP"],["video","视频理解","MP4 · 最多 128 MB"]]
        .filter(([kind])=>!resources().local||kind!=="data")
        .map(([kind,title,desc])=>{
            const b=button("",fileIcons[kind],()=>chooseResource(kind));
            const s=el("span","skill-copy");s.append(el("strong","",title),el("small","",desc));b.append(s);return b;
        });
    openMenu($("attach"),"skills file-menu",[el("div","effort-heading","发送时上传至 OpenAI · 2 天后过期"),...items]);
    $("attach").setAttribute("aria-expanded",String(!menu.hidden));
};

const previews=new Map();
function acceptPicture(event) {
    if(!event.uuid || typeof event.data!=="string")return;
    if(previews.size>=5) previews.delete(previews.keys().next().value);
    previews.set(event.uuid,event.data);
    for (const img of document.querySelectorAll("img[data-picture]")) {
        if(img.dataset.picture!==event.uuid)continue;
        if(event.data) img.src="data:image/png;base64,"+event.data;else img.alt="原图已移除";
    }
}
function citationLinks(answer,refs) {
    if(!refs.size) return;
    const walker=document.createTreeWalker(answer,NodeFilter.SHOW_TEXT);
    const nodes=[];while(walker.nextNode()) if(!walker.currentNode.parentElement.closest("code,pre,button")) nodes.push(walker.currentNode);
    for(const node of nodes) {
        let i=0;const frag=document.createDocumentFragment();
        for(const m of node.data.matchAll(/\[([^\]\n]{1,240})\]\((https?:\/\/[^\s]+?)\)/g)) {
            const item=refs.get(m[2]);if(!item)continue;
            const b=button(m[1],"",item.open,"source-inline");b.title=item.title;
            frag.append(node.data.slice(i,m.index),b);i=m.index+m[0].length;
        }
        if(i) {frag.append(node.data.slice(i));node.replaceWith(frag);}
    }
}
function renderResults(turn,n,section,answer,last) {
    if(!turn.details)return;
    let cards;try{cards=JSON.parse(turn.details);}catch{return;}
    if(!Array.isArray(cards))return;
    const sources=el("div","sources"),links=new Map(),output=el("div","tool-output");
    cards.forEach((c,index)=>{
        if(!c||typeof c!=="object")return;
        const run=kind=>workspace("result",{turn:n,index,kind});
        if(c.kind==="used"&&Array.isArray(c.names)) {
            const line=el("div","used-tools",c.names.join("  ·  "));line.prepend(icon("sliders"));section.insertBefore(line,answer.parentNode?answer:null);
        } else if(c.kind==="link") {
            const open=()=>run("open"),b=button(c.title||c.host,"external",open,"source");
            b.title=c.url;links.set(c.url,{open,title:c.url});sources.append(b);
        } else if(c.kind==="reference") {
            const ref=el("span","source",c.name);ref.prepend(icon("document"));sources.append(ref);
        } else if(c.kind==="image") {
            const figure=el("div","generated"),img=el("img");
            img.alt="生成图片";img.dataset.picture=c.uuid;
            if(previews.get(c.uuid))img.src="data:image/png;base64,"+previews.get(c.uuid);
            else run("preview");
            figure.append(img,button("保存原图","down",()=>run("save"),"tool-link"));output.append(figure);
        } else if(c.kind==="download") {
            const save=button("保存 "+c.name,"down",()=>run("download"),"tool-link");
            save.title="云端容器有时限，请及时保存";output.append(save);
        } else if(c.kind==="code") {
            const box=el("details","tool-code");box.append(el("summary","",c.name),el("pre","",c.text));output.append(box);
        } else if(c.kind==="issue")output.append(el("div","tool-issue",c.text));
        else if(c.kind==="approval") {
            if(last&&current.gate&&current.gate===c.ticket) {
                output.append(button("审核 "+c.name+(c.count>1?" 等 "+c.count+" 项":""),"connect",()=>run("review"),"tool-link"));
            } else output.append(el("div","tool-issue",last?"授权会话已结束，未继续调用。":"该审批已结束。"));
        }
    });
    citationLinks(answer,links);
    if(sources.childElementCount)section.append(sources);
    if(output.childElementCount)section.append(output);
}
// agent.js sends ready once the dialog handlers are in place.
