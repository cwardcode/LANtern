"""LANtern service administration; never exposes printer control."""
import hmac
import json
import os
import secrets
import shutil
import tarfile
import threading
import time
from pathlib import Path

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import HTMLResponse, JSONResponse

from . import apns, backups, config, jobs, monitor, operations, profiles
from .providers import all_providers

router = APIRouter(prefix="/admin")
_sessions = {}
_attempts = {}
_lock = threading.Lock()
_providers = {}
_provider_lock = threading.Lock()


def provider_status(name: str, error: str | None = None) -> None:
    if error: error = operations.mask(error)
    with _provider_lock:
        item = _providers.setdefault(name, {"last_success": None, "last_failure": None, "error": ""})
        item["last_failure" if error else "last_success"] = time.time()
        if error: item["error"] = error
        else: item["error"] = ""
    operations.event("provider:"+name, error or "Search succeeded", not bool(error))


def _secret() -> str:
    return os.getenv("LANTERN_ADMIN_TOKEN", "")


def _cookie(request: Request) -> bool:
    token = request.cookies.get("lantern_admin", "")
    now = time.time()
    with _lock:
        for key, expiry in list(_sessions.items()):
            if expiry < now: _sessions.pop(key, None)
        return bool(token and _sessions.get(token, 0) > now)


def _authorized(request: Request) -> bool:
    if not _secret(): return False
    return _cookie(request)


def _disk(path: Path) -> int:
    if not path.exists(): return 0
    return sum(p.stat().st_size for p in path.rglob("*") if p.is_file())


def _job_list() -> list[dict]:
    found = {}
    root = config.DATA_DIR / "jobs"
    if root.exists():
        for folder in root.iterdir():
            if folder.is_dir() and (job := jobs.restore(folder.name)): found[job.id] = job
    for key, job in jobs.JOBS.items(): found[key] = job
    return [{"id": j.id, "title": j.title, "state": j.state, "error": j.error, "plate": j.plate} for j in sorted(found.values(), key=lambda j: j.id, reverse=True)[:50]]


def _require(request: Request) -> None:
    if not _authorized(request): raise HTTPException(401, "Admin login required.")
    if request.method == "POST" and (origin := request.headers.get("origin")):
        from urllib.parse import urlsplit
        if urlsplit(origin).netloc != request.url.netloc: raise HTTPException(403, "Cross-origin admin request denied.")


@router.get("/settings")
def settings(request: Request):
    _require(request)
    return {"editable": operations.env_file() is not None, "values": operations.visible()}


@router.post("/settings")
async def save_settings(request: Request):
    _require(request)
    try: operations.save(await request.json())
    except ValueError as e: raise HTTPException(422, str(e)) from e
    return {"ok": True, "restart": True}


@router.get("/events")
def events(request: Request):
    _require(request)
    return operations.events()


@router.get("/profiles")
def profile_list(request: Request):
    _require(request)
    return {kind: profiles.list_profiles(kind) for kind in ("machine", "process", "filament")}


@router.get("/profiles/{kind}/{name}")
def profile_detail(kind: str, name: str, request: Request):
    _require(request)
    try: return profiles.public_profile(kind, name)
    except (ValueError, KeyError) as e: raise HTTPException(422, str(e)) from e


@router.get("/jobs/{job_id}")
def job_detail(job_id: str, request: Request):
    _require(request)
    job = jobs.JOBS.get(job_id) or jobs.restore(job_id)
    if not job: raise HTTPException(404, "Unknown job")
    return {"id": job.id, "title": job.title, "state": job.state, "provenance": job.provenance}


@router.get("/backups")
def backup_status(request: Request):
    _require(request)
    return backups.status()


@router.get("/backups/preview")
def backup_preview(request: Request):
    _require(request)
    try: return backups.preview()
    except (OSError, ValueError, tarfile.TarError) as e: raise HTTPException(422, str(e)) from e


@router.post("/backups")
def backup_create(request: Request):
    _require(request)
    try: return backups.create()
    except (OSError, ValueError, tarfile.TarError) as e: raise HTTPException(422, str(e)) from e


@router.post("/backups/restore")
async def backup_restore(request: Request):
    _require(request)
    data = await request.json()
    if not isinstance(data, dict) or data.get("confirm") is not True: raise HTTPException(422, "Explicit restore confirmation is required.")
    try: return backups.restore()
    except (OSError, ValueError, tarfile.TarError) as e: raise HTTPException(422, str(e)) from e


@router.post("/cleanup")
async def cleanup(request: Request):
    _require(request)
    data = await request.json()
    scope = data.get("scope") if isinstance(data, dict) else None
    if scope not in {"failed","cache"}: raise HTTPException(422, "Choose failed jobs or cache.")
    if scope == "cache":
        folder = config.DATA_DIR / "cache"; count = 0
        if folder.exists():
            for p in folder.iterdir():
                if p.is_file() and p.suffix == ".3mf": p.unlink(); count += 1
    else:
        count = 0
        for job in list(jobs.JOBS.values()):
            if job.state == "failed":
                manifest = job.dir / "manifest.json"
                if manifest.is_file():
                    try: persisted = json.loads(manifest.read_text()).get("state")
                    except (OSError, ValueError): continue
                    if persisted != "failed": continue
                jobs.JOBS.pop(job.id, None)
        root = config.DATA_DIR / "jobs"
        if root.exists():
            for folder in root.iterdir():
                if not folder.is_dir(): continue
                job = jobs.restore(folder.name)
                manifest = folder / "manifest.json"
                if not job or job.state != "failed" or not manifest.is_file(): continue
                try: persisted = json.loads(manifest.read_text()).get("state")
                except (OSError, ValueError): continue
                if persisted == "failed": shutil.rmtree(folder); count += 1
    operations.event("cleanup", f"{scope}: {count} removed")
    return {"removed": count}


@router.get("", response_class=HTMLResponse)
def page(request: Request):
    if not _authorized(request): return HTMLResponse(_HTML_LOGIN, headers={"Cache-Control": "no-store"})
    return HTMLResponse(_HTML, headers={"Cache-Control": "no-store"})


@router.post("/login")
async def login(request: Request):
    secret = _secret()
    if not secret: raise HTTPException(503, "Set LANTERN_ADMIN_TOKEN on the proxy to enable the admin UI.")
    host = request.client.host if request.client else "unknown"
    now = time.time()
    with _lock:
        attempts = [t for t in _attempts.get(host, []) if now - t < 60]
        if len(attempts) >= 10: raise HTTPException(429, "Too many attempts.")
        _attempts[host] = attempts
    try: data = await request.json()
    except ValueError: raise HTTPException(400, "Invalid request.")
    supplied = data.get("token", "") if isinstance(data, dict) else ""
    if not isinstance(supplied, str) or not hmac.compare_digest(supplied.encode(), secret.encode()):
        with _lock: _attempts.setdefault(host, []).append(now)
        raise HTTPException(401, "Invalid admin token.")
    with _lock:
        _attempts.pop(host, None)
        token = secrets.token_urlsafe(32); _sessions[token] = now + 3600
    response = JSONResponse({"ok": True})
    response.set_cookie("lantern_admin", token, httponly=True, samesite="strict", max_age=3600, secure=request.url.scheme == "https")
    return response


@router.post("/logout")
def logout(request: Request):
    token = request.cookies.get("lantern_admin", "")
    with _lock: _sessions.pop(token, None)
    response = JSONResponse({"ok": True}); response.delete_cookie("lantern_admin"); return response


@router.get("/api")
def status(request: Request):
    if not _authorized(request): raise HTTPException(401, "Admin login required.")
    available = all_providers()
    configured = {name: bool(value) for name, value in {"thingiverse": config.THINGIVERSE_TOKEN, "myminifactory": config.MMF_KEY,
        "cults3d": config.CULTS_USER and config.CULTS_KEY}.items()}
    with _provider_lock: states = dict(_providers)
    usage = shutil.disk_usage(config.DATA_DIR)
    return {"service": {"orca": os.access(config.ORCA_BIN, os.X_OK), "profiles": os.access(config.ORCA_PROFILES, os.R_OK),
                        "profile_counts": {k: len(profiles.list_profiles(k)) for k in ("machine","process","filament")},
                        "disk_free": usage.free, "disk_total": usage.total, "cache_bytes": _disk(config.DATA_DIR / "cache"),
                        "journal_bytes": _disk(config.DATA_DIR / "journal"), "jobs_bytes": _disk(config.DATA_DIR / "jobs")},
            "providers": [{"name": n, "enabled": n in available, "configured": configured.get(n, True), **states.get(n, {})}
                          for n in ("printables","makerworld","thingiverse","myminifactory","cults3d")],
            "monitors": [{"name": p.get("name", p["serial"]), "serial": p["serial"],
                          "connected": monitor.MONITORS.get(p["serial"]).connected if p["serial"] in monitor.MONITORS else False,
                          "fresh": p["serial"] in monitor.MONITORS and monitor.MONITORS[p["serial"]].received is not None and time.time()-monitor.MONITORS[p["serial"]].received < 120}
                         for p in config.printer_configs()],
            "notifications": {"ntfy": bool(config.NTFY_URL), "home_assistant": bool(config.HA_WEBHOOK_URL or config.HA_MQTT_HOST),
                              "apns": apns.enabled(), "sandbox": config.APNS_SANDBOX, "journal_capture": config.JOURNAL_CAPTURE},
            "delivery": {kind: next((event for event in operations.events() if event["kind"] == kind), None)
                         for kind in ("ntfy", "home_assistant", "apns")},
            "push": {p["serial"]: apns.diagnostics(p["serial"]) for p in config.printer_configs()} or {"Unscoped": apns.diagnostics()},
            "limits": {"concurrency": config.SLICER_CONCURRENCY, "jobs": config.MAX_JOB_COUNT, "cache_mb": config.MAX_CACHE_BYTES // (1024*1024),
                       "journal_mb": config.MAX_JOURNAL_BYTES // (1024*1024), "zip_mb": config.MAX_ZIP_BYTES // (1024*1024)},
            "jobs": _job_list(), "events": operations.events(), "backup": {"volume": "lantern-data", "safe": ["jobs","cache","journal"], "secrets": ["apns.p8","printer_pins.json"]}}


_HTML_LOGIN = """<!doctype html><html><head><meta name="viewport" content="width=device-width"><title>LANtern admin</title>
<style>body{font:16px system-ui;max-width:420px;margin:10vh auto;padding:24px}input,button{padding:12px;width:100%;margin:8px 0;box-sizing:border-box}</style></head><body>
<h1>LANtern admin</h1><p>Service management only. No printer controls.</p><form id="f"><input id="token" type="password" placeholder="Admin token" autocomplete="current-password" required><button>Sign in</button></form><p id="e"></p>
<script>document.querySelector('#f').onsubmit=async e=>{e.preventDefault();let r=await fetch('/admin/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({token:document.querySelector('#token').value})});if(r.ok)location.reload();else document.querySelector('#e').textContent=await r.text()};</script></body></html>"""

_HTML = """<!doctype html><html><head><meta name="viewport" content="width=device-width"><title>LANtern admin</title>
<style>body{font:16px system-ui;max-width:1000px;margin:2rem auto;padding:0 20px;color:#17202a}header{display:flex;justify-content:space-between;gap:12px}section{border:1px solid #ddd;border-radius:12px;padding:16px;margin:16px 0}table{width:100%;border-collapse:collapse}th,td{text-align:left;padding:8px;border-bottom:1px solid #eee;overflow-wrap:anywhere}button{padding:8px}small{color:#555}</style></head><body>
<header><h1>LANtern service admin</h1><button id="logout">Sign out</button></header><p>Service management only. Printer controls are not part of this UI.</p><div id="content">Loading…</div>
<script>
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const table=(headers,rows)=>'<table><thead><tr>'+headers.map(h=>'<th>'+esc(h)+'</th>').join('')+'</tr></thead><tbody>'+rows.map(r=>'<tr>'+r.map(c=>'<td>'+esc(c)+'</td>').join('')+'</tr>').join('')+'</tbody></table>';
const yes=v=>v?'Yes':'No';let stateFilter='',backupPinned=false;
async function load(){let r=await fetch('/admin/api');if(r.status===401){location.reload();return}if(!r.ok){document.querySelector('#content').textContent='Could not load service status.';return}let d=await r.json(),s=d.service;document.querySelector('#content').innerHTML=
'<section><h2>Service</h2>'+table(['Check','Value'],[['OrcaSlicer available',yes(s.orca)],['Profiles readable',yes(s.profiles)],['Machine / process / filament profiles',Object.values(s.profile_counts).join(' / ')],['Disk free',Math.round(s.disk_free/1073741824)+' GiB'],['Cache',Math.round(s.cache_bytes/1048576)+' MiB'],['Jobs',Math.round(s.jobs_bytes/1048576)+' MiB'],['Journal',Math.round(s.journal_bytes/1048576)+' MiB']])+'</section>'+
'<section><h2>Printer monitors</h2>'+table(['Printer','Connected','Fresh'],d.monitors.map(p=>[p.name,yes(p.connected),yes(p.fresh)]))+'</section>'+
'<section><h2>Marketplace providers</h2>'+table(['Provider','Enabled','Credentials','Last failure'],d.providers.map(p=>[p.name,yes(p.enabled),p.configured?'Configured':'Not configured',p.error||'—']))+'</section>'+
'<section><h2>Notifications</h2>'+table(['Integration','Configured'],Object.entries(d.notifications).map(([k,v])=>[k,typeof v==='boolean'?yes(v):v]))+'</section>'+
'<section><h2>Delivery status</h2>'+table(['Integration','Last result','Time'],Object.entries(d.delivery).map(([k,v])=>[k,v?(v.success?'Sent':'Failed: '+v.detail):'No delivery recorded',v?new Date(v.time*1000).toLocaleString():'—']))+'</section>'+
'<section><h2>Push diagnostics</h2><p>Apple acceptance is not proof of display on an iPhone. Check iPhone notification and Live Activity permissions if a push is accepted but never appears.</p>'+Object.entries(d.push).map(([serial,p])=>'<h3>'+esc(serial)+'</h3>'+table(['Kind','Tokens','Registered','Last accepted','Last failure','Invalidated','Detail'],Object.entries(p.kinds).map(([k,v])=>[k,p.tokens[k],v.registered?new Date(v.registered*1000).toLocaleString():'—',v.success?new Date(v.success*1000).toLocaleString():'—',v.failure?new Date(v.failure*1000).toLocaleString():'—',v.invalidated_count||0,v.detail||'—']))).join('')+'</section>'+
'<section><h2>Slicing jobs</h2><select id="jobstate" onchange="jobFilter()"><option value="">All states</option><option>queued</option><option>downloading</option><option>slicing</option><option>done</option><option>failed</option></select><div id="jobs">'+table(['Title','State','Plate','Error'],d.jobs.map(j=>[j.title,j.state,j.plate,j.error||'—']))+'</div><select id="jobid"><option value="">Select job for provenance</option>'+d.jobs.map(j=>'<option value="'+esc(j.id)+'">'+esc(j.title)+'</option>').join('')+'</select><button onclick="jobDetail()">Show provenance</button><pre id="jobdetail"></pre></section>'+
'<section><h2>Slicing profiles</h2><select id="profilekind" onchange="profileNames()"><option value="machine">Machine</option><option value="process">Process</option><option value="filament">Filament</option></select><button onclick="profileNames()">Load profiles</button><div><select id="profilea"></select><select id="profileb"><option value="">Compare with…</option></select><button onclick="profileDetail()">Inspect / compare</button></div><pre id="profiledetail"></pre></section>'+
'<section><h2>Limits</h2>'+table(['Setting','Value'],Object.entries(d.limits))+'</section>'+
'<section><h2>Maintenance</h2><button onclick="clean(\'failed\')">Clear failed jobs</button> <button onclick="clean(\'cache\')">Clear slice cache</button><p id="cleanup"></p><button onclick="settings()">Edit non-printer settings</button><div id="settings"></div></section>'+
'<section><h2>Service events</h2>'+table(['Event','Result','Time'],d.events.map(e=>[e.kind+': '+e.detail,yes(e.success),new Date(e.time*1000).toLocaleString()]))+'</section>'+
'<section><h2>Server backup</h2><p>Backups stay on this server. They include job manifests/results, journal photos and service events; credentials, printer pins and APNs keys are excluded. Restore replaces only archived paths and is blocked while slicing is active.</p><button onclick="backupAction(\'create\')">Create backup</button><button onclick="backupAction(\'preview\')">Preview restore</button><button onclick="backupAction(\'restore\')">Restore backup</button><button onclick="backupStatus(true)">Refresh status</button><pre id="backup"></pre></section>';document.querySelector('#jobstate').value=stateFilter;jobFilter();backupStatus()}
function jobFilter(){let selected=document.querySelector('#jobstate').value;stateFilter=selected;document.querySelectorAll('#jobs tbody tr').forEach(row=>row.hidden=!!selected&&row.children[1].textContent!==selected)}
async function jobDetail(){let id=document.querySelector('#jobid').value;if(!id)return;let r=await fetch('/admin/jobs/'+id);document.querySelector('#jobdetail').textContent=r.ok?JSON.stringify((await r.json()).provenance,null,2):await r.text()}
async function profileNames(){let kind=document.querySelector('#profilekind').value,r=await fetch('/admin/profiles');if(!r.ok)return;let d=await r.json();for(const id of ['profilea','profileb']){let el=document.querySelector('#'+id);el.innerHTML=(id==='profileb'?'<option value="">Compare with…</option>':'')+d[kind].map(n=>'<option>'+esc(n)+'</option>').join('')}}
async function profileDetail(){let kind=document.querySelector('#profilekind').value,a=document.querySelector('#profilea').value,b=document.querySelector('#profileb').value;if(!a)return;let get=async n=>{let r=await fetch('/admin/profiles/'+kind+'/'+encodeURIComponent(n));if(!r.ok)throw Error(await r.text());return (await r.json()).data};try{let x=await get(a),y=b?await get(b):null;let out=y?{}:x;if(y)for(const k of new Set([...Object.keys(x),...Object.keys(y)]))if(JSON.stringify(x[k])!==JSON.stringify(y[k]))out[k]={left:x[k]??null,right:y[k]??null};document.querySelector('#profiledetail').textContent=JSON.stringify(out,null,2)}catch(e){document.querySelector('#profiledetail').textContent=e.message}}
async function backupStatus(force=false){if(force)backupPinned=false;let r=await fetch('/admin/backups');if(r.ok)document.querySelector('#backup').textContent=JSON.stringify(await r.json(),null,2)}
async function backupAction(action){if(action==='restore'&&!confirm('Restore archived files? Current matching paths will be replaced; credentials are not restored.'))return;backupPinned=action==='preview';let method=action==='preview'?'GET':'POST',path=action==='create'?'/admin/backups':'/admin/backups/'+action;let r=await fetch(path,{method,headers:{'Content-Type':'application/json'},body:method==='POST'?JSON.stringify({confirm:action==='restore'}):undefined});document.querySelector('#backup').textContent=r.ok?JSON.stringify(await r.json(),null,2):await r.text()}
async function clean(scope){if(!confirm('Clear '+scope+'? Active jobs are preserved.'))return;let r=await fetch('/admin/cleanup',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({scope})});document.querySelector('#cleanup').textContent=await r.text();load()}
async function settings(){let r=await fetch('/admin/settings');if(!r.ok)return;let d=await r.json();let box=document.querySelector('#settings');box.innerHTML='';if(!d.editable){box.textContent='Set LANTERN_ENV_FILE to enable editing.';return}for(const [k,v] of Object.entries(d.values)){let row=document.createElement('div'),label=document.createElement('label'),input=document.createElement('input');label.textContent=k+' '+(v.secret&&v.configured?'(configured; leave blank to keep)':'');input.id='setting-'+k;input.type=v.secret?'password':'text';input.value=v.secret?'':v.value;row.append(label,input);box.append(row)}let b=document.createElement('button');b.textContent='Save (restart required)';b.onclick=async()=>{let values={};for(const [k,v] of Object.entries(d.values)){let value=document.querySelector('#setting-'+k).value;if(v.secret&&!value)continue;values[k]=value}let r=await fetch('/admin/settings',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(values)});alert(r.ok?'Saved. Restart the proxy to apply.':await r.text())};box.append(b)}
document.querySelector('#logout').onclick=async()=>{await fetch('/admin/logout',{method:'POST'});location.reload()};load();setInterval(()=>{if(!document.querySelector('#settings')?.children.length&&!document.querySelector('#profilea')?.value&&!document.querySelector('#jobid')?.value&&!backupPinned)load()},10000);
</script></body></html>"""
