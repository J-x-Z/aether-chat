"use strict";
// Small, deliberately non-HTML Markdown renderer. Neither user input nor API
// output is inserted into HTML, activated as a URL, or interpreted as script.
function el(tag, cls, value) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (value !== undefined) node.textContent = value;
    return node;
}
function inline(parent, value) {
    const re = /(\x60[^\x60\n]+\x60|\*\*[^*\n]+\*\*|~~[^~\n]+~~|\*[^*\n]+\*)/g;
    let start = 0;
    for (const m of value.matchAll(re)) {
        if (m.index > start) parent.append(value.slice(start, m.index));
        const a = m[0], tag = a.startsWith("\x60") ? "code" : a.startsWith("**") ? "strong" : a.startsWith("~~") ? "s" : "em";
        const k = tag === "strong" || tag === "s" ? 2 : 1;
        parent.append(el(tag,"",a.slice(k,-k)));
        start = m.index + a.length;
    }
    parent.append(value.slice(start));
    return parent;
}
function codeBlock(language, code) {
    const box = el("section","code");
    const header = el("div","code-head");
    const copy = el("button");
    copy.append(icon("copy"),"复制代码");
    copy.onclick = () => post("copy",{text:code});
    header.append(el("span","",language.slice(0,40) || "代码"),copy);
    const pre = el("pre");
    pre.append(el("code","",code));
    box.append(header,pre);
    return box;
}
function tableCells(line) { return line.trim().replace(/^\||\|$/g,"").split("|").map(x=>x.trim()); }
function markdown(text) {
    const content = document.createDocumentFragment();
    const lines = text.replace(/\r\n?/g,"\n").split("\n");
    const block = /^(\s*$|#{1,6}\s+|>\s?|[-*+]\s+|\d+[.)]\s+| {0,3}\x60{3,}| {0,3}~{3,}|---+\s*$)/;
    const tableAt = idx => idx+1 < lines.length && lines[idx].includes("|") && lines[idx+1].includes("|") &&
        tableCells(lines[idx+1]).every(x=>/^:?-{3,}:?$/.test(x));
    let i=0;
    while (i < lines.length) {
        const line = lines[i++];
        if (!line.trim()) continue;
        let m = line.match(/^ {0,3}(\x60{3,}|~{3,})(.*)$/);
        if (m) {
            const code = [];
            while (i<lines.length && !lines[i].trimStart().startsWith(m[1])) code.push(lines[i++]);
            if (i<lines.length) i++;
            content.append(codeBlock(m[2].trim(),code.join("\n"))); continue;
        }
        if (tableAt(i-1)) {
            i++;
            const wrap = el("div","tablebox"), table = el("table");
            const row = (value,tag) => {
                const tr = el("tr");
                for (const cell of tableCells(value)) tr.append(inline(el(tag),cell));
                table.append(tr);
            };
            row(line,"th");
            while (i<lines.length && lines[i].includes("|")) row(lines[i++],"td");
            wrap.append(table); content.append(wrap); continue;
        }
        if ((m = line.match(/^(#{1,6})\s+(.+)/))) {
            content.append(inline(el("h"+Math.min(4,m[1].length+1)),m[2])); continue;
        }
        if (/^---+\s*$/.test(line)) { content.append(el("hr")); continue; }
        if (line.startsWith(">")) {
            const quote = [line.replace(/^>\s?/,"")];
            while (i<lines.length && lines[i].startsWith(">")) quote.push(lines[i++].replace(/^>\s?/,""));
            content.append(inline(el("blockquote"),quote.join("\n"))); continue;
        }
        if (/^([-*+]|\d+[.)])\s+/.test(line)) {
            const ordered = /^\d/.test(line), list = el(ordered?"ol":"ul");
            const re = ordered ? /^\d+[.)]\s+/ : /^[-*+]\s+/;
            if (ordered) list.start = parseInt(line,10) || 1;
            --i;
            while (i<lines.length && re.test(lines[i])) list.append(inline(el("li"),lines[i++].replace(re,"")));
            content.append(list); continue;
        }
        const paragraph = [line];
        while (i<lines.length && !block.test(lines[i]) && !tableAt(i)) paragraph.push(lines[i++]);
        content.append(inline(el("p"),paragraph.join("\n")));
    }
    return content;
}
