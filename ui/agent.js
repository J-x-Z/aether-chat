"use strict";
// The host owns permissions and continuation tokens. The page only renders
// public summaries, builds answers and refers to a pending decision by ticket.
const requestBox=$("requestBox"), requestsSeen=new Set(), answerDrafts=new Map(), reportState=new Map();
const money=units=>"$"+(units/1e7).toFixed(units<100000?4:2);
const budgetChoices=[25,50,100,200];
const costExplanation="按 Astra 标准文本价格估算 · 缓存输入单独计价，输出已含推理。未含工具、图像、缓存写入等费用，实际以平台账单为准。";
function turnCards(t) {
    try { const cards=JSON.parse(t?.details||"[]");return Array.isArray(cards)?cards:[]; } catch { return []; }
}
function meterFor(t) {
    const m=turnCards(t).find(c=>c?.kind==="meter");
    if(m&&isCount(m.cost)) return m;
    if(!isCount(t.input)||!isCount(t.output)) return null;
    const c=Math.min(t.input,t.cached||0), local=!!(t.toolMask&32);
    // Older local histories lack the individual request sizes.
    const long=!local&&t.input>272000;
    return {cost:(t.input-c)*(long?160:80)+c*(long?8:4)+t.output*(long?600:400),legacy:local};
}
function showProgress(t,i,section,pending) {
    const cards=turnCards(t);
    const items=cards.filter(c=>["progress","reasoning"].includes(c?.kind)&&c.text);
    const log=cards.find(c=>c?.kind==="code"&&c.name?.startsWith("本机 Shell"));
    if(pending&&log?.text) items.push({kind:"command",text:log.text.split("\n").slice(-8).join("\n")});
    if(!items.length) return;
    const key=selected()+"."+i;
    const box=el("details","work-report"),list=el("div","work-list");
    const reasoning=items.some(c=>c.kind==="reasoning");
    const head=el("summary","",reasoning?"推理摘要与进度":"工作进度");
    head.prepend(icon("layers"));head.append(el("small","",String(items.length)),icon("chevron"));
    for(const c of items) {
        const line=el("div","work-line");
        line.append(el("span","",c.kind==="reasoning"?"推理摘要":c.kind==="command"?"本机执行":"进度"),el("p","",c.text));
        list.append(line);
    }
    box.append(head,list);
    box.open=reportState.has(key)?reportState.get(key):pending;
    head.onclick=()=>reportState.set(key,!box.open);
    section.append(box);
    if(pending) requestAnimationFrame(()=>{if(list.isConnected)list.scrollTop=list.scrollHeight;});
}
function lastRequest() {
    const t=current.chat?.turns?.at(-1);
    if(!t) return null;
    const point=current.checkpoint;
    if(point&&t.status===1&&point.ticket) return {...point,mode:"budget",key:point.ticket};
    if(t.status!==0) return null;
    const card=turnCards(t).find(c=>c?.kind==="question");
    if(card&&Array.isArray(card.questions)&&card.questions.length) {
        return {mode:"ask",ticket:card.ticket,questions:card.questions,key:card.ticket};
    }
    // A plain final follow-up may not use the function. Offer the same input
    // surface without inferring permission, parsing arbitrary code or sending it.
    const line=(t.a||"").trim().split("\n").at(-1).trim();
    if(line.length>2 && line.length<=300 && /[?？]$/.test(line) &&
       /你|您|是否|需要|希望|哪[个里一]|可以吗|要不要|继续吗|怎么选|请确认|请问|would you|should I|can you|which|could you/i.test(line))
        return {mode:"ask",key:selected()+"-"+current.chat.turns.length+"-"+line,plain:true,questions:[{question:line,options:[]}]};
    return null;
}
function openRequest() {
    const q=lastRequest();
    if(!q || requestBox.open || dialog.open || panel.open) return;
    closeMenu();
    const id=selected(), budget=q.mode==="budget";
    requestBox.dataset.key=q.key;
    requestsSeen.add(q.key);
    const top=el("div","request-top"), badge=el("span","request-type",budget?"本机任务已暂停":"Astra 等待你的答复");
    badge.prepend(icon(budget?"coins":"chat"));
    const later=button("","cross",()=>requestBox.close(),"icon-button");
    later.setAttribute("aria-label","稍后处理");later.title="稍后处理";
    top.append(badge,later);
    const fields=el("div","request-body"), foot=el("div","request-actions");
    const sub=el("p","request-note");
    const active=()=>id===selected()&&lastRequest()?.key===q.key;
    if(budget) {
        fields.append(el("h2","","要继续执行吗？"));
        const stats=el("div","check-stats");
        for(const [name,value] of [["估算文本费用",money(q.cost)],["请求",q.requests+" 次"],["本机命令",q.commands+" 条"]]){
            const stat=el("div");stat.append(el("span","",name),el("b","",value));stats.append(stat);
        }
        fields.append(stats);
        fields.append(el("p","checkpoint-info","当前进度已保留。"+(q.failed?q.failed+" 条命令超时或返回非零状态。":"")+"继续会从当前步骤往下执行，不会重跑已完成的命令。"));
        sub.textContent=(q.partial?"部分请求缺少用量。":"")+"再增加约 $"+(q.cents/100).toFixed(2)+" 文本费用、10 次请求或 16 条命令会再次暂停。单次请求可能超出提醒值。";
        sub.title=costExplanation;
        const decide=choice=>{if(active()) { requestBox.close();workspace("decision",{choice,ticket:q.ticket}); }};
        foot.append(button("直接收尾","",()=>decide("finish"),"quiet-action"),
            button("继续执行","",()=>decide("continue"),"primary-action"));
        foot.firstChild.title="保留命令记录，不再提交 API 请求";
    } else {
        const answers=answerDrafts.get(q.key)||q.questions.map(()=>"");
        answerDrafts.set(q.key,answers);
        const confirm=button("提交回答","up",()=>{
            if(!active() || current.busy || answers.some(a=>!a.trim())) return;
            requestBox.close();answerDrafts.delete(q.key);
            if(q.ticket&&q.ticket===current.gate) workspace("answer",{ticket:q.ticket,answers});
            else post("send",{text:answers.join("\n"),id,toolMask:toolMask()});
        },"primary-action");
        const valid=()=>{confirm.disabled=!!current.busy||answers.some(a=>!a.trim());};
        q.questions.forEach((question,n)=>{
            const field=el("div","ask-field");
            field.append(el("h2","",(q.questions.length>1?(n+1)+". ":"")+question.question));
            const choices=el("div","ask-options");
            const input=el("textarea","ask-other");
            input.rows=2;input.maxLength=3000;
            input.placeholder=question.options?.length?"或者输入自己的答案…":"输入你的答案…";
            input.setAttribute("aria-label","第 "+(n+1)+" 个问题的回答");
            const refresh=()=>{
                [...choices.children].forEach((b,i)=>b.setAttribute("aria-pressed",String(answers[n]===question.options[i])));
                valid();
            };
            (question.options||[]).forEach((choice,i)=>{
                const b=button("","",()=>{answers[n]=choice;input.value="";refresh();},"ask-choice");
                b.append(el("span","choice-number",String(i+1)),el("span","",choice),icon("check"));
                choices.append(b);
            });
            if(!(question.options||[]).includes(answers[n])) input.value=answers[n];
            input.oninput=()=>{answers[n]=input.value.trim();refresh();};
            if(choices.childElementCount)field.append(choices);
            field.append(input);fields.append(field);refresh();
        });
        sub.textContent="回答将发送给 Astra。不要填写密钥、验证码或密码。";
        foot.append(button("稍后回答","",()=>requestBox.close(),"quiet-action"),confirm);
    }
    requestBox.replaceChildren(top,fields,sub,foot);
    requestBox.showModal(); later.focus({preventScroll:true});
}
function syncRequest(changed,justFinished) {
    const q=lastRequest();
    if(requestBox.open&&(!q || q.key!==requestBox.dataset.key)) requestBox.close();
    if(!q || requestsSeen.has(q.key) || (q.plain&&!justFinished) || (current.busy&&q.mode!=="budget"))return;
    if(!panel.open&&!dialog.open) openRequest();
}
function requestButton(section) {
    const q=lastRequest();
    if(!q) return;
    const budget=q.mode==="budget";
    const b=button(budget?"决定是否继续":"回答问题",budget?"coins":"chat",openRequest,"request-open");
    b.disabled=!budget&&!!current.busy;
    section.append(b);
}
function budgetRow(r) {
    const control=el("div","compute-choice");
    for(const cents of budgetChoices){
        const b=button("$"+(cents/100).toFixed(2),"",()=>workspace("budget",{value:cents}));
        b.setAttribute("aria-pressed",String(cents===(r.budgetCents||50)));
        b.disabled=generating();control.append(b);
    }
    return toolRow("coins","本机费用提醒","每次达到提醒值后暂停询问",control);
}
$("updates").onclick=()=>post("updates");
panel.onclose=()=>syncRequest(false,false);
dialog.addEventListener("close",()=>syncRequest(false,false));
if(windowsHost) {
    window.chrome.webview.addEventListener("message",e=>window.receive(e.data));
    for(const k of document.querySelectorAll("kbd")) k.textContent=k.textContent.replace("⌘","Ctrl+");
    $("toggle").title="显示或隐藏侧栏　Ctrl+Shift+S";
    const theme=button("","bulb",()=>post("theme"),"icon-button");
    theme.title="切换深色星空和浅色波浪";theme.setAttribute("aria-label",theme.title);
    $("key").before(theme);
    document.addEventListener("keydown",e=>{
        if(!e.ctrlKey||e.altKey||e.isComposing||document.querySelector("dialog[open]"))return;
        const fn={"n":newChat,"k":openSearch,",":()=>post("key"),"S":toggleSidebar}[e.key];
        if(fn) {e.preventDefault();fn();}
    });
}
post("ready");
