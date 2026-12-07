"""Turn a Godot web export into an installable, offline web app.

Run after the export and tools/split_wasm.py:
    python3 tools/pwa/prepare.py build/web [build-id]

- Replaces Godot's service worker with tools/pwa/service-worker.js, listing
  every file of the build so the whole game is cached for offline play.
- Adds tools/pwa/pwa.js (updates, install button, feedback text box) and the
  phone meta tags to index.html.
- Fills out the manifest. The channel (stable or beta) is left as a
  placeholder for tools/pwa/site.py, so one build can be promoted from beta
  to stable without rebuilding.
"""
import json, os, sys

here = os.path.dirname(os.path.abspath(__file__))
d = sys.argv[1]
build = (sys.argv[2] if len(sys.argv) > 2 else "local")[:12]

pwa = open(os.path.join(here, "pwa.js")).read().replace("__BUILD__", build)
open(os.path.join(d, "pwa.js"), "w").write(pwa)

html_path = os.path.join(d, "index.html")
html = open(html_path).read()
head = (
    '<meta name="theme-color" content="#2B2D42">'
    '<meta name="apple-mobile-web-app-capable" content="yes">'
    '<meta name="mobile-web-app-capable" content="yes">'
    '<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">'
    '<meta name="apple-mobile-web-app-title" content="Arrow Bloom">'
    '<script src="pwa.js"></script>'
)
assert "</head>" in html
html = html.replace("</head>", head + "</head>", 1)
open(html_path, "w").write(html)

man_path = os.path.join(d, "index.manifest.json")
man = json.load(open(man_path))
man.update({
    "name": "Arrow Bloom",
    "short_name": "Arrow Bloom",
    "description": "Tap the arrows out in the right order and reveal the picture.",
    "start_url": "./index.html",
    "scope": "./",
    "theme_color": "#2B2D42",
})
for icon in man.get("icons", []):
    icon["purpose"] = "any"
big = next((i for i in man.get("icons", []) if i["sizes"] == "512x512"), None)
if big:
    man["icons"].append(dict(big, purpose="maskable"))
json.dump(man, open(man_path, "w"), indent=1)

skip = {"index.service.worker.js", ".nojekyll"}
files = sorted(f for f in os.listdir(d) if os.path.isfile(os.path.join(d, f)) and f not in skip)
sw = open(os.path.join(here, "service-worker.js")).read()
sw = sw.replace("__BUILD__", build).replace("__FILES__", json.dumps(files))
open(os.path.join(d, "index.service.worker.js"), "w").write(sw)
size = sum(os.path.getsize(os.path.join(d, f)) for f in files)
print(f"PWA ready: build {build}, {len(files)} files cached for offline ({size / 1e6:.1f} MB)")
