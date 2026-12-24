"use strict";
const $ = id => document.getElementById(id);
const paths = {
    sliders:"M4 6h8m5 0h3M4 12h3m5 0h8M4 18h9m5 0h2M17 6a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0ZM12 12a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0ZM18 18a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0Z",
    clip:"m19 11-8.1 8.1a5.25 5.25 0 0 1-7.4-7.4l9-9a3.7 3.7 0 0 1 5.2 5.2l-9 9a2.1 2.1 0 0 1-3-3l8-8",
    cross:"m6 6 12 12M6 18 18 6",
    globe:"M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0Zm-20 0h20M12 2c6 6 6 14 0 20-6-6-6-14 0-20Z",
    picture:"M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2ZM3 17l6-6 6 6m-2-2 3-3 5 5M17 8a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z",
    document:"M5 3h9l5 5v13H5zM14 3v6h5M9 13h6m-6 4h4",
    desktop:"M4 4h16a2 2 0 0 1 2 2v10H2V6a2 2 0 0 1 2-2ZM8 20h8M12 16v4M7 8l2 2-2 2m5 0h4",
    terminal:"M3 4h18v16H3zM7 9l3 3-3 3m6 0h4",
    video:"M3 5h13v14H3zM16 10l5-3v10l-5-3Z",
    connect:"M12 5v5m0 0H5v4m7-4h7v4M9 2h6v4H9zM2 15h6v6H2zM16 15h6v6h-6z",
    layers:"m3 8 9-5 9 5-9 5-9-5Zm0 4.5 9 5 9-5m-18 4.5 9 5 9-5",
    star:"M15 2.7c.8 5.1 1.6 5.9 6.5 6.6-4.9.8-5.7 1.6-6.5 6.5-.8-4.9-1.6-5.7-6.5-6.5C13.4 8.6 14.2 7.8 15 2.7ZM9 14l-6 6m9-4-4 5M7 12l-4 3",
    plus:"M12 5v14M5 12h14",
    sidebar:"M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2ZM9 4v16",
    search:"M17.5 10.5a7 7 0 1 1-14 0 7 7 0 1 1 14 0ZM16 16l5 5",
    chart:"M4 3v15a2 2 0 0 0 2 2h15M9 15v-4m5 4V5m5 10V8",
    coins:"M14 7a5 5 0 1 0-4 7m1-7h.01M21 15a6 6 0 1 1-12 0 6 6 0 1 1 12 0ZM15 13v4",
    external:"M6 18 18 6M7 6h11v11",
    key:"M14 13a5.5 5.5 0 1 0-3-3l-8 8v3h4v-3h3v-2ZM17 7h.01",
    up:"M12 20V4m-7 7 7-7 7 7",
    down:"M12 4v16m-7-7 7 7 7-7",
    chevron:"M6 9l6 6 6-6",
    pen:"m4 16 12-12a2.8 2.8 0 0 1 4 4L8 20l-5 1Zm10-10 4 4M13 20h8",
    translate:"M3 6h12M9 3v3M5 9q2.5 5 7 7M13 6q-1.8 8-10 12m9 3 5-12 5 12m-8-4h6",
    code:"m7 6-5 6 5 6M17 6l5 6-5 6M14 4l-4 16",
    bulb:"M9 17q0-2-2-4a6.8 6.8 0 1 1 10 0q-2 2-2 4ZM10 21h4",
    enter:"M20 5v7a2 2 0 0 1-2 2H4m5-5-5 5 5 5",
    spark:"M10 3q.8 8 8 9-7.2 1-8 9-1-8-8-9 7-1 8-9ZM19 2v6m-3-3h6",
    chat:"M6 4h12a3 3 0 0 1 3 3v8a3 3 0 0 1-3 3H9l-5 3v-4a3 3 0 0 1-1-2V7a3 3 0 0 1 3-3Z",
    more:"M5 12h.2m6.7 0h.2m6.7 0h.2",
    check:"m5 12 4.5 4.5L19 7",
    stop:"M7 6h10a1 1 0 0 1 1 1v10a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1Z",
    copy:"M10 8h9a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-9a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2ZM4 16q-1 0-1-2V5a2 2 0 0 1 2-2h9q2 0 2 2",
    trash:"M3 6h18m-12 0V3h6v3M5 6l1 13a2 2 0 0 0 2 2h8a2 2 0 0 0 2-2l1-13m-9 4v7m4-7v7",
    retry:"M4 5v6h6M4 11a8 8 0 1 1 2 7"
};
function icon(name) {
    const ns = "http://www.w3.org/2000/svg";
    const node = document.createElementNS(ns,"svg"), path=document.createElementNS(ns,"path");
    node.setAttribute("viewBox","0 0 24 24"); node.setAttribute("class","i");
    node.setAttribute("aria-hidden","true"); path.setAttribute("d",paths[name]);
    if (name==="stop") path.setAttribute("fill","currentColor");
    if (name==="more") node.style.strokeWidth="3.25";
    node.append(path);
    return node;
}
for (const marker of document.querySelectorAll("[data-icon]")) marker.replaceWith(icon(marker.dataset.icon));
const efforts = [
    ["persistent","Persistent","后台持续推理，最长 24 小时"],
    ["max","Max","最高固定推理强度"],
    ["xhigh","Extra High","极高"],
    ["high","High","高"],
    ["medium","Medium","中等"],
    ["low","Low","较快回应"]
];
const label = id => efforts.find(x=>x[0]===id)?.[1] || id;
const windowsHost=!!window.chrome?.webview;
function post(action,data={}) {
    if(windowsHost) window.chrome.webview.postMessage({action,...data});
    else window.webkit.messageHandlers.chat.postMessage({action,...data});
}
function button(text,name,action,cls="") {
    const node=el("button",cls);
    if (name) node.append(icon(name));
    if (text) node.append(text);
    node.onclick=action;
    return node;
}
function pulse() {
    const dots=el("span","pulse");
    dots.setAttribute("aria-label","正在生成");
    dots.append(el("i"),el("i"),el("i"));
    return dots;
}
const input=$("prompt"), scrollView=$("scroll"), menu=$("menu"), dialog=$("dialog");
const drafts=new Map();
let current={chat:null, chats:[], key:0, effort:"persistent", busy:0};
let menuAnchor=null, noticeTimer, streamingNode=null, pendingFrame=0, pendingText="", editing=false;
const selected=()=>current.chat?.id||0;
const generating=()=>!!current.chat?.working;
function note(text) {
    clearTimeout(noticeTimer);
    $("toast").textContent=text; $("toast").hidden=false;
    noticeTimer=setTimeout(()=>{$("toast").hidden=true;},text.length>20 ? 4600:2100);
}
function closeMenu() {
    menu.hidden=true; menuAnchor=null;
    $("choose").setAttribute("aria-expanded","false");
    $("skill").setAttribute("aria-expanded","false");
    $("attach").setAttribute("aria-expanded","false");
}
function openMenu(anchor,cls,items) {
    if (!menu.hidden && menuAnchor===anchor) { closeMenu(); return; }
    menuAnchor=anchor; menu.className=cls;
    for(const node of items) if(node.tagName==="BUTTON") {
        node.setAttribute("role","menuitem");
        const action=node.onclick;
        node.onclick=()=>{closeMenu(); action();};
    }
    menu.replaceChildren(...items); menu.hidden=false;
    const r=anchor.getBoundingClientRect(), h=menu.offsetHeight, w=menu.offsetWidth;
    const above=r.top-h-8, below=r.bottom+8;
    if (cls==="models" && Math.max(r.top-46,innerHeight-r.bottom-20)<h) {
        menu.style.top=Math.max(36,Math.floor((innerHeight-h)/2))+"px";
        menu.style.left=Math.max(10,Math.min(r.right+8,innerWidth-w-10))+"px";
        $("choose").setAttribute("aria-expanded","true");
        return;
    }
    const y=above>34 && (cls==="models" || below+h>innerHeight-10) ? above:below;
    menu.style.top=Math.max(34,Math.min(y,innerHeight-h-10))+"px";
    menu.style.left=Math.max(10,Math.min(r.left,innerWidth-w-10))+"px";
    if(cls==="models" || cls==="skills") anchor.setAttribute("aria-expanded","true");
}
function form(options) {
    const field=$("dialogInput"), destructive=!!options.danger;
    $("dialogTitle").textContent=options.title;
    $("dialogText").textContent=options.message;
    $("dialogText").hidden=!options.message;
    $("confirm").textContent=options.confirm||"确定";
    $("confirm").classList.toggle("danger",destructive);
    field.hidden=destructive; field.value=options.value||"";
    field.maxLength=80;
    field.placeholder=options.placeholder||"";
    field.setAttribute("aria-label",options.title);
    const validate=()=>{
        const value=field.value.trim();
        $("confirm").disabled=!destructive && !value;
    };
    field.oninput=validate; validate();
    $("form").onsubmit=event=>{
        event.preventDefault();
        if($("confirm").disabled) return;
        dialog.close(); options.done(field.value.trim());
    };
    dialog.showModal();
    if (destructive) $("cancel").focus(); else {field.focus();field.select();}
}
$("cancel").onclick=()=>dialog.close();
$("choose").onclick=()=>{
    const rows=efforts;
    const items=rows.map(([effort,title,description])=>{
        const node=button("","",()=>{post("effort",{effort});input.focus();});
        const row=el("span","row");
        row.append(el("span","name",title),el("span","desc",description));
        node.append(row);
        if(effort===current.effort) {
            const check=icon("check"); check.classList.add("check");
            node.className="selected"; node.append(check);
        }
        return node;
    });
    items.unshift(el("div","effort-heading","GPT-6.3 Astra · 推理强度"));
    items.splice(2,0,el("hr"));
    items.push(el("div","unavailable","Ultra 暂不支持 API 调用"));
    openMenu($("choose"),"models",items);
};
const cocoaPrefix=/^\$cocoa-way(?:[ \t\r\n]+|$)/;
const activeSkill=()=>cocoaPrefix.test(input.value.trimStart());
function updateSkill() {
    const on=activeSkill();
    $("skill").classList.toggle("selected",on);
    $("skillLabel").textContent=on?"Cocoa-Way":"技能";
    $("skill").title=on?"本条已选择 Cocoa-Way，点击可取消":"为本条消息选择技能";
    $("skill").setAttribute("aria-label",$("skill").title);
}
$("skill").onclick=()=>{
    const on=activeSkill();
    const open=button("","layers",()=>{
        input.value=on?input.value.trimStart().replace(cocoaPrefix,""):"$cocoa-way "+input.value;
        input.focus(); input.setSelectionRange(input.value.length,input.value.length); resizeInput();
    });
    const stack=el("span","skill-copy");
    stack.append(el("strong","","Cocoa-Way"),el("small","",on?"取消本条技能":"Mac 上的 Linux 虚拟机与图形应用"));
    open.append(stack);
    if(on) open.append(icon("check"));
    openMenu($("skill"),"skills",[el("div","effort-heading","仅应用于本条消息"),open]);
};
function threadMenu(anchor,chat) {
    const id=chat.id;
    const rename=button("重命名","pen",()=>form({
        title:"重命名对话",value:chat.title,confirm:"保存",done:title=>post("rename",{id,title})
    }));
    const remove=button("删除对话","trash",()=>{
        if (chat.working) {note("请先停止生成，再删除这条对话。");return;}
        form({title:"删除这条对话？",message:"将从此设备永久删除「"+chat.title+"」及其消息。",danger:true,
            confirm:"删除",done:()=>post("delete",{id})});
    },"danger");
    openMenu(anchor,"",[rename,remove]);
}
function list() {
    const term=$("search").value.trim().toLowerCase();
    const rows=current.chats.filter(c=>c.title.toLowerCase().includes(term)).sort((a,b)=>b.updated-a.updated||b.id-a.id);
    $("recentTitle").textContent=term?"搜索结果":"最近对话";
    const frag=document.createDocumentFragment();
    if(!rows.length) frag.append(el("div","empty",term?"没有匹配的对话标题":"对话记录会显示在这里"));
    for (const chat of rows) {
        const item=el("div","thread"+(selected()===chat.id?" current":""));
        const pick=button("","",()=>{post("open",{id:chat.id});input.focus();},"pick");
        pick.append(chat.working ? pulse():icon("chat"),el("span","",chat.title));
        pick.title=chat.title;
        const more=button("","more",()=>threadMenu(more,chat),"more");
        more.setAttribute("aria-label","管理对话");
        item.append(pick,more);
        item.oncontextmenu=e=>{e.preventDefault();threadMenu(item,chat);};
        frag.append(item);
    }
    $("list").replaceChildren(frag);
}
const isCount = n => Number.isSafeInteger(n) && n>=0;
const formatCount = n => isCount(n) ? n.toLocaleString("zh-CN") : "—";
const expandedUsage = new Set();
function usageView(turn, section, byline, index) {
    const hasUsage=[turn.total,turn.input,turn.output,turn.cached,turn.thinking].some(isCount);
    const limits=[
        ["请求",turn.remainingRequests,turn.limitRequests],
        ["Tokens",turn.remainingTokens,turn.limitTokens],
        ["项目 tokens",turn.remainingProject,turn.limitProject]
    ].filter(([,left])=>isCount(left));
    if (!hasUsage && !limits.length) {
        if (turn.a) byline.append(el("span","no-usage","未返回用量"));
        return;
    }
    const key=selected()+"-"+index;
    const panel=el("div","meter");
    panel.id="meter-"+index;
    const meter=meterFor(turn);
    const caption=isCount(turn.total)?formatCount(turn.total)+" tokens"+(meter?" · ≈"+money(meter.cost):""):hasUsage?"用量明细":"速率余量";
    const toggle=button(caption,"chart",()=>{
        panel.hidden=!panel.hidden;
        if(panel.hidden) expandedUsage.delete(key); else expandedUsage.add(key);
        toggle.setAttribute("aria-expanded",String(!panel.hidden));
        updateJump();
    },"usage-toggle");
    toggle.title="查看本条回复的用量与速率余量";
    toggle.append(icon("chevron"));
    toggle.setAttribute("aria-controls",panel.id);
    toggle.setAttribute("aria-label","本条回复 · "+caption+" · 展开或收起用量明细");
    panel.hidden=!expandedUsage.has(key);
    toggle.setAttribute("aria-expanded",String(!panel.hidden));
    byline.append(toggle);
    if (hasUsage) {
        const grid=el("div","meter-grid");
        for (const [name,value,note,subset] of [
            ["输入",turn.input,"其中缓存命中",turn.cached],["输出",turn.output,"其中推理",turn.thinking]
        ]) {
            const item=el("div","meter-column");
            const line=el("div","meter-main");
            line.append(el("span","",name),el("strong","",formatCount(value)));
            item.append(line);
            if(isCount(subset)) item.append(el("div","meter-note",note+" "+formatCount(subset)));
            grid.append(item);
        }
        panel.append(grid);
        if(meter) {
            const basis=meter.legacy?"旧版本仅有合计，按短上下文估算。":(meter.partial?"部分请求缺少统计。":"");
            const tip=el("p","cost-tip",basis+(meter.requests?meter.requests+" 次请求。":"")+costExplanation);
            panel.append(tip);
        }
    } else panel.append(el("div","meter-absent","此回复未返回 token 用量。"));
    if(limits.length) {
        const rate=el("div","meter-rate");
        rate.append(el("div","meter-rate-label","提交时的速率余量"));
        for (const [name,left,cap] of limits) {
            const row=el("span");
            row.append(name+" ",el("b","",formatCount(left)),isCount(cap)?" / "+formatCount(cap):"");
            rate.append(row);
        }
        rate.title="响应头记录的速率限制窗口，与账户赠送余额分开统计。";
        panel.append(rate);
    }
    section.append(panel);
}
function turnView(turn,last,index) {
    const section=el("section","turn");
    section.append(el("div","question",turn.q));
    const byline=el("div","byline"), logo=el("img");
    logo.src="mark-night.svg"; logo.alt="";
    byline.append(logo,el("span","","GPT-6.3 Astra · "+label(turn.effort)));
    const pending=turn.status===1;
    if (pending) byline.append(pulse());
    section.append(byline);
    const local=!!(turn.toolMask&32);
    if(!pending || local || turn.effort==="persistent") usageView(turn,section,byline,index);
    showProgress(turn,index,section,pending);
    if(pending && local) {
        section.append(el("div","background-info local-activity",current.localActivity||"正在准备本机工具…"));
    } else if(pending && turn.effort==="persistent") {
        const msg=turn.cancelling?"正在请求取消，等待 OpenAI 确认…":turn.pollError?
            "暂时无法查询，请检查网络和密钥。将自动重试查询，不会重新提交。":
            current.busy===selected()?"正在提交后台任务…":"正在后台处理。你可以新建对话，或稍后回来查看。";
        section.append(el("div","background-info",msg));
    }
    const answer=el("div","answer");
    if(pending) {
        answer.classList.add("live");
        streamingNode=document.createTextNode(turn.a);
        answer.append(streamingNode);
    } else if (turn.a) answer.append(markdown(turn.a));
    if (turn.a || pending) section.append(answer);
    if(!pending) renderResults(turn,index,section,answer,last);
    if(last) requestButton(section);
    if(turn.note) {
        const note=el("div","warning");
        const legacy=local&&turn.status===37&&turnCards(turn).some(c=>c?.kind==="code"&&c.name==="本机 Shell · 64 条命令");
        note.append(el("span","",legacy?"旧版本已执行 64 条本机命令后中断。请检查记录，已完成的修改仍然有效。":turn.note));
        if (last) {
            if(turn.status===7||turn.status===19) note.append(button("更新密钥","key",()=>post("key")));
            if(windowsHost && (turn.status===20 || turn.status===8 || turn.status===14 || turn.status===15 || turn.status>=38))
                note.append(button("检查连接","key",()=>post("key")));
            if(local && turn.details) note.append(el("span","","重试可能再次执行命令，请先核对本机更改。"));
            note.append(button("重试","retry",()=>post("retry",{id:selected(),toolMask:toolMask()})));
        }
        section.append(note);
    }
    if(!pending && (turn.a || isCount(turn.input) || isCount(turn.output))) {
        const actions=el("div","message-actions");
        if(turn.a) {
            const copy=button("","copy",()=>post("copy",{text:turn.a}));
            copy.title="复制完整回复"; copy.setAttribute("aria-label",copy.title); actions.append(copy);
        }
        if(isCount(turn.input) || isCount(turn.output)) {
            const text=["输入 "+formatCount(turn.input),"输出 "+formatCount(turn.output)];
            if(isCount(turn.cached)) text.push("缓存 "+formatCount(turn.cached));
            if(isCount(turn.thinking)) text.push("推理 "+formatCount(turn.thinking));
            const stats=el("span","tokens",text.join("  ·  "));
            stats.title="单位为 tokens。缓存已包含在输入中，推理已包含在输出中。";
            actions.append(stats);
        }
        section.append(actions);
    }
    return section;
}
const nearEnd=()=>scrollView.scrollHeight-scrollView.scrollTop-scrollView.clientHeight<72;
function updateJump() { $("jump").hidden=!selected() || nearEnd(); }
function bottom() { scrollView.scrollTop=scrollView.scrollHeight; updateJump(); }
$("jump").onclick=bottom;
scrollView.addEventListener("scroll",updateJump,{passive:true});
function updateSend() {
    updateSkill();
    const stop=generating(), send=$("send");
    const waiting=current.chat?.turns.at(-1)?.cancelling;
    send.disabled=stop ? !!waiting : !!current.busy || !input.value.trim().replace(cocoaPrefix,"").trim();
    send.title=stop ? (waiting?"取消中":"停止生成"):"发送　↵";
    send.setAttribute("aria-label",send.title);
    if(send.dataset.mode!==(stop?"stop":"send")) {
        send.dataset.mode=stop?"stop":"send"; send.replaceChildren(icon(stop?"stop":"up"));
    }
    $("returnBusy").hidden=!current.busy || stop || selected()===current.busy;
}
function resizeInput() {
    const stick=nearEnd();
    input.style.height="0px";
    input.style.height=input.scrollHeight+"px";
    updateSend();
    if(stick && selected()) bottom(); else updateJump();
}
function render(state) {
    closeMenu();
    const prev=selected(), oldHeight=scrollView.scrollTop;
    const id=state.chat?.id||0, changed=id!==prev;
    const justFinished=!changed&&generating()&&!state.chat?.working;
    const stick=changed || state.sent || nearEnd() || (!generating() && state.chat?.working);
    if(state.sent) {
        drafts.delete(prev); input.value="";
    } else if(changed) {
        if(input.value && (!prev||state.chats.some(c=>c.id===prev))) drafts.set(prev,input.value);
        else drafts.delete(prev);
        input.value=drafts.get(id)||"";
    }
    for(const key of drafts.keys()) if(key && !state.chats.some(c=>c.id===key)) drafts.delete(key);
    if(changed || state.sent) expandedUsage.clear();
    current=state;
    updateTools(prev,state);
    $("layout").classList.toggle("talking",!!id);
    $("intro").hidden=$("prompts").hidden=!!id;
    scrollView.hidden=!id;
    $("title").textContent=state.chat?.title||"新对话";
    $("title").title=state.chat?.title||"";
    $("effortLabel").textContent=label(state.effort);
    if(windowsHost && state.version) $("updates").querySelector("kbd").textContent=state.version;
    $("keyLabel").textContent=state.key?"API 密钥":"设置 API 密钥";
    $("key").classList.toggle("set",!!state.key);
    $("key").title=["设置 OpenAI API 密钥","仅本次使用，点击管理",windowsHost?"已保存到 Windows 凭据管理器，点击管理":"已保存到本机钥匙串，点击管理"][state.key];
    if(state.sent) { $("search").value=""; $("list").scrollTop=0; }
    list();
    if (pendingFrame) cancelAnimationFrame(pendingFrame);
    pendingFrame=0; pendingText=""; streamingNode=null;
    const turns=state.chat?.turns||[];
    $("messages").replaceChildren(...turns.map((t,i)=>turnView(t,i===turns.length-1,i)));
    resizeInput();
    if(stick) bottom(); else {scrollView.scrollTop=oldHeight; updateJump();}
    if((changed || state.sent) && !dialog.open && !requestBox.open) input.focus({preventScroll:true});
    syncRequest(changed,justFinished);
}
function delta(event) {
    if(event.id!==selected() || !streamingNode) return;
    pendingText+=event.text;
    if(pendingFrame) return;
    pendingFrame=requestAnimationFrame(()=>{
        const stick=nearEnd();
        streamingNode.appendData(pendingText); pendingText=""; pendingFrame=0;
        if(stick) bottom(); else updateJump();
    });
}
function newChat() {
    if(dialog.open||$("toolPanel").open||requestBox.open) return;
    closeMenu(); $("search").value="";
    post("new"); input.focus();
}
function openSearch() {
    if(dialog.open||$("toolPanel").open||requestBox.open) return;
    closeMenu(); $("layout").classList.remove("fold"); $("search").focus(); $("search").select();
}
function toggleSidebar() {
    closeMenu(); $("layout").classList.toggle("fold"); resizeInput();
}
window.receive=event=>{
    switch(event.type) {
        case "state":render(event.value);break;
        case "picture":acceptPicture(event);break;
        case "sky":window.quantumFrame?.(event);break;
        case "delta":delta(event);break;
        case "note":note(event.text);break;
        case "new":newChat();break;
        case "search":openSearch();break;
        case "sidebar":toggleSidebar();break;
    }
};
function submit() {
    const text=input.value.trim();
    if(text.replace(cocoaPrefix,"").trim() && !current.busy && !generating()) post("send",{text,id:selected(),toolMask:toolMask()});
}
$("new").onclick=newChat;
$("toggle").onclick=toggleSidebar;
$("key").onclick=()=>post("key");
$("studio").onclick=()=>post("studio");
$("search").oninput=list;
$("search").onkeydown=e=>{
    if(e.isComposing || e.keyCode===229) return;
    if(e.key==="Enter") $("list").querySelector(".pick")?.click();
    if(e.key==="Escape") {e.preventDefault();$("search").value="";list();input.focus();}
};
$("send").onclick=()=>{
    if(generating()) post("stop",{id:selected()});
    else submit();
};
$("returnBusy").onclick=()=>post("open",{id:current.busy});
input.addEventListener("input",resizeInput);
input.addEventListener("compositionstart",()=>{editing=true;});
input.addEventListener("compositionend",()=>{editing=false;});
input.onkeydown=e=>{
    if(e.isComposing || e.keyCode===229 || editing) return;
    if(e.key==="Enter" && !e.shiftKey && !e.altKey && !e.ctrlKey) {
        e.preventDefault(); if(!e.repeat) submit();
    }
};
for(const item of document.querySelectorAll("#prompts button")) item.onclick=()=>{
    const starter=item.dataset.prompt;
    const body=input.value.trim()?input.value:"";
    input.value=starter+body; input.focus(); input.setSelectionRange(input.value.length,input.value.length); resizeInput();
};
document.addEventListener("pointerdown",e=>{
    if(!menu.hidden && !menu.contains(e.target) && !menuAnchor?.contains(e.target)) closeMenu();
});
document.addEventListener("keydown",e=>{
    if(e.isComposing||dialog.open) return;
    if(e.key==="Escape" && !menu.hidden) {e.preventDefault();closeMenu();input.focus();}
    if(!menu.hidden && (e.key==="ArrowDown" || e.key==="ArrowUp")) {
        e.preventDefault();
        const items=[...menu.querySelectorAll("button")];
        let idx=items.indexOf(document.activeElement);
        if(idx<0) idx=e.key==="ArrowDown"?-1:0;
        items[(idx+(e.key==="ArrowDown"?1:-1)+items.length)%items.length]?.focus();
    }
});
window.addEventListener("resize",()=>{closeMenu();resizeInput();});
// agent.js installs the attachment and result handlers before the first snapshot.
