"""Package a Godot web export for hosts that only serve common file types and
cap file size (Claude artifacts: 32 MiB, no .pck). The wasm is gzipped and
both binaries are stored as base64 text; a small fetch shim in index.html
turns them back into the original files in the browser.
Usage: python3 split_wasm.py <web_build_dir> [--pack]
Without --pack it only adds the arrow_core.wasm loader (for normal hosts like GitHub Pages)."""
import base64, gzip, os, sys

d = sys.argv[1]
pack = "--pack" in sys.argv
packed = {}
for name, gz in ((("index.wasm", True), ("index.pck", False)) if pack else ()):
    path = os.path.join(d, name)
    raw = open(path, "rb").read()
    blob = gzip.compress(raw, 9) if gz else raw
    out = name + (".gz" if gz else "") + ".b64.txt"
    open(os.path.join(d, out), "w").write(base64.b64encode(blob).decode())
    os.remove(path)
    packed[name] = (out, gz, len(raw))
    print(f"{name}: {len(raw)} -> {out} ({os.path.getsize(os.path.join(d, out))} bytes)")

entries = ",".join(
    '"%s":{"src":"%s","gz":%s,"size":%d}' % (k, v[0], "true" if v[1] else "false", v[2])
    for k, v in packed.items()
)
shim = "" if not pack else """<script>
(function () {
  var files = {%s}, of = window.fetch.bind(window);
  function b64(text) {
    var bin = atob(text.trim()), out = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }
  window.fetch = function (input, init) {
    var url = typeof input === 'string' ? input : (input && input.url) || '';
    var key = Object.keys(files).find(function (k) { return url.split('?')[0].endsWith(k); });
    if (!key) return of(input, init);
    var f = files[key];
    return of(f.src).then(function (r) {
      if (!r.ok) throw new Error(f.src + ' ' + r.status);
      return r.text();
    }).then(function (t) {
      var bytes = b64(t);
      if (!f.gz) return bytes;
      var s = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
      return new Response(s).arrayBuffer().then(function (b) { return new Uint8Array(b); });
    }).then(function (bytes) {
      var type = key.endsWith('.wasm') ? 'application/wasm' : 'application/octet-stream';
      return new Response(bytes, { status: 200, headers: { 'Content-Type': type, 'Content-Length': String(bytes.length) } });
    });
  };
})();
</script>
""" % entries if pack else ""

# arrow_core (Rust) as plain WebAssembly, for live level generation on the web.
shim += """<script>
window.ArrowCoreWeb = { ready: false };
fetch('arrow_core.wasm').then(function (r) { return r.arrayBuffer(); })
  .then(function (b) { return WebAssembly.instantiate(b, {}); })
  .then(function (m) {
    var e = m.instance.exports, dec = new TextDecoder();
    function get(n) { return dec.decode(new Uint8Array(e.memory.buffer, e.out_ptr(), n)); }
    window.ArrowCoreWeb.makeLevel = function (n) { return get(e.make_level(n)); };
    window.ArrowCoreWeb.makeSeeded = function (hi, lo) { return get(e.make_seeded(hi >>> 0, lo >>> 0)); };
    var enc = new TextEncoder();
    function call(fn, text) {
      var bytes = enc.encode(text);
      var at = e.in_ptr(bytes.length);  // may grow memory: take the buffer after
      new Uint8Array(e.memory.buffer, at, bytes.length).set(bytes);
      return get(fn(bytes.length));
    }
    window.ArrowCoreWeb.customBoard = function (json) { return call(e.custom_board, json); };
    window.ArrowCoreWeb.customRefill = function (json) { return call(e.custom_refill, json); };
    // Endless levels (301+). Big boards take a moment, so the next level is
    // built ahead of time in a worker running the same wasm.
    if (e.make_endless) {
      var cache = {}, worker = null;
      window.ArrowCoreWeb.engineVersion = function () { return e.engine_version(); };
      window.ArrowCoreWeb.makeEndless = function (n, v) { return get(e.make_endless(n, v)); };
      window.ArrowCoreWeb.takeOrMakeEndless = function (n, v) {
        var k = v + ':' + n;
        if (cache[k]) { var s = cache[k]; delete cache[k]; return s; }
        return get(e.make_endless(n, v));
      };
      window.ArrowCoreWeb.prefetchEndless = function (n, v) {
        try {
          if (!worker) {
            var url = new URL('arrow_core.wasm', location.href).href;
            var src = "var e=null,q=[],dec=new TextDecoder();" +
              "fetch(" + JSON.stringify(url) + ").then(function(r){return r.arrayBuffer();})" +
              ".then(function(b){return WebAssembly.instantiate(b,{});})" +
              ".then(function(m){e=m.instance.exports;q.forEach(run);q=[];});" +
              "function run(d){var len=e.make_endless(d[0],d[1]);" +
              "postMessage([d[0],d[1],dec.decode(new Uint8Array(e.memory.buffer,e.out_ptr(),len))]);}" +
              "onmessage=function(ev){if(e)run(ev.data);else q.push(ev.data);};";
            worker = new Worker(URL.createObjectURL(new Blob([src], { type: 'text/javascript' })));
            worker.onmessage = function (ev) {
              cache[ev.data[1] + ':' + ev.data[0]] = ev.data[2];
              var keys = Object.keys(cache);
              if (keys.length > 4) delete cache[keys[0]];
            };
          }
          worker.postMessage([n, v]);
        } catch (err) { console.warn('endless prefetch unavailable', err); }
      };
    }
    window.ArrowCoreWeb.ready = true;
  }).catch(function (err) { console.warn('ArrowCoreWeb unavailable', err); });
</script>
"""

html_path = os.path.join(d, "index.html")
html = open(html_path).read()
html = html.replace('<script src="index.js"></script>', shim + '<script src="index.js"></script>', 1)
assert shim in html, "could not patch index.html"
open(html_path, "w").write(html)
