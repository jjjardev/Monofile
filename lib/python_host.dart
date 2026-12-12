// Host-generated Python CLI page + Pyodide worker (D17/D55/D70-D77).
// The page is trusted host code served on the per-app origin; user Python
// runs only inside the worker and reaches storage via the relay shim.

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

const String pyWorkerSource = r'''
import { loadPyodide } from "https://appassets.androidplatform.net/assets/pyodide/pyodide.mjs";
// instantiateStreaming rejects intercepted responses on this WebView
// (MIME essence check); route it through ArrayBuffer instantiation.
try {
  const _inst = WebAssembly.instantiate.bind(WebAssembly);
  WebAssembly.instantiateStreaming = async function (source, imports) {
    const resp = await source;
    if (resp && typeof resp.arrayBuffer === "function") {
      return _inst(await resp.arrayBuffer(), imports);
    }
    return _inst(resp, imports);
  };
} catch (e) {}
let py = null;
let loadPromise = null;
const pending = new Map();
let seq = 0;
function relay(method, args) {
  const id = ++seq;
  // Python dicts/lists arrive as JsProxy objects, which postMessage
  // cannot clone; deep-convert to plain JS first.
  let plain = args;
  try {
    plain = py.toJs(args, { dict_converter: Object.fromEntries });
  } catch (e) {
    try { plain = JSON.parse(JSON.stringify(args)); } catch (e2) { plain = {}; }
  }
  return new Promise(function (res, rej) {
    pending.set(id, { res: res, rej: rej });
    self.postMessage({ t: "bridge.req", id: id, method: method, args: plain });
  });
}
const BOOTSTRAP = [
  "import sys, traceback",
  "from pyodide.ffi import run_sync",
  "def _call(m, a):",
  "    r = run_sync(_relay(m, a))",
  "    try:",
  "        r = r.to_py()",
  "    except Exception:",
  "        pass",
  "    if isinstance(r, dict) and 'error' in r:",
  "        raise RuntimeError(str(r['error']))",
  "    return r",
  "class _DB:",
  "    def query(self, sql, params=()):",
  "        return _call('db.query', {'sql': sql, 'params': list(params)})",
  "    def executemany(self, sql, params_list):",
  "        return _call('db.executemany', {'sql': sql, 'paramsList': [list(p) for p in params_list]})",
  "    def begin(self): return _call('db.begin', {})",
  "    def commit(self): return _call('db.commit', {})",
  "    def rollback(self): return _call('db.rollback', {})",
  "class _KV:",
  "    def get(self, k): return _call('kv.get', {'key': k})",
  "    def set(self, k, v): return _call('kv.set', {'key': k, 'value': v})",
  "    def delete(self, k): return _call('kv.delete', {'key': k})",
  "class _Tx:",
  "    def __enter__(self):",
  "        _call('db.begin', {}); return self",
  "    def __exit__(self, exc_type, exc, tb):",
  "        if exc_type is None: _call('db.commit', {})",
  "        else: _call('db.rollback', {})",
  "        return False",
  "class _Monofile:",
  "    db = _DB()",
  "    kv = _KV()",
  "    def notify(self, title, body=''):",
  "        return _call('notify', {'title': title, 'body': body})",
  "    def transaction(self): return _Tx()",
  "sys.modules['monofile'] = _Monofile()",
  "sys.argv = ['tool.py'] + list(_argv)",
  "try:",
  "    exec(compile(_code_src, 'tool.py', 'exec'), {'__name__': '__main__'})",
  "    _exit = 0",
  "except SystemExit as e:",
  "    _exit = 0 if e.code is None else (e.code if isinstance(e.code, int) else 1)",
  "except BaseException:",
  "    traceback.print_exc()",
  "    _exit = 1",
  "_exit",
].join("\n");
self.onmessage = async function (e) {
  const d = e.data;
  if (d.t === "bridge.res") {
    const p = pending.get(d.id);
    if (p) {
      pending.delete(d.id);
      if (d.ok) p.res(d.result); else p.rej(new Error(d.error || "bridge error"));
    }
    return;
  }
  if (d.t !== "init") return;
  const t0 = Date.now();
  const hb = setInterval(function () { self.postMessage({ t: "loading" }); }, 2000);
  try {
    if (!py) {
      if (!loadPromise) {
        loadPromise = loadPyodide({ indexURL: "https://appassets.androidplatform.net/assets/pyodide/" });
      }
      py = await loadPromise;
    }
    clearInterval(hb);
    self.postMessage({ t: "ready", ms: Date.now() - t0 });
    // Per-run scratch isolation on the reused worker (D74): wipe /scratch.
    try {
      try { py.FS.mkdir("/scratch"); } catch (e) {}
      const entries = py.FS.readdir("/scratch");
      for (const n of entries) {
        if (n === "." || n === "..") continue;
        try { py.FS.unlink("/scratch/" + n); }
        catch (e) {
          try {
            for (const m of py.FS.readdir("/scratch/" + n)) {
              if (m !== "." && m !== "..") py.FS.unlink("/scratch/" + n + "/" + m);
            }
            py.FS.rmdir("/scratch/" + n);
          } catch (e2) {}
        }
      }
      py.FS.chdir("/scratch");
    } catch (e) {}
    py.setStdout({ batched: function (s) { self.postMessage({ t: "out", s: s }); } });
    py.setStderr({ batched: function (s) { self.postMessage({ t: "err", s: s }); } });
    const bytes = new TextEncoder().encode(d.stdin || "");
    let pos = 0;
    py.setStdin({
      isatty: false,
      stdin: function () {
        if (pos >= bytes.length) return null;
        const end = Math.min(bytes.length, pos + 4096);
        const chunk = bytes.subarray(pos, end);
        pos = end;
        return chunk;
      }
    });
    py.globals.set("_argv", py.toPy(d.argv || []));
    py.globals.set("_code_src", d.code || "");
    py.globals.set("_relay", relay);
    const r = await py.runPythonAsync(BOOTSTRAP);
    self.postMessage({ t: "done", exit: Number(r) || 0 });
  } catch (err) {
    self.postMessage({ t: "done", exit: 1, error: String(err && err.message || err) });
  }
};
''';

String pythonHostPage(String appName) {
  final title = _esc(appName);
  return '''
<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title — Python</title>
<style>
body{font-family:system-ui,sans-serif;margin:0;padding:16px;max-width:560px;margin-inline:auto;background:#0f1117;color:#e8eaf0}
h1{font-size:1.2rem} label{display:block;margin:14px 0 6px;font-size:.8rem;color:#9aa3b8}
input,textarea{width:100%;box-sizing:border-box;min-height:48px;padding:10px 12px;border-radius:10px;border:1px solid #2a2f3f;background:#1f2331;color:#e8eaf0;font:inherit}
textarea{min-height:96px}
button{min-height:48px;border-radius:10px;border:0;padding:10px 18px;font:inherit;font-weight:600;cursor:pointer}
.primary{background:#7c6cf0;color:#fff;width:100%;margin-top:16px}
button:disabled{opacity:.5}
#status{margin:12px 2px;color:#9aa3b8;font-size:.9rem}
#out{background:#181b24;border:1px solid #2a2f3f;border-radius:10px;padding:12px;white-space:pre-wrap;word-break:break-word;min-height:120px;font-family:monospace;font-size:13px}
.err{color:#ef5b6b}
</style></head><body>
<h1>$title</h1>
<p>Run this Python tool. Arguments and input below; output appears here. Your data stays in this app's private database.</p>
<label for="argv">Arguments (e.g. --upper)</label>
<input id="argv" type="text" placeholder="--flag value">
<label for="stdin">Input text</label>
<textarea id="stdin" placeholder="Text fed to the tool's stdin…"></textarea>
<button id="run" class="primary">Run</button>
<p id="status">Loading tool…</p>
<label>Output</label>
<pre id="out"></pre>
<button id="save">Save output as file</button>
<script>
(function(){
 var status=document.getElementById('status'), out=document.getElementById('out'),
     runBtn=document.getElementById('run'), saveBtn=document.getElementById('save'),
     code=null, worker=null, timer=null, started=0;
 function log(level,msg){ try{ monofile._rawCall('log',{level:level,message:msg}); }catch(e){} }
 function armWatchdog(){
   if(timer) clearTimeout(timer);
   timer=setTimeout(function(){
     if(worker){ worker.terminate(); worker=null; }
     status.textContent='Stopped: no progress for 10 seconds.';
     log('error','python run stopped: 10s no-progress watchdog');
     runBtn.disabled=false;
   },10000);
 }
 function splitArgs(s){
   var m=s.match(/"([^"]*)"|'([^']*)'|(\\S+)/g)||[];
   return m.map(function(x){ return x.replace(/^["']|["']\$/g,''); });
 }
 monofile._rawCall('py.getSource',{}).then(function(r){
   code=r.code; status.textContent='Ready. First run loads the Python runtime bundled with Monofile (a few seconds).';
   log('info','python tool loaded');
 }).catch(function(e){ status.textContent='Could not load tool code: '+e.message; });
 var pending=new Map();
 function ensureWorker(){
   if(worker) return;
   worker=new Worker('py-worker.mjs',{type:'module'});
   worker.onmessage=function(e){
     var d=e.data; armWatchdog();
     if(d.t==='ready'){ log('info','python runtime ready in '+d.ms+' ms'); }
     else if(d.t==='loading'){ status.textContent='Loading Python runtime...'; }
     else if(d.t==='out'||d.t==='err'){
       var span=document.createElement('span');
       if(d.t==='err') span.className='err';
       span.textContent=d.s+'\\n'; out.appendChild(span);
     } else if(d.t==='bridge.req'){
       monofile._rawCall('py.'+d.method,d.args).then(function(res){
         worker.postMessage({t:'bridge.res',id:d.id,ok:true,result:res});
       }).catch(function(err){
         worker.postMessage({t:'bridge.res',id:d.id,ok:false,error:String(err&&err.message||err)});
       });
     } else if(d.t==='done'){
       if(timer) clearTimeout(timer);
       var secs=((performance.now()-started)/1000).toFixed(1);
       status.textContent = d.exit===0
         ? 'Finished successfully (exit 0) in '+secs+'s.'
         : 'Finished with exit code '+d.exit+' in '+secs+'s.'+(d.error?' '+d.error:'');
       log(d.exit===0?'info':'error','python run finished exit='+d.exit+' in '+secs+'s');
       runBtn.disabled=false;
     }
   };
   worker.onerror=function(ev){ status.textContent='Python worker error: '+(ev.message||ev.type); runBtn.disabled=false; worker=null; };
 }
 runBtn.onclick=function(){
   if(!code) return;
   out.textContent=''; runBtn.disabled=true; started=performance.now();
   status.textContent='Running...';
   ensureWorker();
   armWatchdog();
   worker.postMessage({t:'init',code:code,
     argv:splitArgs(document.getElementById('argv').value),
     stdin:document.getElementById('stdin').value});
 };
 saveBtn.onclick=function(){
   monofile.exportText('output.txt', out.textContent||'').catch(function(e){
     status.textContent='Save failed: '+e.message; });
 };
})();
</script></body></html>
''';
}
