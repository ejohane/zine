import type { Env } from './types';

/**
 * `/admin`: usage across every account, for ADMIN_OWNERS (src/admin.ts, docs/admin.md). The page
 * is a public shell with no data: it signs in with Clerk like the inspector and reads
 * `/v1/admin/*` with that session, which the API refuses (404) for anyone else. Every value from
 * the API, names and emails included, is written with textContent, never as HTML.
 */
export function adminPage(env: Env, nonce: string) {
  const key = env.CLERK_PUBLISHABLE_KEY ?? '';
  const issuer = new URL(env.AUTH_ISSUER).origin;
  const escape = (text: string) =>
    text.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;');
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex"><title>Zine · Admin</title>
<style>
:root{color-scheme:light;--canvas:#f7f7f5;--surface:#fff;--text:#20211f;--muted:#5b6059;--line:#dcdfd8;--strong-line:#c9cdc5;--action:#263b2c;--bar:#3d6b4a;--bar-hover:#263b2c;--focus:#205ec2;font:15px/1.5 system-ui,sans-serif;color:var(--text);background:var(--canvas)}
*{box-sizing:border-box}body{margin:0}main{max-width:1280px;margin:auto;padding:32px 28px 64px}
header{display:flex;align-items:center;justify-content:space-between;gap:24px;border-bottom:1px solid var(--strong-line);padding-bottom:20px;margin-bottom:28px}
h1{font-size:26px;letter-spacing:-.02em;margin:0}h2{font-size:18px;margin:0 0 12px}h3{font-size:15px;margin:20px 0 8px}
.muted{color:var(--muted);font-size:14px}button,select{font:inherit;border:1px solid var(--strong-line);border-radius:6px;background:var(--surface);color:var(--text);padding:8px 14px;cursor:pointer}button:hover{background:#ecefe9}
:focus-visible{outline:3px solid var(--focus);outline-offset:2px}[hidden]{display:none!important}
#sign-in{max-width:420px;margin:40px auto}#session{display:flex;align-items:center;gap:14px}
.controls{display:flex;align-items:center;gap:12px;margin-bottom:20px}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px;margin-bottom:28px}
.tile{background:var(--surface);border:1px solid var(--line);border-radius:10px;padding:14px 16px}.tile .value{font-size:28px;font-weight:650;letter-spacing:-.02em;font-variant-numeric:tabular-nums}.tile .label{color:var(--muted);font-size:13px}
.panel{background:var(--surface);border:1px solid var(--line);border-radius:10px;padding:18px 20px;margin-bottom:28px}
.chart{position:relative;height:160px;display:flex;align-items:flex-end;gap:2px;border-bottom:1px solid var(--strong-line);padding-top:8px}
.chart .col{flex:1;display:flex;align-items:flex-end;height:100%;cursor:default}.chart .bar{width:100%;background:var(--bar);border-radius:4px 4px 0 0;min-height:2px}.chart .col:hover .bar{background:var(--bar-hover)}
.axis{display:flex;justify-content:space-between;color:var(--muted);font-size:12px;margin-top:6px;font-variant-numeric:tabular-nums}
#tip{position:fixed;pointer-events:none;background:var(--text);color:#fff;font-size:13px;padding:6px 10px;border-radius:6px;white-space:pre;z-index:10}
.table-wrap{overflow-x:auto}table{border-collapse:collapse;width:100%;font-size:14px;font-variant-numeric:tabular-nums}
th,td{text-align:right;padding:8px 10px;border-bottom:1px solid var(--line);white-space:nowrap}th:first-child,td:first-child{text-align:left}th{font-size:12px;color:var(--muted);font-weight:600;text-transform:uppercase;letter-spacing:.03em}
tbody tr{cursor:pointer}tbody tr:hover{background:#f1f3ef}tbody tr[aria-selected="true"]{background:#e6ede6}
.who{display:flex;flex-direction:column}.who .id{color:var(--muted);font-size:12px}.badge{display:inline-block;font-size:11px;border:1px solid var(--strong-line);border-radius:999px;padding:0 6px;margin-left:6px;color:var(--muted)}
.detail-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:20px}.list{margin:0;padding:0;list-style:none}.list li{display:flex;justify-content:space-between;gap:12px;padding:4px 0;border-bottom:1px solid var(--line);font-size:14px}.list li span:last-child{font-variant-numeric:tabular-nums;color:var(--muted)}
#message{margin:40px 0;color:var(--muted)}
.sessions{margin-top:8px}.session{border-top:1px solid var(--line);padding:10px 0}.session summary{cursor:pointer;display:flex;flex-wrap:wrap;gap:6px 14px;align-items:baseline}.session summary strong{font-variant-numeric:tabular-nums}
.path{color:var(--muted);font-size:14px}.events{margin:8px 0 0;padding:0;list-style:none;font-size:13px}.events li{display:grid;grid-template-columns:90px 150px 1fr;gap:10px;padding:3px 0;border-bottom:1px dashed var(--line)}.events li span:first-child{color:var(--muted);font-variant-numeric:tabular-nums}.events .problem{color:#9b2c1f}
.wide{grid-column:1/-1}h4{font-size:14px;margin:12px 0 4px}table.plain tbody tr{cursor:default}table.plain tbody tr:hover{background:none}td.problem{color:#9b2c1f}.events.items li{grid-template-columns:130px 130px 1fr}
@media(max-width:760px){main{padding:20px 16px}header{flex-direction:column;align-items:flex-start}}
</style>
${key ? `<script nonce="${nonce}" defer crossorigin="anonymous" src="${escape(issuer)}/npm/@clerk/ui@1/dist/ui.browser.js"></script><script nonce="${nonce}" defer crossorigin="anonymous" data-clerk-publishable-key="${escape(key)}" src="${escape(issuer)}/npm/@clerk/clerk-js@6/dist/clerk.browser.js"></script>` : ''}
</head><body><main>
<header><div><h1>Zine admin</h1><div class="muted">Usage across every account</div></div><div id="session"><span id="session-status" role="status">${key ? 'Loading sign-in…' : 'Sign-in is not configured'}</span><button id="sign-out" hidden>Sign out</button></div></header>
<div id="sign-in"></div>
<p id="message" hidden></p>
<div id="dashboard" hidden>
 <div class="controls"><label for="days" class="muted">Period</label><select id="days"><option value="7">Last 7 days</option><option value="30" selected>Last 30 days</option><option value="90">Last 90 days</option><option value="365">Last year</option></select><span id="updated" class="muted"></span></div>
 <div class="tiles" id="tiles"></div>
 <section class="panel"><h2>Active accounts per day</h2><div class="chart" id="chart" role="img" aria-label="Active accounts per day"></div><div class="axis"><span id="axis-from"></span><span id="axis-max" class="muted"></span><span id="axis-to"></span></div></section>
 <section class="panel"><h2>Accounts</h2><p class="muted" id="profiles-note" hidden>Names and emails are unavailable: the API has no Clerk secret key, so accounts show by id.</p><div class="table-wrap"><table><thead><tr><th>Account</th><th>Last active</th><th>Days active</th><th>Sessions</th><th>Opens</th><th>Finishes</th><th>Saves</th><th>Triaged</th><th>Searches</th><th>App / web / MCP</th><th>Library</th><th>Inbox</th><th>Following</th><th>Home edition</th><th>App</th><th>Problems</th></tr></thead><tbody id="users"></tbody></table></div></section>
 <section class="panel" id="detail" hidden><h2 id="detail-title"></h2><div class="muted" id="detail-sub"></div><div class="detail-grid" id="detail-body"></div></section>
</div>
<div id="tip" hidden></div>
</main>
<script nonce="${nonce}">
const $=(id)=>document.getElementById(id);
const el=(tag,props={},...children)=>{const node=document.createElement(tag);for(const [k,v] of Object.entries(props)){if(k==='text')node.textContent=v;else if(k==='class')node.className=v;else node.setAttribute(k,v);}for(const child of children)if(child!=null)node.append(child);return node;};
const n=(value)=>new Intl.NumberFormat().format(value??0);
const ago=(iso)=>{if(!iso)return '—';const s=(Date.now()-Date.parse(iso))/1000;if(s<90)return 'just now';const m=s/60;if(m<90)return Math.round(m)+' min ago';const h=m/60;if(h<36)return Math.round(h)+' h ago';return Math.round(h/24)+' d ago';};
const day=(iso)=>new Date(iso+'T00:00:00Z').toLocaleDateString(undefined,{month:'short',day:'numeric',timeZone:'UTC'});
let selected=null;
const problemsText=(p)=>{const parts=[];if(p.crashes)parts.push(n(p.crashes)+' crash'+(p.crashes===1?'':'es'));if(p.hangs)parts.push(n(p.hangs)+' hang'+(p.hangs===1?'':'s'));if(p.errors)parts.push(n(p.errors)+' error'+(p.errors===1?'':'s'));return parts.join(' · ')||'—';};
const clock=(iso)=>new Date(iso).toLocaleString(undefined,{month:'short',day:'numeric',hour:'numeric',minute:'2-digit'});
const time=(iso)=>new Date(iso).toLocaleTimeString(undefined,{hour:'numeric',minute:'2-digit',second:'2-digit'});
const length=(s)=>s<60?s+' s':s<3600?Math.round(s/60)+' min':(s/3600).toFixed(1)+' h';
const eventLabels={session_started:'Session started',screen_viewed:'Screen',item_shown:'Card shown',item_opened:'Opened',item_progressed:'Progress',item_finished:'Finished',item_saved:'Saved',inbox_triaged:'Inbox',item_archived:'Archived',item_unarchived:'Unarchived',search_run:'Search',app_backgrounded:'Left the app',onboarding_step:'First run',app_error:'Error',app_diagnostic:'Crash report',edition_published:'Home edition',item_feedback:'Feedback'};
function describe(e){
 const p=e.props||{};const item=e.item?[e.item.title?'“'+e.item.title+'”':'',[e.item.type,e.item.creator].filter(Boolean).join(' by ')].filter(Boolean).join(' · '):'';
 switch(e.type){
  case 'session_started':return [e.surface?'on '+e.surface:'',p.appVersion?'app '+p.appVersion:'',p.os||'',p.device||''].filter(Boolean).join(' · ');
  case 'screen_viewed':return String(p.screen??'');
  case 'item_shown':return [item,e.surface,p.section].filter(Boolean).join(' · ');
  case 'item_opened':return [item,e.surface?'from '+e.surface:'',p.section,p.destination?'in '+p.destination:''].filter(Boolean).join(' · ');
  case 'item_progressed':return [item,p.percent!=null?p.percent+'%':'',p.seconds!=null?length(Number(p.seconds)):''].filter(Boolean).join(' · ');
  case 'inbox_triaged':return [String(p.action??''),item].filter(Boolean).join(' · ');
  case 'search_run':return [p.mode,p.results!=null?p.results+' results':'',p.openedPosition!=null?'opened #'+(Number(p.openedPosition)+1):''].filter(Boolean).join(' · ');
  case 'app_backgrounded':return p.foregroundSeconds!=null?'after '+length(Number(p.foregroundSeconds)):'';
  case 'onboarding_step':return [p.step,p.action,p.podcasts!=null?p.podcasts+' podcasts':'',p.channels!=null?p.channels+' channels':''].filter(Boolean).join(' · ');
  case 'app_error':return [p.kind,p.route,p.status,p.code].filter((v)=>v!=null&&v!=='').join(' · ');
  case 'app_diagnostic':return [p.kind,p.detail,p.build?'build '+p.build:''].filter(Boolean).join(' · ');
  default:return [item,e.surface].filter(Boolean).join(' · ');
 }
}
const eventRow=(e,withDate)=>el('li',{class:e.type==='app_error'||e.type==='app_diagnostic'?'problem':''},el('span',{text:withDate?clock(e.at):time(e.at)}),el('span',{text:eventLabels[e.type]||e.type}),el('span',{text:describe(e)}));
function timeline(t){
 const box=el('div',{class:'wide'});
 const app=t.app?[t.app.version?'Zine '+t.app.version+(t.app.build?' ('+t.app.build+')':''):'',t.app.os,t.app.device].filter(Boolean).join(' · '):'No app session yet';
 const ob=t.onboarding;const obText=ob.ended?(ob.ended.action==='completed'?'Finished':'Skipped')+(ob.ended.step?' at '+ob.ended.step:'')+' '+ago(ob.ended.at):ob.steps.length?'Stopped at '+(ob.lastStep||'?'):'No first-run steps recorded';
 const sessions=t.sessions.map((s)=>{const c=s.counts;const bits=[c.opened&&n(c.opened)+' opens',c.shown&&n(c.shown)+' cards shown',c.saved&&n(c.saved)+' saves',c.triaged&&n(c.triaged)+' triaged',c.searches&&n(c.searches)+' searches',c.errors&&n(c.errors)+' errors'].filter(Boolean).join(' · ');
  return el('details',{class:'session'},el('summary',{},el('strong',{text:clock(s.startedAt)}),el('span',{text:length(s.seconds)}),el('span',{class:'muted',text:s.source+(s.appVersion?' '+s.appVersion:'')}),el('span',{class:'path',text:s.screens.join(' → ')||'no screens'}),el('span',{class:'muted',text:bits})),el('ul',{class:'events'},...s.events.map((e)=>eventRow(e,false))));});
 box.append(
  el('h3',{text:'App and first run'}),el('ul',{class:'list'},el('li',{},el('span',{text:'App'}),el('span',{text:app})),el('li',{},el('span',{text:'First run'}),el('span',{text:obText})),el('li',{},el('span',{text:'Steps reached'}),el('span',{text:ob.steps.map((x)=>x.step).join(', ')||'—'}))),
  el('h3',{text:'Following ('+t.following.length+')'}),t.following.length?el('ul',{class:'list'},...t.following.map((f)=>el('li',{},el('span',{text:(f.name||f.url)+(f.active?'':' (unfollowed)')}),el('span',{text:f.platform+' · '+ago(f.followedAt)})))):el('p',{class:'muted',text:'Nothing yet.'}),
  el('h3',{text:'Problems: '+[t.problems.crashes+' crashes',t.problems.hangs+' hangs',t.problems.errors+' failed requests'].join(', ')}),t.problems.recent.length?el('ul',{class:'events'},...t.problems.recent.map((e)=>eventRow(e,true))):el('p',{class:'muted',text:'None reported.'}),
  el('h3',{text:'Sessions ('+t.sessions.length+(t.truncated?', oldest left out':'')+')'}),t.sessions.length?el('div',{class:'sessions'},...sessions):el('p',{class:'muted',text:'No activity in this period.'}));
 return box;
}
const stateLabels={inbox:'Inbox',starter:'Starter (waiting)',saved:'Saved',archived:'Archived',dismissed:'Dismissed',deleted:'Deleted'};
function itemText(i){
 if(!i)return 'An item since deleted';
 const what=[i.type,i.creator].filter(Boolean).join(' by ')||'Item';
 const via=i.via.route==='subscription'?(i.via.source?'from '+i.via.source:'from a followed source'):i.via.route==='explicit'?'saved'+(i.via.contributor?' via '+i.via.contributor:''):(i.via.route||'');
 const done=i.progress&&i.progress.completedAt?'finished':i.progress&&i.progress.position!=null?(i.progress.unit==='fraction'?Math.round(i.progress.position*100)+'%':length(Math.round(i.progress.position))+' in'):i.openedAt?'opened '+ago(i.openedAt):'';
 return [i.title?'“'+i.title+'”':'',what,via,done].filter(Boolean).join(' · ');
}
const itemRow=(i,when)=>el('li',{},el('span',{text:i?(when?clock(when(i)):''):''}),el('span',{text:i?stateLabels[i.state]||i.state:''}),el('span',{text:itemText(i)}));
const itemList=(rows,when)=>rows.length?el('ul',{class:'events items'},...rows.map((i)=>itemRow(i,when))):el('p',{class:'muted',text:'Nothing.'});
function holdings(c){
 const box=el('div',{class:'wide'});const t=c.totals;const tp=t.period;
 const note=c.titles==='shown'?'Titles are shown.':'Items show by type, creator and source; titles are switched off (ADMIN_ITEM_TITLES).';
 const subs=c.subscriptions.map((s)=>el('tr',{},el('td',{text:(s.name||s.url)+(s.active?'':' (unfollowed)')}),el('td',{text:s.platform}),el('td',{text:ago(s.followedAt)}),el('td',{text:n(s.delivered.inPeriod)+' / '+n(s.delivered.total)}),el('td',{text:ago(s.delivered.lastArrivalAt)}),el('td',{text:n(s.now.inbox)}),el('td',{text:n(s.now.starter)}),el('td',{text:n(s.now.saved)}),el('td',{text:n(s.now.dismissed)}),el('td',{text:n(s.opened)}),el('td',{class:s.lastError?'problem':'',text:s.lastError?s.lastError:ago(s.lastCheckedAt)})));
 const h=c.home;const runs=c.homeRuns;
 const runText=[runs.starter?'Starter built '+ago(runs.starter.lastBuiltAt)+(runs.starter.pushes?', '+runs.starter.pushes+' morning push'+(runs.starter.pushes===1?'':'es'):'')+(runs.starter.lastError?', last error '+runs.starter.lastError:''):'',runs.daily?'Daily '+runs.daily.status+' '+ago(runs.daily.ranAt)+(runs.daily.error?' ('+runs.daily.error+')':''):''].filter(Boolean).join(' · ');
 box.append(
  el('h3',{text:'What they have'}),el('p',{class:'muted',text:note}),
  el('ul',{class:'list'},...[['Inbox',t.inbox],['Starter items waiting outside Inbox',t.starterWaiting],['Saved',t.saved],['Archived',t.archived],['Dismissed',t.dismissed],['Following',t.following],['Arrived in period',n(tp.arrived)+' ('+n(tp.fromSubscriptions)+' from follows)'],['Saved / dismissed / opened in period',n(tp.saved)+' / '+n(tp.dismissed)+' / '+n(tp.opened)]].map(([a,b])=>el('li',{},el('span',{text:a}),el('span',{text:typeof b==='number'?n(b):b})))),
  el('h3',{text:'Subscriptions ('+c.subscriptions.length+')'}),c.subscriptions.length?el('div',{class:'table-wrap'},el('table',{class:'plain'},el('thead',{},el('tr',{},...['Source','Platform','Followed','Delivered (period / all)','Last arrival','In Inbox','Starter','Saved','Dismissed','Opened','Last check'].map((x)=>el('th',{text:x})))),el('tbody',{},...subs))):el('p',{class:'muted',text:'Follows nothing.'}),
  el('h3',{text:'Home now'+(h.editionId?' (edition by '+h.builtBy+', '+ago(h.generatedAt)+', '+h.storedItems+' items stored)':' (no edition yet)')}),runText?el('p',{class:'muted',text:runText}):'',
  h.sections.length?el('div',{},...h.sections.map((sec)=>el('div',{},el('h4',{text:sec.title+' ('+sec.items.length+(sec.backlog?', '+sec.backlog+' more waiting':'')+')'}),itemList(sec.items,null)))):el('p',{class:'muted',text:'Home shows nothing yet.'}),
  el('h3',{text:'Inbox ('+n(t.inbox)+(c.inbox.length<t.inbox?', newest '+c.inbox.length:'')+')'}),itemList(c.inbox,(i)=>i.arrivedAt),
  el('h3',{text:'Coming in this period ('+n(tp.arrived)+(c.incoming.length<tp.arrived?', newest '+c.incoming.length:'')+')'}),itemList(c.incoming,(i)=>i.arrivedAt),
  el('h3',{text:'Saves ('+n(t.saved+t.archived)+(c.saves.length<t.saved+t.archived?', newest '+c.saves.length:'')+')'}),itemList(c.saves,(i)=>i.savedAt||i.arrivedAt));
 return box;
}
async function api(path){
 const token=await Clerk.session.getToken();if(!token)throw new Error('Your session ended. Sign in again.');
 const response=await fetch(path,{headers:{authorization:'Bearer '+token}});
 if(response.status===404)throw Object.assign(new Error('not admin'),{notAdmin:true});
 if(!response.ok)throw new Error('The API answered HTTP '+response.status+'.');
 return response.json();
}
function show(message){$('dashboard').hidden=true;$('message').hidden=false;$('message').textContent=message;}
function tiles(t){
 $('tiles').replaceChildren(...[['Accounts',t.users],['Active in period',t.activeUsers],['New in period',t.newUsers],['Opens',t.opened],['Finishes',t.finished],['Saves',t.saved],['Searches',t.searches]].map(([label,value])=>el('div',{class:'tile'},el('div',{class:'value',text:n(value)}),el('div',{class:'label',text:label}))));
}
function chart(period,daily){
 const byDate=new Map(daily.map((d)=>[d.date,d]));const days=[];const start=new Date(period.from);
 for(let i=0;i<period.days;i++){const d=new Date(start);d.setUTCDate(d.getUTCDate()+i);const key=d.toISOString().slice(0,10);days.push(byDate.get(key)??{date:key,activeUsers:0,opened:0,finished:0,saved:0});}
 const max=Math.max(1,...days.map((d)=>d.activeUsers));const tip=$('tip');
 $('chart').replaceChildren(...days.map((d)=>{const col=el('div',{class:'col'},el('div',{class:'bar',style:'height:'+(d.activeUsers/max*100)+'%'}));
  col.addEventListener('mousemove',(e)=>{tip.hidden=false;tip.textContent=day(d.date)+'\\n'+n(d.activeUsers)+' active · '+n(d.opened)+' opens\\n'+n(d.finished)+' finishes · '+n(d.saved)+' saves';tip.style.left=(e.clientX+14)+'px';tip.style.top=(e.clientY+14)+'px';});
  col.addEventListener('mouseleave',()=>{tip.hidden=true;});return col;}));
 $('axis-from').textContent=day(days[0].date);$('axis-to').textContent=day(days.at(-1).date);$('axis-max').textContent='Peak '+n(max)+' active';
}
function users(list){
 $('users').replaceChildren(...list.map((u)=>{
  const who=el('div',{class:'who'},el('span',{},u.name||u.email||u.id,u.admin?el('span',{class:'badge',text:'admin'}):null),el('span',{class:'id',text:u.name&&u.email?u.email:(u.name||u.email?u.id:(u.signedUpAt?'joined '+ago(u.signedUpAt):''))}));
  const p=u.period;const row=el('tr',{tabindex:'0','data-id':u.id,'aria-selected':String(selected===u.id)},
   el('td',{},who),el('td',{text:ago(u.lastActiveAt)}),el('td',{text:n(p.daysActive)}),el('td',{text:n(p.sessions)}),el('td',{text:n(p.opened)}),el('td',{text:n(p.finished)}),el('td',{text:n(p.saved)}),el('td',{text:n(p.triaged)}),el('td',{text:n(p.searches)}),
   el('td',{text:n(p.bySource.app)+' / '+n(p.bySource.web)+' / '+n(p.bySource.mcp)}),el('td',{text:n(u.library.saved)}),el('td',{text:n(u.library.inbox)}),el('td',{text:n(u.library.subscriptions)}),el('td',{text:ago(u.homeEditionAt)}),el('td',{text:u.app&&u.app.version?u.app.version+(u.app.build?' ('+u.app.build+')':''):'—'}),el('td',{text:problemsText(p)}));
  const open=()=>detail(u);row.addEventListener('click',open);row.addEventListener('keydown',(e)=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();open();}});return row;}));
}
const list=(title,rows,render)=>el('div',{},el('h3',{text:title}),rows.length?el('ul',{class:'list'},...rows.map((r)=>{const [a,b]=render(r);return el('li',{},el('span',{text:a}),el('span',{text:b}));})):el('p',{class:'muted',text:'Nothing yet.'}));
async function detail(u){
 selected=u.id;document.querySelectorAll('#users tr').forEach((tr)=>tr.setAttribute('aria-selected',String(tr.dataset.id===u.id)));
 $('detail').hidden=false;$('detail-title').textContent=u.name||u.email||u.id;$('detail-sub').textContent='Loading…';$('detail-body').replaceChildren();
 try{
  const days=$('days').value;const id=encodeURIComponent(u.id);
  const [s,status,t,c]=await Promise.all([api('/v1/admin/users/'+id+'/stats?days='+days),api('/v1/admin/users/'+id+'/status'),api('/v1/admin/users/'+id+'/timeline?days='+days),api('/v1/admin/users/'+id+'/content?days='+days)]);
  if(selected!==u.id)return;
  $('detail-sub').textContent=u.id+(u.email&&u.name?' · '+u.email:'')+' · '+(status.healthy?'no open alerts':status.alerts.filter((a)=>a.status==='open').length+' open alerts');
  $('detail-body').replaceChildren(
   list('Activity',[['Sessions',s.activity.sessions],['Cards shown',s.activity.shown],['Opens',s.activity.opened],['Finishes',s.activity.finished],['Saves',s.activity.saved],['Searches',s.activity.searches]],([a,b])=>[a,n(b)]),
   list('Inbox',[['Arrived',s.inbox.arrived],['Saved',s.inbox.saved],['Dismissed',s.inbox.dismissed],['Waiting',s.inbox.waiting],['Median hours to triage',s.inbox.medianHoursToTriage??'—']],([a,b])=>[a,typeof b==='number'?n(b):b]),
   list('Opens and finishes by type',s.byType,(r)=>[r.type,n(r.opened)+' / '+n(r.finished)]),
   list('Top creators (opens / finishes)',s.creators,(r)=>[r.name,n(r.opened)+' / '+n(r.finished)]),
   list('Home opens by section',s.home.opensBySection,(r)=>[(r.section||r.surface||'—'),n(r.opened)]),
   list('Service',[['Failed jobs',status.jobs.failed],['Waiting jobs',status.jobs.ready],['Home edition',ago(status.homeEdition.generatedAt)],['Push devices',status.push.devices]],([a,b])=>[a,typeof b==='number'?n(b):b]),
   holdings(c),
   timeline(t));
 }catch(error){$('detail-sub').textContent=error.message||'Could not load this account.';}
}
async function load(){
 $('updated').textContent='Loading…';
 try{
  const data=await api('/v1/admin/usage?days='+$('days').value);
  $('message').hidden=true;$('dashboard').hidden=false;$('profiles-note').hidden=data.profiles==='clerk';
  tiles(data.totals);chart(data.period,data.daily);users(data.users);$('updated').textContent='Updated '+new Date().toLocaleTimeString();
  if(selected){const u=data.users.find((x)=>x.id===selected);if(u)detail(u);}
 }catch(error){if(error.notAdmin)show('This page is only for Zine admins. Your account can keep using Zine as usual.');else{$('updated').textContent=error.message||'Could not load usage.';}}
}
$('days').addEventListener('change',load);
$('sign-out').addEventListener('click',async()=>{await Clerk.signOut();location.reload();});
window.addEventListener('load',async()=>{
 try{
  if(!window.Clerk)return;
  await Clerk.load({ui:{ClerkUI:window.__internal_ClerkUICtor}});
  if(!Clerk.isSignedIn){$('session-status').textContent='Sign in to continue';Clerk.mountSignIn($('sign-in'),{routing:'hash',forceRedirectUrl:location.href});return;}
  $('session-status').textContent='Signed in';$('sign-out').hidden=false;
  const me=await api('/v1/me');
  if(!me.admin){show('This page is only for Zine admins. Your account can keep using Zine as usual.');return;}
  await load();
 }catch(error){$('session-status').textContent='Sign-in failed: '+error.message;}
});
</script></body></html>`;
}
