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
 <section class="panel"><h2>Accounts</h2><p class="muted" id="profiles-note" hidden>Names and emails are unavailable: the API has no Clerk secret key, so accounts show by id.</p><div class="table-wrap"><table><thead><tr><th>Account</th><th>Last active</th><th>Days active</th><th>Sessions</th><th>Opens</th><th>Finishes</th><th>Saves</th><th>Triaged</th><th>Searches</th><th>App / web / MCP</th><th>Library</th><th>Inbox</th><th>Following</th><th>Home edition</th></tr></thead><tbody id="users"></tbody></table></div></section>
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
   el('td',{text:n(p.bySource.app)+' / '+n(p.bySource.web)+' / '+n(p.bySource.mcp)}),el('td',{text:n(u.library.saved)}),el('td',{text:n(u.library.inbox)}),el('td',{text:n(u.library.subscriptions)}),el('td',{text:ago(u.homeEditionAt)}));
  const open=()=>detail(u);row.addEventListener('click',open);row.addEventListener('keydown',(e)=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();open();}});return row;}));
}
const list=(title,rows,render)=>el('div',{},el('h3',{text:title}),rows.length?el('ul',{class:'list'},...rows.map((r)=>{const [a,b]=render(r);return el('li',{},el('span',{text:a}),el('span',{text:b}));})):el('p',{class:'muted',text:'Nothing yet.'}));
async function detail(u){
 selected=u.id;document.querySelectorAll('#users tr').forEach((tr)=>tr.setAttribute('aria-selected',String(tr.dataset.id===u.id)));
 $('detail').hidden=false;$('detail-title').textContent=u.name||u.email||u.id;$('detail-sub').textContent='Loading…';$('detail-body').replaceChildren();
 try{
  const days=$('days').value;const id=encodeURIComponent(u.id);
  const [s,status]=await Promise.all([api('/v1/admin/users/'+id+'/stats?days='+days),api('/v1/admin/users/'+id+'/status')]);
  if(selected!==u.id)return;
  $('detail-sub').textContent=u.id+(u.email&&u.name?' · '+u.email:'')+' · '+(status.healthy?'no open alerts':status.alerts.filter((a)=>a.status==='open').length+' open alerts');
  $('detail-body').replaceChildren(
   list('Activity',[['Sessions',s.activity.sessions],['Cards shown',s.activity.shown],['Opens',s.activity.opened],['Finishes',s.activity.finished],['Saves',s.activity.saved],['Searches',s.activity.searches]],([a,b])=>[a,n(b)]),
   list('Inbox',[['Arrived',s.inbox.arrived],['Saved',s.inbox.saved],['Dismissed',s.inbox.dismissed],['Waiting',s.inbox.waiting],['Median hours to triage',s.inbox.medianHoursToTriage??'—']],([a,b])=>[a,typeof b==='number'?n(b):b]),
   list('Opens and finishes by type',s.byType,(r)=>[r.type,n(r.opened)+' / '+n(r.finished)]),
   list('Top creators (opens / finishes)',s.creators,(r)=>[r.name,n(r.opened)+' / '+n(r.finished)]),
   list('Home opens by section',s.home.opensBySection,(r)=>[(r.section||r.surface||'—'),n(r.opened)]),
   list('Service',[['Failed jobs',status.jobs.failed],['Waiting jobs',status.jobs.ready],['Home edition',ago(status.homeEdition.generatedAt)],['Push devices',status.push.devices]],([a,b])=>[a,typeof b==='number'?n(b):b]));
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
