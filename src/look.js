// “样子”：一整个聊天界面，是 AI 写的一份网页。它关在笼子里跑：碰不到密钥和存档，也上不了网。
// 跟外面只有三件事能做：home.onState(f) 收到现在的聊天，home.send(文字) 发一句，home.stop() 打断。

export const MAX = 240_000;

// 塞进每个样子里的那一小段。probe 是考试：真的打字、真的点发送，看能不能用
const SDK = String.raw`(()=>{
const host=parent,subs=[];let last=null,sent=null,test=false;
const post=m=>host.postMessage(Object.assign({nh:1},m),'*'),bad=m=>post({t:'error',text:String(m||'出错了').slice(0,300)});
addEventListener('error',e=>bad(e.message+(e.lineno?'（第 '+e.lineno+' 行）':'')));
addEventListener('unhandledrejection',e=>bad(e.reason&&e.reason.message||e.reason));
const run=f=>{try{f(last)}catch(e){bad(e.message)}};
Object.defineProperty(window,'home',{value:Object.freeze({
onState(f){if(typeof f==='function'){subs.push(f);if(last)run(f)}},
send(t){t=String(t==null?'':t).trim();if(!t)return;sent=t;if(!test)post({t:'send',text:t.slice(0,8000)})},
stop(){if(!test)post({t:'stop'})}})});
const wait=ms=>new Promise(r=>setTimeout(r,ms)),flat=s=>String(s).replace(/\s+/g,'');
const seen=e=>{const r=e.getBoundingClientRect(),s=getComputedStyle(e);return r.width>16&&r.height>10&&s.visibility!=='hidden'&&s.display!=='none'&&+s.opacity>.05&&r.bottom>0&&r.top<innerHeight&&r.right>0&&r.left<innerWidth};
async function probe(id,want){test=true;const p=[];
try{for(let i=0;i<10&&!innerWidth;i++)await wait(100);if(!innerWidth){test=false;return post({t:'probe',id,blind:true,problems:[]})}const box=[...document.querySelectorAll('textarea,input:not([type]),input[type=text],input[type=search],[contenteditable]:not([contenteditable=false])')].find(seen);
if(!box)p.push('屏幕上找不到能打字的地方');else{
if(parseFloat(getComputedStyle(box).fontSize)<16)p.push('输入框的字小于 16px，手机上一点就会放大');
const line='试着说一句',edit=box.isContentEditable;sent=null;box.focus();
if(edit)box.textContent=line;else Object.getOwnPropertyDescriptor(box.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype,'value').set.call(box,line);
box.dispatchEvent(new Event('input',{bubbles:true}));await wait(60);
const a=box.getBoundingClientRect(),far=b=>{const r=b.getBoundingClientRect();return Math.hypot(r.left+r.width/2-a.right,r.top+r.height/2-(a.top+a.height/2))};
for(const b of [...document.querySelectorAll('button,[role=button],input[type=submit]')].filter(seen).sort((x,y)=>far(x)-far(y)).slice(0,4)){b.click();await wait(90);if(sent)break}
if(!sent){box.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',code:'Enter',keyCode:13,bubbles:true,cancelable:true}));await wait(90)}
if(sent!==line)p.push('打了字，却发不出去');
else if((edit?box.textContent:box.value).trim())p.push('发出去以后，输入框没有清空');
if(box.isConnected)box.blur()}
const all=flat(document.body.innerText||'');for(const w of want||[])if(!all.includes(flat(w)))p.push('这句话没有显示出来：'+w);
if(document.documentElement.scrollWidth>innerWidth+3)p.push('内容比屏幕宽，会左右滑出去')}catch(e){p.push(e.message)}
test=false;post({t:'probe',id,problems:p})}
addEventListener('message',e=>{const d=e.data;if(e.source!==host||!d||d.nh!==1)return;if(d.t==='state'){last=d.state;subs.forEach(run)}if(d.t==='probe')probe(d.id,d.want)});
addEventListener('DOMContentLoaded',()=>post({t:'hello'}));
})();`;

const CAGE = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; form-action 'none'; base-uri 'none'";

// AI 的回答里挑出那份网页
export function pick(answer) {
  let s = String(answer || '').trim();
  const fence = s.match(/```(?:html)?\s*\n([\s\S]*?)\n?```/i); if (fence) s = fence[1];
  const at = s.search(/<!doctype|<html|<head|<style|<body|<main|<div/i); if (at > 0) s = s.slice(at);
  const end = s.toLowerCase().lastIndexOf('</html>'); if (end > 0) s = s.slice(0, end + 7);
  return s.trim();
}

// 不用跑就看得出来的毛病
export function glance(html) {
  const p = [];
  if (!html || html.length < 200) return ['没有写出界面'];
  if (html.length > MAX) p.push('太大了，要在 ' + MAX / 1000 + ' KB 以内');
  if (!/home\s*\.\s*onState/.test(html)) p.push('没有用 home.onState 显示聊天');
  if (!/home\s*\.\s*send/.test(html)) p.push('没有用 home.send 发消息');
  if (/<(script|link|img|iframe|source)\b[^>]*\b(src|href)\s*=\s*["']?\s*(https?:)?\/\//i.test(html)) p.push('用了外面的文件，笼子里打不开，全部写在自己里面');
  return p;
}

// 关进笼子：笼子和那一小段永远排在最前面，AI 写的东西只能在它们后面
export function cage(html) {
  const body = String(html).replace(/<!doctype[^>]*>/gi, '').replace(/<\/?(html|head)(\s[^>]*)?>/gi, '');
  return `<!doctype html><html lang="zh"><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="${CAGE}"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><script>${SDK}</script>${body}`;
}
